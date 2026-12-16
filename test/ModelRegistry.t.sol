// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {Types} from "../contracts/Types.sol";

contract ModelRegistryTest is RegistryTestBase {

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function _publishByLab() internal returns (uint256 manifestId) {
        vm.prank(lab);
        modelRegistry.publish(keccak256("manifest-1"), "ipfs://m1");
        manifestId = modelRegistry.totalManifests();
    }

    function test_publishesManifestAndDeclaresHeldLicenses() public {
        (, uint256 tokenId) = _issueSimpleGrant();

        vm.expectEmit(true, true, false, true, address(modelRegistry));
        emit ManifestPublished(1, lab, keccak256("manifest-1"), "ipfs://m1");
        vm.prank(lab);
        modelRegistry.publish(keccak256("manifest-1"), "ipfs://m1");

        uint256 manifestId = modelRegistry.totalManifests();
        ModelRegistry.Manifest memory m = modelRegistry.getManifest(manifestId);
        assertEq(m.operator, lab);
        assertTrue(m.active);

        vm.expectEmit(true, true, false, true, address(modelRegistry));
        emit LicenseDeclared(manifestId, tokenId);
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));

        uint256[] memory linked = modelRegistry.linkedLicenses(manifestId);
        assertEq(linked.length, 1);
        assertEq(linked[0], tokenId);

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(ModelRegistry.AlreadyDeclared.selector, manifestId, tokenId)
        );
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    function test_declareRejectsNonOperator() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();

        vm.prank(other);
        vm.expectRevert(
            abi.encodeWithSelector(ModelRegistry.NotOperator.selector, manifestId, other)
        );
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    function test_declareRejectsSomeoneElsesLicense() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.holder = other;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(ModelRegistry.LicenseNotHeld.selector, tokenId, lab)
        );
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    function test_declareRejectsRevokedLicense() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(ModelRegistry.LicenseNotHeld.selector, tokenId, lab)
        );
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    // ------------------------------------------------------------------
    // H6: updating a manifest clears its stale license declarations
    // ------------------------------------------------------------------

    function test_updateClearsLinkedLicenses() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 1);

        vm.prank(lab);
        modelRegistry.update(manifestId, keccak256("manifest-2"), "ipfs://m2");

        assertEq(modelRegistry.linkedLicenses(manifestId).length, 0);

        // dedupe flags were cleared too: the same token can be re-declared
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 1);
    }

    function test_auditorAttestsCoverageAndUpdateInvalidatesIt() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));

        bytes32 auditorRole = modelRegistry.AUDITOR_ROLE();
        vm.prank(other);
        _expectUnauthorized(other, auditorRole);
        modelRegistry.attestCoverage(manifestId, keccak256("coverage-1"));

        vm.expectEmit(true, false, false, true, address(modelRegistry));
        emit CoverageAttested(manifestId, keccak256("coverage-1"));
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("coverage-1"));
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, keccak256("coverage-1"));

        vm.prank(lab);
        modelRegistry.update(manifestId, keccak256("manifest-2"), "ipfs://m2");
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, bytes32(0));
    }
}
