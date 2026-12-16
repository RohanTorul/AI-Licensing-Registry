// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev ERC-20 that burns a 10% fee on every transfer.
contract VaultFeeToken is ERC20 {
    constructor() ERC20("Fee", "FEE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 10;
            super._update(from, to, value - fee);
            super._update(from, address(0xdead), fee);
        } else {
            super._update(from, to, value);
        }
    }
}

contract RoyaltyVaultTest is RegistryTestBase {
    function _fundLab(uint256 amount) internal {
        usdc.mint(lab, amount);
        _approveUsdc(lab, address(vault), amount);
    }

    function test_credits100PercentAndWithdraws() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 30 days);
        uint256 amount = 1000e6;
        _fundLab(amount);

        uint64 nowTs = _nowTs();
        uint64 start = nowTs - 30 days;

        vm.expectEmit(true, true, true, true, address(vault));
        emit UsagePaid(tokenId, lab, artist, amount, start, nowTs, 1_000_000, keccak256("report-1"));
        vm.prank(lab);
        vault.payLicense(tokenId, amount, start, nowTs, 1_000_000, keccak256("report-1"));

        assertEq(vault.accrued(artist), amount);
        assertEq(vault.totalPaid(tokenId), amount);
        assertEq(vault.totalUnits(tokenId), 1_000_000);
        assertEq(vault.reportCount(tokenId), 1);

        vm.expectEmit(true, false, false, true, address(vault));
        emit Withdrawn(artist, amount);
        vm.prank(artist);
        vault.withdraw();

        assertEq(usdc.balanceOf(artist), amount);
        assertEq(vault.accrued(artist), 0);
    }

    function test_rejectsZeroAmountsBadPeriodsAndUnknownLicenses() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 nowTs = _nowTs();

        vm.prank(lab);
        vm.expectRevert(RoyaltyVault.ZeroAmount.selector);
        vault.payLicense(tokenId, 0, nowTs - 10, nowTs, 1, keccak256("r"));

        vm.prank(lab);
        vm.expectRevert(RoyaltyVault.InvalidPeriod.selector);
        vault.payLicense(tokenId, 100, nowTs, nowTs - 1, 1, keccak256("r"));

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.UnknownLicense.selector, 999));
        vault.payLicense(999, 100, nowTs - 10, nowTs, 1, keccak256("r"));
    }

    function test_paysBeneficiaryNotGrantor() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.beneficiary = other;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        vm.warp(T0 + 30 days);

        _fundLab(10_000);
        uint64 nowTs = _nowTs();
        vm.prank(lab);
        vault.payLicense(tokenId, 10_000, nowTs - 100, nowTs, 50, keccak256("r"));

        assertEq(vault.accrued(other), 10_000);
        assertEq(vault.accrued(artist), 0);
    }

    function testfuzz_paymentCreditsExactlyTheAmount(uint96 amount, uint64 units) public {
        vm.assume(amount > 0);
        vm.assume(units > 0);
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 30 days);
        usdc.mint(lab, uint256(amount));
        _approveUsdc(lab, address(vault), uint256(amount));
        uint64 nowTs = _nowTs();
        vm.prank(lab);
        vault.payLicense(tokenId, uint256(amount), nowTs - 1, nowTs, uint256(units), keccak256("fuzz"));
        assertEq(vault.accrued(artist), uint256(amount));
        assertEq(vault.totalUnits(tokenId), uint256(units));
    }

    // ------------------------------------------------------------------
    // H1: only active grants settle, and only inside the grant window
    // ------------------------------------------------------------------

    function test_rejectsVoidedAndTerminatedBeforePeriod() public {
        _fundLab(1_000);

        // voided grant is never settleable
        (, uint256 voidedToken) = _issueSimpleGrant();
        vm.prank(arbiter);
        licenseRegistry.voidGrant(voidedToken);
        vm.warp(T0 + 10);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, voidedToken));
        vault.payLicense(voidedToken, 100, T0 + 1, T0 + 5, 10, keccak256("r"));

        // revoked grant: a period starting at/after revocation is rejected
        uint256 workId2 = _registerVerifiedWork(artist, "work-r3-revoked");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId2;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 revokedToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 20);
        vm.prank(artist);
        licenseRegistry.revoke(revokedToken);
        vm.warp(T0 + 30);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, revokedToken));
        vault.payLicense(revokedToken, 100, T0 + 21, T0 + 25, 10, keccak256("r"));

        // disputed grant: a period starting at/after the dispute is rejected
        uint256 workId3 = _registerVerifiedWork(artist, "work-r3-disputed");
        p = _grantParams();
        p.workId = workId3;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 disputedToken = licenseRegistry.totalGrants();
        vm.prank(disputer);
        licenseRegistry.dispute(disputedToken);
        vm.warp(T0 + 40);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, disputedToken));
        vault.payLicense(disputedToken, 100, T0 + 31, T0 + 35, 10, keccak256("r"));

        // work voided before the period start cannot back a settlement
        uint256 workId4 = _registerVerifiedWork(artist, "work-r3-void-work");
        p = _grantParams();
        p.workId = workId4;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 workVoidedToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 50);
        vm.prank(verifier);
        workRegistry.disputeWork(workId4);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId4, true);
        vm.warp(T0 + 60);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.SourceNotVerifiedAtPeriod.selector, workVoidedToken));
        vault.payLicense(workVoidedToken, 100, T0 + 51, T0 + 55, 10, keccak256("r"));
    }

    // ------------------------------------------------------------------
    // H2: payer authorization and report validation
    // ------------------------------------------------------------------

    function test_onlyHolderOrRenterCoveringPeriodCanPay() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        _fundLab(1_000);

        // unrelated third party cannot pay
        usdc.mint(other, 1_000);
        _approveUsdc(other, address(vault), 1_000);
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.NotAuthorizedPayer.selector, tokenId, other));
        vault.payLicense(tokenId, 100, T0 + 1, T0 + 5, 10, keccak256("r"));

        // renter starts at T0+10, expires at T0+100
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        // a period inside the rental window succeeds (even after rental expiry)
        vm.warp(T0 + 150);
        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 80, 10, keccak256("r"));
        assertEq(vault.accrued(artist), 100);

        // a period not fully covered by the rental window is rejected
        vm.prank(renter);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.NotAuthorizedPayer.selector, tokenId, renter));
        vault.payLicense(tokenId, 100, T0 + 5, T0 + 15, 10, keccak256("r"));
    }

    function test_reportValidation() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        _fundLab(1_000);
        uint64 nowTs = _nowTs();

        vm.prank(lab);
        vm.expectRevert(RoyaltyVault.ZeroUnits.selector);
        vault.payLicense(tokenId, 100, T0 + 1, T0 + 5, 0, keccak256("r"));

        vm.prank(lab);
        vm.expectRevert(RoyaltyVault.ZeroReportHash.selector);
        vault.payLicense(tokenId, 100, T0 + 1, T0 + 5, 10, bytes32(0));

        // period cannot end in the future
        vm.prank(lab);
        vm.expectRevert(RoyaltyVault.FuturePeriod.selector);
        vault.payLicense(tokenId, 100, nowTs, nowTs + 1, 10, keccak256("r"));
    }

    // ------------------------------------------------------------------
    // S1: reinstatement preserves pre-dispute history and arrears settlement
    // ------------------------------------------------------------------

    function test_reinstatementPreservesArrearsAndHistory() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        uint64 start = _nowTs();
        _fundLab(1_000);

        vm.warp(start + 10);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.warp(start + 20);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, false);

        // historical answers are stable across reinstatement
        assertTrue(licenseRegistry.wasValidAt(tokenId, start + 5));
        assertFalse(licenseRegistry.wasValidAt(tokenId, start + 15)); // disputed gap
        vm.warp(start + 30);
        assertTrue(licenseRegistry.wasValidAt(tokenId, start + 25));

        // pre-dispute usage settles in arrears after reinstatement
        vm.prank(lab);
        vault.payLicense(tokenId, 100, start + 1, start + 5, 10, keccak256("pre-dispute"));
        assertEq(vault.accrued(artist), 100);

        // usage during the disputed gap cannot settle
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.SourceNotVerifiedAtPeriod.selector, tokenId));
        vault.payLicense(tokenId, 100, start + 11, start + 15, 10, keccak256("gap"));
    }

    // ------------------------------------------------------------------
    // S8: ownership history governs settlement rights after transfers
    // ------------------------------------------------------------------

    function test_historicalOwnerAuthorization() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        _fundLab(1_000);

        vm.warp(T0 + 20);
        vm.prank(lab);
        licenseRegistry.transferFrom(lab, other, tokenId);
        vm.warp(T0 + 40);

        usdc.mint(other, 1_000);
        _approveUsdc(other, address(vault), 1_000);

        // new holder is NOT authorized for a period before acquisition
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.NotAuthorizedPayer.selector, tokenId, other));
        vault.payLicense(tokenId, 100, T0 + 5, T0 + 15, 10, keccak256("pre-acq"));

        // new holder can settle a period after acquisition
        vm.prank(other);
        vault.payLicense(tokenId, 100, T0 + 25, T0 + 35, 10, keccak256("post-acq"));

        // former holder can still settle usage from before the transfer
        vm.prank(lab);
        vault.payLicense(tokenId, 100, T0 + 5, T0 + 15, 10, keccak256("former"));
        assertEq(vault.accrued(artist), 200);
    }

    // ------------------------------------------------------------------
    // G1: grant-level dispute gaps stay invalid after reinstatement
    // ------------------------------------------------------------------

    function test_grantDisputeGapPreservedOnReinstatement() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 start = _nowTs();
        _fundLab(1_000);

        vm.warp(start + 10);
        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        vm.warp(start + 20);
        vm.prank(arbiter);
        licenseRegistry.adjudicate(tokenId, false);

        // history preserved across grant dispute/reinstatement
        assertTrue(licenseRegistry.wasValidAt(tokenId, start + 5));
        assertFalse(licenseRegistry.wasValidAt(tokenId, start + 15)); // gap stays invalid
        vm.warp(start + 30);
        assertTrue(licenseRegistry.wasValidAt(tokenId, start + 25));

        // pre-dispute period settles in arrears after reinstatement
        vm.prank(lab);
        vault.payLicense(tokenId, 100, start + 1, start + 5, 10, keccak256("pre-grant-dispute"));
        assertEq(vault.accrued(artist), 100);

        // usage in the dispute gap cannot settle
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, tokenId));
        vault.payLicense(tokenId, 100, start + 11, start + 15, 10, keccak256("grant-gap"));

        // post-reinstatement usage settles
        vm.prank(lab);
        vault.payLicense(tokenId, 100, start + 21, start + 25, 10, keccak256("post-reinstate"));
        assertEq(vault.accrued(artist), 200);
    }

    // ------------------------------------------------------------------
    // S3: rental history survives revoke/dispute/work-void/transfer/re-rent
    // ------------------------------------------------------------------

    function test_renterSettlesArrearsAfterGrantRevoke() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        vm.warp(T0 + 50);
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        vm.warp(T0 + 80);

        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 40, 10, keccak256("renter-arrears-revoke"));
        assertEq(vault.accrued(artist), 100);
    }

    function test_renterSettlesArrearsAfterDispute() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        vm.warp(T0 + 50);
        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        vm.warp(T0 + 80);

        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 40, 10, keccak256("renter-arrears-dispute"));
        assertEq(vault.accrued(artist), 100);
    }

    function test_renterSettlesArrearsAfterTransfer() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        vm.warp(T0 + 50);
        vm.prank(lab);
        licenseRegistry.transferFrom(lab, other, tokenId);
        vm.warp(T0 + 80);

        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 40, 10, keccak256("renter-arrears-transfer"));
        assertEq(vault.accrued(artist), 100);
    }

    function test_renterSettlesArrearsAfterWorkVoid() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        vm.warp(T0 + 50);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.warp(T0 + 80);

        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 40, 10, keccak256("renter-arrears-work-void"));
        assertEq(vault.accrued(artist), 100);
    }

    function test_renterSettlesArrearsAfterReRent() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100)); // renter: [T0+10, T0+100)
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);
        usdc.mint(other, 1_000);
        _approveUsdc(other, address(vault), 1_000);

        vm.warp(T0 + 30);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, other, uint64(T0 + 200)); // renter interval closed at T0+30
        vm.warp(T0 + 50);

        vm.prank(renter);
        vault.payLicense(tokenId, 100, T0 + 15, T0 + 25, 10, keccak256("old-renter"));
        vm.prank(other);
        vault.payLicense(tokenId, 100, T0 + 35, T0 + 45, 10, keccak256("new-renter"));
        assertEq(vault.accrued(artist), 200);

        vm.prank(renter);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.NotAuthorizedPayer.selector, tokenId, renter));
        vault.payLicense(tokenId, 100, T0 + 35, T0 + 45, 10, keccak256("old-renter-after"));
    }

    function test_voidedGrantStillRejectsAllSettlementIncludingRenters() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(T0 + 100));
        usdc.mint(renter, 1_000);
        _approveUsdc(renter, address(vault), 1_000);

        vm.warp(T0 + 50);
        vm.prank(arbiter);
        licenseRegistry.voidGrant(tokenId);
        vm.warp(T0 + 80);

        vm.prank(renter);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, tokenId));
        vault.payLicense(tokenId, 100, T0 + 20, T0 + 40, 10, keccak256("voided-grant"));
    }

    // ------------------------------------------------------------------
    // S2: periods straddling a termination are rejected
    // ------------------------------------------------------------------

    function test_rejectsPeriodsStraddlingGrantTermination() public {
        _fundLab(5_000);

        // revoked grant: straddle rejected, period ending exactly at revocation allowed
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        vm.warp(T0 + 30);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, tokenId));
        vault.payLicense(tokenId, 100, T0 + 5, T0 + 15, 10, keccak256("straddle"));
        vm.prank(lab);
        vault.payLicense(tokenId, 100, T0 + 5, T0 + 10, 10, keccak256("boundary"));
        assertEq(vault.accrued(artist), 100);

        // disputed grant straddle
        uint256 workId2 = _registerVerifiedWork(artist, "work-s2-dispute");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId2;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 disputedToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 40);
        vm.prank(disputer);
        licenseRegistry.dispute(disputedToken);
        vm.warp(T0 + 60);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, disputedToken));
        vault.payLicense(disputedToken, 100, T0 + 35, T0 + 45, 10, keccak256("straddle-dispute"));

        // superseded grant straddle
        uint256 workId3 = _registerVerifiedWork(artist, "work-s2-supersede");
        p = _grantParams();
        p.workId = workId3;
        p.deedHash = keccak256("old");
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 oldToken = licenseRegistry.totalGrants();
        p.deedHash = keccak256("new");
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 newToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 70);
        vm.prank(artist);
        licenseRegistry.supersede(oldToken, newToken);
        vm.warp(T0 + 90);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, oldToken));
        vault.payLicense(oldToken, 100, T0 + 65, T0 + 75, 10, keccak256("straddle-super"));
    }

    function test_rejectsPeriodsStraddlingSourceTermination() public {
        _fundLab(5_000);

        // work voided mid-period
        uint256 workId = _registerVerifiedWork(artist, "work-s2-void");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 workVoidToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 100);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.warp(T0 + 120);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.SourceNotVerifiedAtPeriod.selector, workVoidToken));
        vault.payLicense(workVoidToken, 100, T0 + 95, T0 + 105, 10, keccak256("straddle-void"));
        // period ending exactly at the void is allowed
        vm.prank(lab);
        vault.payLicense(workVoidToken, 100, T0 + 95, T0 + 100, 10, keccak256("boundary-void"));
        assertEq(vault.accrued(artist), 100);

        // collective root voided mid-period
        bytes32 root = keccak256("root-s2");
        _registerVerifiedRoot(root);
        p = _grantParams();
        p.workId = 0;
        p.worksRoot = root;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 rootToken = licenseRegistry.totalGrants();
        vm.warp(T0 + 130);
        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);
        vm.prank(arbiter);
        workRegistry.adjudicateWorksRoot(root, true);
        vm.warp(T0 + 150);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.SourceNotVerifiedAtPeriod.selector, rootToken));
        vault.payLicense(rootToken, 100, T0 + 125, T0 + 135, 10, keccak256("straddle-root"));
    }

    // ------------------------------------------------------------------
    // R3: in-arrears settlement for expired / terminated grants
    // ------------------------------------------------------------------

    function test_settlesInArrearsAfterLicenseExpiry() public {
        uint64 start = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = start;
        p.validTo = start + 100;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        _fundLab(1_000);

        vm.warp(start + 200);
        assertFalse(licenseRegistry.isActive(tokenId));

        vm.prank(lab);
        vault.payLicense(tokenId, 100, start + 10, start + 90, 10, keccak256("arrears"));
        assertEq(vault.accrued(artist), 100);
    }

    function test_revokedGrantSettlesPreTerminationUsage() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        _fundLab(1_000);
        vm.warp(T0 + 10);
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        vm.warp(T0 + 20);

        // usage before revocation settles
        vm.prank(lab);
        vault.payLicense(tokenId, 100, T0 + 1, T0 + 5, 10, keccak256("pre"));
        assertEq(vault.accrued(artist), 100);

        // usage starting at/after revocation does not
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.LicenseNotActive.selector, tokenId));
        vault.payLicense(tokenId, 100, T0 + 10, T0 + 15, 10, keccak256("post"));
    }

    function test_workVoidedAfterPeriodStillSettlesPreVoidUsage() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        _fundLab(1_000);
        vm.warp(T0 + 10);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.warp(T0 + 20);

        // usage before the void settles
        vm.prank(lab);
        vault.payLicense(tokenId, 100, T0 + 1, T0 + 5, 10, keccak256("pre-void"));
        assertEq(vault.accrued(artist), 100);

        // usage after the void does not
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.SourceNotVerifiedAtPeriod.selector, tokenId));
        vault.payLicense(tokenId, 100, T0 + 11, T0 + 15, 10, keccak256("post-void"));
    }

    // ------------------------------------------------------------------
    // M10: beneficiary can withdraw to another address
    // ------------------------------------------------------------------

    function test_withdrawToRedirectsToAnotherAddress() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.warp(T0 + 10);
        _fundLab(500);
        vm.prank(lab);
        vault.payLicense(tokenId, 500, T0 + 1, T0 + 5, 10, keccak256("r"));
        assertEq(vault.accrued(artist), 500);

        // only the accrued account can use its balance, redirected to any non-zero target
        vm.prank(artist);
        vm.expectRevert(RoyaltyVault.ZeroAddress.selector);
        vault.withdrawTo(address(0));

        uint256 before = usdc.balanceOf(other);
        vm.prank(artist);
        vault.withdrawTo(other);
        assertEq(usdc.balanceOf(other), before + 500);
        assertEq(usdc.balanceOf(artist), 0);
        assertEq(vault.accrued(artist), 0);

        // nothing left -> revert
        vm.prank(artist);
        vm.expectRevert(RoyaltyVault.NothingToWithdraw.selector);
        vault.withdrawTo(other);
    }

    // ------------------------------------------------------------------
    // L1: fee-on-transfer tokens are accounted by amount received
    // ------------------------------------------------------------------

    function test_feeOnTransferTokenCreditsReceivedAmount() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        VaultFeeToken feeToken = new VaultFeeToken();
        RoyaltyVault feeVault = new RoyaltyVault(IERC20(address(feeToken)), licenseRegistry);

        vm.warp(T0 + 10);
        feeToken.mint(lab, 1_000);
        vm.prank(lab);
        feeToken.approve(address(feeVault), 1_000);

        vm.prank(lab);
        feeVault.payLicense(tokenId, 1_000, T0 + 1, T0 + 5, 10, keccak256("r"));

        assertEq(feeVault.accrued(artist), 900);
        assertEq(feeVault.totalPaid(tokenId), 900);
        assertEq(feeToken.balanceOf(address(feeVault)), 900);
        assertEq(feeToken.balanceOf(lab), 0);

        // withdrawal is itself a fee-on-transfer, so the artist receives 90% of accrued
        vm.prank(artist);
        feeVault.withdraw();
        assertEq(feeToken.balanceOf(artist), 810);
        assertEq(feeToken.balanceOf(address(feeVault)), 0);
    }

    function test_periodMustLieInsideGrantWindow() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = uint64(T0 + 50);
        p.validTo = uint64(T0 + 200);
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        _fundLab(10_000);
        vm.warp(T0 + 100);
        assertTrue(licenseRegistry.isActive(tokenId));

        // period starts before validFrom
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(RoyaltyVault.PeriodOutsideGrant.selector, tokenId));
        vault.payLicense(tokenId, 100, T0, T0 + 60, 10, keccak256("r"));

        // a period inside the window succeeds
        vm.prank(lab);
        vault.payLicense(tokenId, 100, T0 + 50, T0 + 100, 10, keccak256("ok"));
        assertEq(vault.accrued(artist), 100);
    }
}
