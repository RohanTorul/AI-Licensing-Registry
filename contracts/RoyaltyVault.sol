// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Types} from "./Types.sol";
import {LicenseRegistry} from "./LicenseRegistry.sol";
import {Time} from "./libraries/Time.sol";

/// @title RoyaltyVault
/// @notice Settles metered usage payments against a license token.
/// @dev    100% of each payment accrues to the grant's `beneficiary`; there is
///         no protocol fee, no admin and no upgrade path. Optional third parties
///         (collectives, guilds, auditors) can be set as `beneficiary` when the
///         grant is issued.
///
///         The ledger records the entitlement; a payment processor may off-ramp
///         the same events to fiat instead of forcing artists on-chain.
///
///         Beneficiaries receive accrued funds via `withdraw()` or `withdrawTo(to)`.
///         There is deliberately no admin rescue function: ERC-20 tokens sent directly
///         to this contract (not through `payLicense`) cannot be recovered, so grant
///         beneficiaries must be addresses/contracts able to call withdraw/withdrawTo.
contract RoyaltyVault is ReentrancyGuard {
    using SafeERC20 for IERC20;

    error ZeroAmount();
    error ZeroAddress();
    error InvalidPeriod();
    error UnknownLicense(uint256 tokenId);
    error LicenseNotActive(uint256 tokenId);
    error NotAuthorizedPayer(uint256 tokenId, address caller);
    error PeriodOutsideGrant(uint256 tokenId);
    error SourceNotVerifiedAtPeriod(uint256 tokenId);
    error ZeroUnits();
    error ZeroReportHash();
    error FuturePeriod();
    error NothingToWithdraw();

    event UsagePaid(
        uint256 indexed licenseTokenId,
        address indexed payer,
        address indexed beneficiary,
        uint256 amount,
        uint64 periodStart,
        uint64 periodEnd,
        uint256 units,
        bytes32 reportHash
    );
    event Withdrawn(address indexed account, uint256 amount);
    event WithdrawnTo(address indexed account, address indexed to, uint256 amount);

    IERC20 public immutable paymentToken;
    LicenseRegistry public immutable licenseRegistry;

    mapping(address => uint256) public accrued;
    mapping(uint256 => uint256) public totalPaid;
    mapping(uint256 => uint256) public totalUnits;
    mapping(uint256 => uint256) public reportCount;

    constructor(IERC20 paymentToken_, LicenseRegistry licenseRegistry_) {
        if (address(paymentToken_) == address(0)) revert ZeroAddress();
        if (address(licenseRegistry_) == address(0)) revert ZeroAddress();
        paymentToken = paymentToken_;
        licenseRegistry = licenseRegistry_;
    }

    /// @notice Pay for metered usage under a license, with a report commitment.
    /// @param licenseTokenId license token the usage is attributed to
    /// @param amount total payment in `paymentToken` base units
    /// @param periodStart inclusive period start (unix seconds)
    /// @param periodEnd exclusive period end (unix seconds)
    /// @param units metered usage (e.g. characters, minutes, model calls)
    /// @param reportHash keccak256 of the signed usage report JSON (non-zero)
    /// @dev   Only the current holder or an active renter may pay. Payments are final:
    ///        there is no admin or reversal path by design, so payers must validate
    ///        the token, period and amount before calling.
    function payLicense(
        uint256 licenseTokenId,
        uint256 amount,
        uint64 periodStart,
        uint64 periodEnd,
        uint256 units,
        bytes32 reportHash
    ) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (units == 0) revert ZeroUnits();
        if (reportHash == bytes32(0)) revert ZeroReportHash();
        if (periodEnd <= periodStart) revert InvalidPeriod();
        if (Time.nowTs() < periodEnd) revert FuturePeriod();

        // `grantOf` now reverts for unknown ids; check existence first so callers get
        // the vault's stable UnknownLicense error for both malformed and unknown ids.
        if (!licenseRegistry.exists(licenseTokenId)) revert UnknownLicense(licenseTokenId);
        Types.Grant memory g = licenseRegistry.grantOf(licenseTokenId);
        if (g.status == Types.GrantStatus.None) revert UnknownLicense(licenseTokenId);
        // Voided grants are treated as never valid. Other terminated/expired grants may
        // still settle usage accrued inside their validity window (arrears invoicing).
        if (g.status == Types.GrantStatus.Voided) revert LicenseNotActive(licenseTokenId);
        // License window is half-open [validFrom, validTo): periodEnd may equal validTo.
        if (periodStart < g.validFrom || (g.validTo != 0 && periodEnd > g.validTo)) {
            revert PeriodOutsideGrant(licenseTokenId);
        }
        // The grant itself must have been continuously active for the whole period:
        // revocations/supersedes/dispute gaps (even those later reinstated) reject it.
        if (!licenseRegistry.wasActiveThroughout(licenseTokenId, periodStart, periodEnd)) {
            revert LicenseNotActive(licenseTokenId);
        }
        // The current holder, or a recorded renter whose rental covered the whole period,
        // may settle. Renters can still pay in arrears after the rental expires.
        if (!licenseRegistry.wasAuthorizedUserFor(licenseTokenId, msg.sender, periodStart, periodEnd)) {
            revert NotAuthorizedPayer(licenseTokenId, msg.sender);
        }
        // The source work/root must have been Verified for the whole period.
        if (!licenseRegistry.wasLicensedThroughout(licenseTokenId, periodStart, periodEnd)) {
            revert SourceNotVerifiedAtPeriod(licenseTokenId);
        }

        // Credit the amount actually received, so transfer-fee tokens cannot over-count.
        uint256 balanceBefore = paymentToken.balanceOf(address(this));
        paymentToken.safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = paymentToken.balanceOf(address(this)) - balanceBefore;
        if (received == 0) revert ZeroAmount();

        accrued[g.beneficiary] += received;
        totalPaid[licenseTokenId] += received;
        totalUnits[licenseTokenId] += units;
        reportCount[licenseTokenId] += 1;

        emit UsagePaid(licenseTokenId, msg.sender, g.beneficiary, received, periodStart, periodEnd, units, reportHash);
    }

    function withdraw() external nonReentrant {
        uint256 amount = accrued[msg.sender];
        if (amount == 0) revert NothingToWithdraw();

        accrued[msg.sender] = 0;
        paymentToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Withdraw accrued funds to a different address (e.g. a treasury or multisig).
    function withdrawTo(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        uint256 amount = accrued[msg.sender];
        if (amount == 0) revert NothingToWithdraw();

        accrued[msg.sender] = 0;
        paymentToken.safeTransfer(to, amount);
        emit WithdrawnTo(msg.sender, to, amount);
    }
}
