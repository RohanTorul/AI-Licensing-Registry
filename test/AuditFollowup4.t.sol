// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {Vm} from "forge-std/Vm.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {Types} from "../contracts/Types.sol";

/// @notice Regression tests for AUDIT-FOLLOWUP-4 findings.
contract AuditFollowup4Test is RegistryTestBase {
    event CoverageCleared(uint256 indexed manifestId);
    event LicensesCleared(uint256 indexed manifestId);
    event ManifestDeactivated(uint256 indexed manifestId);

    function _fundLab(uint256 amount) internal {
        usdc.mint(lab, amount);
        _approveUsdc(lab, address(vault), amount);
    }

    // ------------------------------------------------------------------
    // F-01: zero address is never an authorized user
    // ------------------------------------------------------------------
    function testF01_isAuthorizedUserRejectsZeroAddress() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, lab));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, artist));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, address(0)));

        // Still false with an active renter, and after the rental expires.
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, _nowTs() + 100);
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, renter));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, address(0)));
        vm.warp(_nowTs() + 200);
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, renter));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, address(0)));
    }

    // ------------------------------------------------------------------
    // F-02: validTo is exclusive and usage up to validTo can be settled
    // ------------------------------------------------------------------
    function testF02_validToIsExclusiveAndSettleable() public {
        uint64 start = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = uint64(start + 10);
        p.validTo = uint64(start + 100);
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        _fundLab(1_000);

        // At exact validTo, point-in-time liveness/history is already false.
        vm.warp(start + 100);
        assertFalse(licenseRegistry.isActive(tokenId));
        assertFalse(licenseRegistry.wasValidAt(tokenId, uint64(start + 100)));
        assertTrue(licenseRegistry.wasValidAt(tokenId, uint64(start + 99)));

        // A half-open period ending at validTo covers all valid seconds before it
        // and is settleable in arrears.
        vm.prank(lab);
        vault.payLicense(tokenId, 100, uint64(start + 50), uint64(start + 100), 10, keccak256("r"));
        assertEq(vault.accrued(artist), 100);

        // A period extending past validTo is rejected.
        vm.warp(start + 101);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.PeriodOutsideGrant.selector, tokenId));
        vault.payLicense(tokenId, 100, uint64(start + 90), uint64(start + 101), 10, keccak256("r2"));
    }

    // ------------------------------------------------------------------
    // F-03: ERC-721 self-transfer is a no-op for history/renter state
    // ------------------------------------------------------------------
    function testF03_selfTransferIsNoOp() public {
        uint64 start = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(start + 100));

        vm.warp(start + 50);
        vm.recordLogs();
        vm.prank(lab);
        licenseRegistry.transferFrom(lab, lab, tokenId);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // Only the standard ERC-721 Transfer(owner, owner, id) log; no GrantTransferred.
        assertEq(logs.length, 1);
        assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"));
        assertEq(licenseRegistry.ownerOf(tokenId), lab);
        // Renter is preserved.
        assertEq(licenseRegistry.userOf(tokenId), renter);
        // Owner history is not split: a period straddling the self-transfer stays covered.
        vm.warp(start + 60);
        assertTrue(licenseRegistry.wasAuthorizedUserFor(tokenId, lab, uint64(start + 30), uint64(start + 55)));
    }

    // ------------------------------------------------------------------
    // F-04: offer expiry is exclusive on both creation and acceptance
    // ------------------------------------------------------------------
    function testF04_offerExpiryBoundaryIsExclusive() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();

        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.offerExpiresAt = uint64(nowTs + 100);
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 expiringOffer = licenseRegistry.totalOffers();

        o.offerExpiresAt = uint64(nowTs + 101);
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 stillValidOffer = licenseRegistry.totalOffers();

        // At exactly offerExpiresAt the first offer is expired.
        vm.warp(nowTs + 100);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.OfferExpired.selector, expiringOffer));
        licenseRegistry.acceptOffer(expiringOffer);

        // The second offer (expires one second later) is still acceptable.
        vm.prank(lab);
        licenseRegistry.acceptOffer(stillValidOffer);
        assertEq(licenseRegistry.ownerOf(1), lab);
    }

    // ------------------------------------------------------------------
    // C-03/C-14: deactivate clears coverage/declarations; empty declare/clear no-op
    // ------------------------------------------------------------------
    function testC03_deactivateClearsStaleCoverageAndDeclarations() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(lab);
        modelRegistry.publish(keccak256("manifest"), "ipfs://m");
        uint256 manifestId = modelRegistry.totalManifests();
        uint256[] memory ids = new uint256[](1);
        ids[0] = tokenId;
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, ids);
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, keccak256("cov"));

        // Empty declareLicenses call does not clear existing coverage.
        uint256[] memory none = new uint256[](0);
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, none);
        assertEq(modelRegistry.getManifest(manifestId).coverageUid, keccak256("cov"));
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 1);

        vm.recordLogs();
        vm.prank(lab);
        modelRegistry.deactivate(manifestId);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 3);
        assertEq(logs[0].topics[0], CoverageCleared.selector);
        assertEq(logs[1].topics[0], LicensesCleared.selector);
        assertEq(logs[2].topics[0], ManifestDeactivated.selector);

        ModelRegistry.Manifest memory m = modelRegistry.getManifest(manifestId);
        assertFalse(m.active);
        assertEq(m.coverageUid, bytes32(0));
        assertEq(modelRegistry.linkedLicenses(manifestId).length, 0);
        assertFalse(modelRegistry.isCoverageValid(manifestId));

        // Clearing already-zero coverage emits no spurious event.
        vm.recordLogs();
        vm.prank(auditor);
        modelRegistry.clearCoverage(manifestId);
        assertEq(vm.getRecordedLogs().length, 0);
    }

    // ------------------------------------------------------------------
    // C-04: historical helpers include window/status semantics
    // ------------------------------------------------------------------
    function testC04_historicalHelpersEnforceWindowAndStatus() public {
        uint64 start = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        p.validFrom = uint64(start + 100);
        p.validTo = uint64(start + 200);
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        // Future-dated grant: periods before validFrom are not active/valid.
        assertFalse(licenseRegistry.wasActiveThroughout(tokenId, uint64(start + 10), uint64(start + 50)));
        assertFalse(licenseRegistry.wasLicensedThroughout(tokenId, uint64(start + 10), uint64(start + 50)));
        // Periods extending past validTo are rejected by the helpers too.
        assertFalse(licenseRegistry.wasActiveThroughout(tokenId, uint64(start + 150), uint64(start + 250)));
        assertFalse(licenseRegistry.wasValidAt(tokenId, uint64(start + 200)));
        assertTrue(licenseRegistry.wasActiveThroughout(tokenId, uint64(start + 120), uint64(start + 180)));
        assertTrue(licenseRegistry.wasLicensedThroughout(tokenId, uint64(start + 120), uint64(start + 180)));

        // Revoked grant: pre-revocation point is licensed, post-revocation is not.
        p.validFrom = start;
        p.validTo = 0;
        p.deedHash = keccak256("deed-2");
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 revokedId = licenseRegistry.totalGrants();
        vm.warp(start + 20);
        vm.prank(artist);
        licenseRegistry.revoke(revokedId);
        vm.warp(start + 30);
        assertTrue(licenseRegistry.wasValidAt(revokedId, uint64(start + 10)));
        assertTrue(licenseRegistry.wasLicensedAt(revokedId, uint64(start + 10)));
        assertFalse(licenseRegistry.wasValidAt(revokedId, uint64(start + 30)));
        assertFalse(licenseRegistry.wasLicensedAt(revokedId, uint64(start + 30)));
        assertFalse(licenseRegistry.wasLicensedThroughout(revokedId, uint64(start + 10), uint64(start + 30)));
    }

    // ------------------------------------------------------------------
    // F-06: binary-search history lookups stay correct across many intervals
    // ------------------------------------------------------------------
    function testF06_historyQueriesWithManyIntervals() public {
        uint64 start = _nowTs();
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        _fundLab(1_000);

        // Build many grant intervals through dispute/reinstate cycles.
        for (uint256 i = 1; i <= 12; ++i) {
            vm.warp(start + i * 10);
            vm.prank(disputer);
            licenseRegistry.dispute(tokenId);
            vm.warp(start + i * 10 + 1);
            vm.prank(arbiter);
            licenseRegistry.adjudicate(tokenId, false);
        }
        // Grant is active again; work still verified.
        assertTrue(licenseRegistry.isActive(tokenId));
        // Period in an open interval after the last reinstatement is valid.
        uint64 lastStart = uint64(start + 121);
        vm.warp(lastStart + 30);
        assertTrue(licenseRegistry.wasActiveThroughout(tokenId, lastStart, lastStart + 20));
        assertTrue(licenseRegistry.wasValidAt(tokenId, lastStart + 10));
        // Period inside an early closed interval is valid; a dispute gap is invalid.
        assertTrue(licenseRegistry.wasActiveThroughout(tokenId, uint64(start + 1), uint64(start + 5)));
        assertFalse(licenseRegistry.wasActiveThroughout(tokenId, uint64(start + 10), uint64(start + 15)));
        // Settlement works for a valid post-reinstatement period.
        vm.prank(lab);
        vault.payLicense(tokenId, 100, lastStart, lastStart + 20, 10, keccak256("many"));
        assertEq(vault.accrued(artist), 100);
        // Work is still licensable (unused variable guard).
        assertTrue(workRegistry.isLicensable(workId));
    }

    // ------------------------------------------------------------------
    // F-08: grantOf unknown id consistency
    // ------------------------------------------------------------------
    function testF08_grantOfRevertsForUnknownIds() public {
        _issueSimpleGrant();
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.UnknownGrant.selector, uint256(0)));
        licenseRegistry.grantOf(0);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.UnknownGrant.selector, uint256(999)));
        licenseRegistry.grantOf(999);
        assertEq(licenseRegistry.grantOf(1).workId, 1);
    }

    // ------------------------------------------------------------------
    // C-21: MockUSDC matches real USDC 6 decimals
    // ------------------------------------------------------------------
    function testC21_mockUsdcHasSixDecimals() public view {
        assertEq(usdc.decimals(), 6);
    }
}
