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
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.AlreadyDeclared.selector, manifestId, tokenId));
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    function test_declareRejectsNonOperator() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();

        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.NotOperator.selector, manifestId, other));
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
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.LicenseNotHeld.selector, tokenId, lab));
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    function test_declareRejectsRevokedLicense() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.LicenseNotHeld.selector, tokenId, lab));
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
    }

    event LicenseUndeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId);
    event CoverageCleared(uint256 indexed manifestId);

    // ------------------------------------------------------------------
    // M7: clearing coverage has its own event
    // ------------------------------------------------------------------

    function test_clearCoverageEmitsDistinctEvent() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));

        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, keccak256("cov"));

        vm.expectEmit(true, false, false, true, address(modelRegistry));
        emit CoverageCleared(manifestId);
        vm.prank(auditor);
        modelRegistry.clearCoverage(manifestId);
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, bytes32(0));

        // update also signals the cleared opinion explicitly
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov-2"));
        vm.expectEmit(true, false, false, true, address(modelRegistry));
        emit CoverageCleared(manifestId);
        vm.prank(lab);
        modelRegistry.update(manifestId, keccak256("manifest-2"), "ipfs://m2");
    }

    function test_addingDeclarationInvalidatesExistingCoverage() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 workId2 = _registerVerifiedWork(artist, "work-extra");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId2;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId2 = licenseRegistry.totalGrants();

        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));

        vm.expectEmit(true, false, false, true, address(modelRegistry));
        emit CoverageCleared(manifestId);
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId2));
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, bytes32(0));
    }

    // ------------------------------------------------------------------
    // M6: inactive manifests reject mutation/attestation; empty cannot be attested
    // ------------------------------------------------------------------

    function test_inactiveManifestRejectsUpdatesDeclarationsUnlinksAndAttestation() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));

        assertTrue(modelRegistry.isDeclarationLive(manifestId, tokenId));
        vm.prank(lab);
        modelRegistry.deactivate(manifestId);
        assertFalse(modelRegistry.isDeclarationLive(manifestId, tokenId));

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.ManifestInactive.selector, manifestId));
        modelRegistry.update(manifestId, keccak256("manifest-2"), "ipfs://m2");

        uint256[] memory none = new uint256[](0);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.ManifestInactive.selector, manifestId));
        modelRegistry.declareLicenses(manifestId, none);

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.ManifestInactive.selector, manifestId));
        modelRegistry.unlinkLicense(manifestId, tokenId);

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.ManifestInactive.selector, manifestId));
        modelRegistry.deactivate(manifestId);

        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.ManifestInactive.selector, manifestId));
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
    }

    // ------------------------------------------------------------------
    // R10: declared licences are capped so loops are bounded
    // ------------------------------------------------------------------

    function test_declareEnforcesDeclarationCap() public {
        uint256 manifestId = _publishByLab();
        uint256[] memory tooMany = new uint256[](65);
        for (uint256 i = 0; i < 65; ++i) {
            tooMany[i] = i + 1;
        }

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(
                ModelRegistry.TooManyDeclaredLicenses.selector, uint256(65), modelRegistry.MAX_DECLARED_LICENSES()
            )
        );
        modelRegistry.declareLicenses(manifestId, tooMany);
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 0);
    }

    function test_attestCoverageRejectsEmptyManifest() public {
        uint256 manifestId = _publishByLab();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.NoLicensesDeclared.selector, manifestId));
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
    }

    // ------------------------------------------------------------------
    // M5: renter declarations are only live while the rental is active
    // ------------------------------------------------------------------

    function test_renterDeclarationStopsCountingAfterRentalExpiry() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, _nowTs() + 100);

        // the renter publishes its own manifest declaring the rented license
        vm.prank(renter);
        modelRegistry.publish(keccak256("renter-model"), "ipfs://renter");
        uint256 manifestId = modelRegistry.totalManifests();
        vm.prank(renter);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        assertTrue(modelRegistry.isDeclarationLive(manifestId, tokenId));

        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
        assertTrue(modelRegistry.isCoverageValid(manifestId));

        // rental expires
        vm.warp(T0 + 200);
        assertFalse(modelRegistry.isDeclarationLive(manifestId, tokenId));
        assertFalse(modelRegistry.isCoverageValid(manifestId));

        // no new coverage opinion can be anchored on the stale declaration
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.DeclarationNotLive.selector, manifestId, tokenId));
        modelRegistry.attestCoverage(manifestId, keccak256("cov-2"));

        // the renter can clean up the stale declaration
        vm.prank(renter);
        modelRegistry.unlinkLicense(manifestId, tokenId);
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 0);
    }

    // ------------------------------------------------------------------
    // H7: declarations can be unlinked and are dynamically revalidated
    // ------------------------------------------------------------------

    function test_unlinkRemovesDeclarationAndInvalidatesCoverage() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));

        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
        assertTrue(modelRegistry.isDeclarationLive(manifestId, tokenId));
        assertTrue(modelRegistry.isCoverageValid(manifestId));

        // only the operator can unlink
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.NotOperator.selector, manifestId, other));
        modelRegistry.unlinkLicense(manifestId, tokenId);

        // unlinking an undeclared token reverts
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.LicenseNotDeclared.selector, manifestId, 999));
        modelRegistry.unlinkLicense(manifestId, 999);

        vm.expectEmit(true, true, false, true, address(modelRegistry));
        emit LicenseUndeclared(manifestId, tokenId);
        vm.prank(lab);
        modelRegistry.unlinkLicense(manifestId, tokenId);

        assertEq(modelRegistry.linkedLicenses(manifestId).length, 0);
        assertFalse(modelRegistry.isDeclarationLive(manifestId, tokenId));
        assertFalse(modelRegistry.isCoverageValid(manifestId));
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, bytes32(0));

        // can be re-declared afterwards
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        assertTrue(modelRegistry.isDeclarationLive(manifestId, tokenId));
    }

    function test_coverageValidityFollowsLicenseRevocation() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 manifestId = _publishByLab();
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, _one(tokenId));
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));
        assertTrue(modelRegistry.isCoverageValid(manifestId));
        assertTrue(modelRegistry.isDeclarationLive(manifestId, tokenId));

        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        assertFalse(modelRegistry.isDeclarationLive(manifestId, tokenId));
        assertFalse(modelRegistry.isCoverageValid(manifestId));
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
