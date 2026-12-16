// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";

contract RoyaltyVaultTest is RegistryTestBase {

    function _fundLab(uint256 amount) internal {
        usdc.mint(lab, amount);
        _approveUsdc(lab, address(vault), amount);
    }

    function test_credits100PercentAndWithdraws() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint256 amount = 1000e6;
        _fundLab(amount);

        uint64 nowTs = uint64(block.timestamp);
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
        uint64 nowTs = uint64(block.timestamp);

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

        _fundLab(10_000);
        uint64 nowTs = uint64(block.timestamp);
        vm.prank(lab);
        vault.payLicense(tokenId, 10_000, nowTs - 100, nowTs, 50, keccak256("r"));

        assertEq(vault.accrued(other), 10_000);
        assertEq(vault.accrued(artist), 0);
    }

    function test_hasNoProtocolFeeAndNoAdminFunctions() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        _fundLab(1_000);
        uint64 nowTs = uint64(block.timestamp);
        vm.prank(lab);
        vault.payLicense(tokenId, 1_000, nowTs - 1, nowTs, 10, keccak256("r"));
        assertEq(vault.accrued(artist), 1_000);

        // No fee/admin entry points exist on the vault.
        (bool ok, ) = address(vault).call(abi.encodeWithSignature("setFee(uint16,address)", 100, other));
        assertFalse(ok);
        (ok, ) = address(vault).call(abi.encodeWithSignature("feeBps()"));
        assertFalse(ok);
    }

    function testfuzz_paymentCreditsExactlyTheAmount(uint96 amount, uint64 units) public {
        vm.assume(amount > 0);
        (, uint256 tokenId) = _issueSimpleGrant();
        usdc.mint(lab, uint256(amount));
        _approveUsdc(lab, address(vault), uint256(amount));
        uint64 nowTs = uint64(block.timestamp);
        vm.prank(lab);
        vault.payLicense(tokenId, uint256(amount), nowTs - 1, nowTs, uint256(units), keccak256("fuzz"));
        assertEq(vault.accrued(artist), uint256(amount));
        assertEq(vault.totalUnits(tokenId), uint256(units));
    }
}
