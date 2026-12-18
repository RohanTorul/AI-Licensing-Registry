// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Types} from "./Types.sol";
import {WorkRegistry} from "./WorkRegistry.sol";
import {IERC4907} from "./interfaces/IERC4907.sol";
import {IERC5192} from "./interfaces/IERC5192.sol";
import {Time} from "./libraries/Time.sol";

/// @title LicenseRegistry
/// @notice Each license is an NFT (originally ERC-721) that records an immutable
///         grant of rights, anchored by content hashes, and can be:
///           - soulbound (lockable, EIP-5192) for exclusive / revocable deals,
///           - time-rented to a sub-user (ERC-4907),
///           - appended-only: revocation / voiding are status events, never deletions.
/// @dev    All state transitions are emitted as events; the effective status is
///         replayable from the log and `wasValidAt` gives a lightweight historical check.
contract LicenseRegistry is ERC721, AccessControl, IERC4907, IERC5192, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant DISPUTER_ROLE = keccak256("DISPUTER_ROLE");
    bytes32 public constant ARBITER_ROLE = keccak256("ARBITER_ROLE");

    error ZeroHash();
    error ZeroAddress();
    error UnknownGrant(uint256 tokenId);
    error InvalidWorkReference();
    error WorkNotLicensable(uint256 workId);
    error WorksRootNotLicensable(bytes32 root);
    error NotWorksRootOwner(bytes32 root, address caller);
    error NotClaimant(uint256 workId, address caller);
    error InvalidWindow();
    error InvalidStatus(uint256 tokenId, Types.GrantStatus status);
    error NotGrantor(uint256 tokenId, address caller);
    error NotAuthorized(uint256 tokenId, address caller);
    error TokenNotTransferable(uint256 tokenId);
    error ExclusiveMustBeNonTransferable();
    error ExclusiveConflict(uint256 workId, uint256 existingTokenId);
    error ExclusiveRequiresWork();
    error ExclusiveNotRentable();
    error InvalidExpiry();
    error InvalidSuccessor(uint256 tokenId, uint256 successorTokenId);
    error NotDisputed(uint256 tokenId, Types.GrantStatus status);
    error UnknownOffer(uint256 offerId);
    error OfferNotOpen(uint256 offerId, Types.OfferStatus status);
    error OfferExpired(uint256 offerId);
    error NotOfferGrantor(uint256 offerId, address caller);
    error InvalidPrice();
    error PriceTransferMismatch(uint256 expected, uint256 received);

    event GrantIssued(
        uint256 indexed tokenId, uint256 indexed workId, address indexed grantor, address holder, bytes32 deedHash
    );
    event GrantTransferred(uint256 indexed tokenId, address indexed from, address indexed to);
    event GrantRevoked(uint256 indexed tokenId, address indexed by);
    event GrantSuperseded(uint256 indexed tokenId, address indexed by, uint256 indexed supersededBy);
    event GrantDisputed(uint256 indexed tokenId, address indexed by);
    event GrantAdjudicated(uint256 indexed tokenId, bool voided, address indexed arbiter);
    event OfferCreated(uint256 indexed offerId, address indexed grantor, uint256 indexed workId, uint256 price);
    event OfferCancelled(uint256 indexed offerId, address indexed by);
    event OfferAccepted(uint256 indexed offerId, address indexed acceptedBy, uint256 indexed tokenId, uint256 price);

    struct GrantParams {
        uint256 workId; // single-work grant
        bytes32 worksRoot; // collective Merkle-root grant (use leafFor(workId))
        bytes32 deedHash; // keccak256(license text)
        bytes32 scopeHash; // keccak256(ODRL-style scope JSON)
        uint64 validFrom; // 0 => block.timestamp
        uint64 validTo; // 0 => perpetual
        bool transferable;
        bool exclusive;
        address holder;
        address beneficiary; // 0 => grantor
    }

    struct OfferParams {
        address token; // ERC-20 for the upfront price (0 when price == 0)
        uint256 workId;
        bytes32 worksRoot;
        bytes32 deedHash;
        bytes32 scopeHash;
        uint64 licenseValidFrom; // 0 => accept time
        uint64 licenseValidTo; // 0 => perpetual
        uint64 offerExpiresAt; // 0 => never expires
        uint256 price; // upfront price in `token` base units (0 => free)
        bool transferable;
        bool exclusive;
        address beneficiary; // 0 => grantor
    }

    WorkRegistry public immutable workRegistry;

    uint256 private _nextId;
    mapping(uint256 => Types.Grant) private _grants;
    // Append-only grant-active intervals (closed on revoke/supersede/dispute/void, reopened
    // on reinstatement) so dispute gaps stay invalid in history and arrears settlement.
    mapping(uint256 => Types.TimeInterval[]) private _grantIntervals;
    mapping(uint256 => address) private _users;
    mapping(uint256 => uint64) private _userSince;
    mapping(uint256 => uint64) private _userExpires;
    // Append-only rental history per token and renter (kept for arrears settlement
    // even after the active rental is replaced or cleared by revoke/dispute/void/transfer).
    mapping(uint256 => mapping(address => Types.TimeInterval[])) private _rentalIntervals;
    // Append-only ownership history per token and owner (for historical payer attribution).
    mapping(uint256 => mapping(address => Types.TimeInterval[])) private _ownerIntervals;
    mapping(uint256 => uint256) private _exclusiveGrant; // workId => exclusive tokenId
    uint256 private _nextOfferId;
    mapping(uint256 => Types.Offer) private _offers;

    constructor(address admin, WorkRegistry workRegistry_) ERC721("AILicense", "AIL") {
        if (admin == address(0)) revert ZeroAddress();
        if (address(workRegistry_) == address(0)) revert ZeroAddress();
        workRegistry = workRegistry_;
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(DISPUTER_ROLE, admin);
        _grantRole(ARBITER_ROLE, admin);
    }

    // ---------------------------------------------------------------------
    // Issuance
    // ---------------------------------------------------------------------

    /// @notice Issue a license. Caller must be the claimant of a verified work
    ///         (or, for a Merkle-root grant, the designated grantor).
    function grant(GrantParams calldata p) external nonReentrant returns (uint256 tokenId) {
        return _issue(msg.sender, p);
    }

    function _issue(address grantor, GrantParams memory p) internal returns (uint256 tokenId) {
        if (grantor == address(0)) revert ZeroAddress();
        bool single = p.workId != 0;
        bool collective = p.worksRoot != bytes32(0);
        if (single == collective) revert InvalidWorkReference();
        if (p.deedHash == bytes32(0) || p.scopeHash == bytes32(0)) revert ZeroHash();
        if (p.holder == address(0)) revert ZeroAddress();
        if (p.exclusive && p.transferable) revert ExclusiveMustBeNonTransferable();

        uint64 nowTs = Time.nowTs();
        uint64 start = p.validFrom == 0 ? nowTs : p.validFrom;
        if (p.validTo != 0 && p.validTo <= start) revert InvalidWindow();
        // A license that is already expired at issuance is rejected.
        if (p.validTo != 0 && p.validTo <= nowTs) revert InvalidWindow();

        if (single) {
            if (workRegistry.claimantOf(p.workId) != grantor) {
                revert NotClaimant(p.workId, grantor);
            }
            if (!workRegistry.isLicensable(p.workId)) {
                revert WorkNotLicensable(p.workId);
            }
            if (p.exclusive) {
                uint256 existing = _exclusiveGrant[p.workId];
                // Block on any live exclusive, including one that starts in the future.
                if (existing != 0 && _isLive(existing)) {
                    revert ExclusiveConflict(p.workId, existing);
                }
            }
        } else {
            // Collective grants require a registered, verifier-attested root owned by
            // the grantor.
            if (workRegistry.worksRootOwner(p.worksRoot) != grantor) {
                revert NotWorksRootOwner(p.worksRoot, grantor);
            }
            if (!workRegistry.isWorksRootLicensable(p.worksRoot)) {
                revert WorksRootNotLicensable(p.worksRoot);
            }
            if (p.exclusive) revert ExclusiveRequiresWork();
        }

        tokenId = ++_nextId;
        _grants[tokenId] = Types.Grant({
            workId: p.workId,
            worksRoot: p.worksRoot,
            grantor: grantor,
            beneficiary: p.beneficiary == address(0) ? grantor : p.beneficiary,
            deedHash: p.deedHash,
            scopeHash: p.scopeHash,
            validFrom: start,
            validTo: p.validTo,
            mintedAt: Time.nowTs(),
            revokedAt: 0,
            transferable: p.transferable,
            exclusive: p.exclusive,
            status: Types.GrantStatus.Active,
            supersededBy: 0
        });

        _grantIntervals[tokenId].push(Types.TimeInterval({start: nowTs, end: 0}));

        // State is final before any external interaction (including ERC-721 receiver hooks).
        if (p.exclusive) {
            _exclusiveGrant[p.workId] = tokenId;
        }
        _safeMint(p.holder, tokenId);
        // Business events follow the ERC-721 Transfer log so indexers see mint first.
        // Both callers (grant/acceptOffer) are nonReentrant and state is already final.
        if (!p.transferable) {
            // forge-lint: disable-next-line(reentrancy-events)
            emit Locked(tokenId);
        }
        // forge-lint: disable-next-line(reentrancy-events)
        emit GrantIssued(tokenId, p.workId, grantor, p.holder, p.deedHash);
    }

    // ---------------------------------------------------------------------
    // Standing offers: anyone can buy a license on the artist's published terms
    // ---------------------------------------------------------------------

    /// @notice Publish a standing license offer. Caller becomes the grantor.
    function createOffer(OfferParams calldata p) external nonReentrant returns (uint256 offerId) {
        bool single = p.workId != 0;
        bool collective = p.worksRoot != bytes32(0);
        if (single == collective) revert InvalidWorkReference();
        if (p.deedHash == bytes32(0) || p.scopeHash == bytes32(0)) revert ZeroHash();
        if (p.exclusive && p.transferable) revert ExclusiveMustBeNonTransferable();
        if (p.exclusive && !single) revert ExclusiveRequiresWork();
        if (p.price != 0 && p.token == address(0)) revert InvalidPrice();

        uint64 nowTs = Time.nowTs();
        uint64 start = p.licenseValidFrom == 0 ? nowTs : p.licenseValidFrom;
        if (p.licenseValidTo != 0 && p.licenseValidTo <= start) revert InvalidWindow();
        // Offers whose license window is already over cannot be published.
        if (p.licenseValidTo != 0 && p.licenseValidTo <= nowTs) revert InvalidWindow();
        if (p.offerExpiresAt != 0 && p.offerExpiresAt <= nowTs) revert InvalidExpiry();

        if (single) {
            if (workRegistry.claimantOf(p.workId) != msg.sender) {
                revert NotClaimant(p.workId, msg.sender);
            }
            if (!workRegistry.isLicensable(p.workId)) {
                revert WorkNotLicensable(p.workId);
            }
        } else {
            if (workRegistry.worksRootOwner(p.worksRoot) != msg.sender) {
                revert NotWorksRootOwner(p.worksRoot, msg.sender);
            }
            if (!workRegistry.isWorksRootLicensable(p.worksRoot)) {
                revert WorksRootNotLicensable(p.worksRoot);
            }
        }

        offerId = ++_nextOfferId;
        _offers[offerId] = Types.Offer({
            grantor: msg.sender,
            beneficiary: p.beneficiary == address(0) ? msg.sender : p.beneficiary,
            token: p.token,
            workId: p.workId,
            worksRoot: p.worksRoot,
            deedHash: p.deedHash,
            scopeHash: p.scopeHash,
            licenseValidFrom: p.licenseValidFrom,
            licenseValidTo: p.licenseValidTo,
            offerExpiresAt: p.offerExpiresAt,
            price: p.price,
            transferable: p.transferable,
            exclusive: p.exclusive,
            status: Types.OfferStatus.Open,
            acceptedBy: address(0),
            acceptedGrantTokenId: 0
        });

        emit OfferCreated(offerId, msg.sender, p.workId, p.price);
    }

    /// @notice Grantor withdraws an open offer.
    function cancelOffer(uint256 offerId) external nonReentrant {
        Types.Offer storage o = _offer(offerId);
        if (msg.sender != o.grantor) revert NotOfferGrantor(offerId, msg.sender);
        if (o.status != Types.OfferStatus.Open) revert OfferNotOpen(offerId, o.status);

        o.status = Types.OfferStatus.Cancelled;
        emit OfferCancelled(offerId, msg.sender);
    }

    /// @notice Accept an open offer: pay the upfront price and receive the grant.
    /// @dev    The upfront price goes directly from the acceptor to the offer's
    ///         beneficiary. No intermediary and no protocol fee is involved.
    function acceptOffer(uint256 offerId) external nonReentrant returns (uint256 tokenId) {
        Types.Offer storage o = _offer(offerId);
        if (o.status != Types.OfferStatus.Open) revert OfferNotOpen(offerId, o.status);
        if (o.offerExpiresAt != 0 && Time.nowTs() >= o.offerExpiresAt) {
            revert OfferExpired(offerId);
        }

        // Effects before interactions.
        o.status = Types.OfferStatus.Accepted;
        o.acceptedBy = msg.sender;

        // Self-payment (acceptor == beneficiary) is a no-op transfer: skip it entirely so
        // the zero balance delta does not trip the received-amount check below.
        if (o.price != 0 && msg.sender != o.beneficiary) {
            IERC20 token = IERC20(o.token);
            // Measure the actual received amount: tokens with transfer fees are rejected
            // rather than silently under-paying the beneficiary.
            uint256 before = token.balanceOf(o.beneficiary);
            token.safeTransferFrom(msg.sender, o.beneficiary, o.price);
            uint256 received = token.balanceOf(o.beneficiary) - before;
            if (received != o.price) revert PriceTransferMismatch(o.price, received);
        }

        tokenId = _issue(
            o.grantor,
            GrantParams({
                workId: o.workId,
                worksRoot: o.worksRoot,
                deedHash: o.deedHash,
                scopeHash: o.scopeHash,
                validFrom: o.licenseValidFrom,
                validTo: o.licenseValidTo,
                transferable: o.transferable,
                exclusive: o.exclusive,
                holder: msg.sender,
                beneficiary: o.beneficiary
            })
        );
        o.acceptedGrantTokenId = tokenId;

        // `price` is the agreed offer price. When the acceptor is also the beneficiary
        // the self-payment is a no-op and no tokens move, so indexers must not treat
        // this field as a transfer amount in that case.
        // acceptOffer is nonReentrant and all state effects precede external calls; the
        // event is emitted last so it can include the minted tokenId (audit M2).
        // forge-lint: disable-next-line(reentrancy-events)
        emit OfferAccepted(offerId, msg.sender, tokenId, o.price);
    }

    function offerOf(uint256 offerId) external view returns (Types.Offer memory) {
        return _offer(offerId);
    }

    function totalOffers() external view returns (uint256) {
        return _nextOfferId;
    }

    function _offer(uint256 offerId) private view returns (Types.Offer storage) {
        if (offerId == 0 || offerId > _nextOfferId) revert UnknownOffer(offerId);
        return _offers[offerId];
    }

    // ---------------------------------------------------------------------
    // Lifecycle
    // ---------------------------------------------------------------------

    /// @notice Grantor cancels a live license. History is preserved; status changes.
    function revoke(uint256 tokenId) external nonReentrant {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None) revert UnknownGrant(tokenId);
        if (msg.sender != g.grantor) revert NotGrantor(tokenId, msg.sender);
        if (g.status != Types.GrantStatus.Active) {
            revert InvalidStatus(tokenId, g.status);
        }

        uint64 nowTs = Time.nowTs();
        g.status = Types.GrantStatus.Revoked;
        g.revokedAt = nowTs;
        _closeGrantInterval(tokenId, nowTs);
        _clearExclusive(tokenId, g.workId);
        _clearUser(tokenId);
        emit GrantRevoked(tokenId, msg.sender);
    }

    /// @notice Grantor marks a grant as replaced by a specific successor grant.
    function supersede(uint256 tokenId, uint256 successorTokenId) external nonReentrant {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None) revert UnknownGrant(tokenId);
        if (msg.sender != g.grantor) revert NotGrantor(tokenId, msg.sender);
        if (g.status != Types.GrantStatus.Active) {
            revert InvalidStatus(tokenId, g.status);
        }
        if (successorTokenId == 0 || successorTokenId == tokenId) {
            revert InvalidSuccessor(tokenId, successorTokenId);
        }
        Types.Grant storage successor = _grants[successorTokenId];
        // The replacement must be a live (Active, non-expired) grant by the same grantor
        // over the same work/root.
        if (
            successor.status == Types.GrantStatus.None || successor.grantor != msg.sender || !_isLive(successorTokenId)
                || successor.workId != g.workId || successor.worksRoot != g.worksRoot
        ) {
            revert InvalidSuccessor(tokenId, successorTokenId);
        }

        uint64 nowTs = Time.nowTs();
        g.status = Types.GrantStatus.Superseded;
        g.revokedAt = nowTs;
        g.supersededBy = successorTokenId;
        _closeGrantInterval(tokenId, nowTs);
        _clearExclusive(tokenId, g.workId);
        _clearUser(tokenId);
        emit GrantSuperseded(tokenId, msg.sender, successorTokenId);
    }

    /// @notice Verifier / arbiter flags a grant as contested (e.g. forged mint).
    function dispute(uint256 tokenId) external nonReentrant onlyRole(DISPUTER_ROLE) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None) revert UnknownGrant(tokenId);
        if (g.status != Types.GrantStatus.Active) {
            revert InvalidStatus(tokenId, g.status);
        }

        uint64 nowTs = Time.nowTs();
        g.status = Types.GrantStatus.Disputed;
        g.revokedAt = nowTs;
        _closeGrantInterval(tokenId, nowTs);
        _clearUser(tokenId);
        emit GrantDisputed(tokenId, msg.sender);
    }

    /// @notice Arbiter resolves a dispute: void the license or reinstate it.
    function adjudicate(uint256 tokenId, bool voided) external nonReentrant onlyRole(ARBITER_ROLE) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None) revert UnknownGrant(tokenId);
        if (g.status != Types.GrantStatus.Disputed) {
            revert NotDisputed(tokenId, g.status);
        }

        if (voided) {
            uint64 nowTs = Time.nowTs();
            g.status = Types.GrantStatus.Voided;
            g.revokedAt = nowTs;
            _closeGrantInterval(tokenId, nowTs);
            _clearExclusive(tokenId, g.workId);
            _clearUser(tokenId);
        } else {
            // Reinstating an exclusive must not create a second live exclusive.
            if (g.exclusive && g.workId != 0) {
                uint256 existing = _exclusiveGrant[g.workId];
                if (existing != 0 && existing != tokenId && _isLive(existing)) {
                    revert ExclusiveConflict(g.workId, existing);
                }
                _exclusiveGrant[g.workId] = tokenId;
            }
            uint64 nowTs = Time.nowTs();
            g.status = Types.GrantStatus.Active;
            g.revokedAt = 0;
            _grantIntervals[tokenId].push(Types.TimeInterval({start: nowTs, end: 0}));
        }
        emit GrantAdjudicated(tokenId, voided, msg.sender);
    }

    /// @notice Arbiter voids an obviously fraudulent grant without a prior dispute.
    function voidGrant(uint256 tokenId) external nonReentrant onlyRole(ARBITER_ROLE) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None) revert UnknownGrant(tokenId);
        if (g.status != Types.GrantStatus.Active && g.status != Types.GrantStatus.Disputed) {
            revert InvalidStatus(tokenId, g.status);
        }

        uint64 nowTs = Time.nowTs();
        g.status = Types.GrantStatus.Voided;
        g.revokedAt = nowTs;
        _closeGrantInterval(tokenId, nowTs);
        _clearExclusive(tokenId, g.workId);
        _clearUser(tokenId);
        emit GrantAdjudicated(tokenId, true, msg.sender);
    }

    // ---------------------------------------------------------------------
    // ERC-4907: time-bounded rental of a right
    // ---------------------------------------------------------------------

    /// @notice Assign a temporary user (e.g. a lab renting use rights for a term).
    /// @dev    Deliberate ERC-4907 deviation: only the current holder can rent; ERC-721
    ///         approvals (including `setApprovalForAll` operators such as marketplaces)
    ///         cannot rent out someone else's license even though the standard would
    ///         allow approved operators.
    function setUser(uint256 tokenId, address user, uint64 expires) external nonReentrant {
        address owner = _requireOwned(tokenId);
        if (msg.sender != owner) revert NotAuthorized(tokenId, msg.sender);
        Types.Grant storage g = _grants[tokenId];
        // Exclusive grants cannot be shared; renting one out would defeat exclusivity.
        if (g.exclusive) revert ExclusiveNotRentable();
        if (g.status != Types.GrantStatus.Active || !_isActive(tokenId)) {
            revert InvalidStatus(tokenId, g.status);
        }
        uint64 nowTs = Time.nowTs();
        if (user != address(0) && expires <= nowTs) revert InvalidExpiry();

        address oldUser = _users[tokenId];
        if (oldUser != address(0) && oldUser != user) {
            // A different renter replaces the active one: close the old record at now.
            _closeActiveRental(tokenId, oldUser, nowTs);
        }

        if (user == address(0)) {
            if (oldUser != address(0) || _userExpires[tokenId] != 0) {
                delete _users[tokenId];
                delete _userSince[tokenId];
                delete _userExpires[tokenId];
                emit UpdateUser(tokenId, address(0), 0);
            }
            return;
        }

        if (oldUser == user && _userExpires[tokenId] > nowTs) {
            // Extending/shortening the same still-active renter: keep the original
            // rental start so the renter's arrears window is not shortened.
            Types.TimeInterval[] storage list = _rentalIntervals[tokenId][user];
            if (list.length != 0) {
                list[list.length - 1].end = expires;
                _userExpires[tokenId] = expires;
                emit UpdateUser(tokenId, user, expires);
                return;
            }
        }

        // New rental period for this renter.
        _rentalIntervals[tokenId][user].push(Types.TimeInterval({start: nowTs, end: expires}));
        _users[tokenId] = user;
        _userSince[tokenId] = nowTs;
        _userExpires[tokenId] = expires;
        emit UpdateUser(tokenId, user, expires);
    }

    /// @notice ERC-4907: returns the user, or zero once `expires <= Time.nowTs()`.
    function userOf(uint256 tokenId) public view returns (address) {
        if (uint256(_userExpires[tokenId]) > uint256(Time.nowTs())) {
            return _users[tokenId];
        }
        return address(0);
    }

    function userExpires(uint256 tokenId) external view returns (uint256) {
        return _userExpires[tokenId];
    }

    /// @notice Raw active-rental fields (user, since, expires). Cleared on transfer,
    ///         revoke, void, dispute and supersede. Rental history for arrears settlement
    ///         is retained separately as append-only intervals and queried through
    ///         `wasAuthorizedUserFor`.
    function rentalOf(uint256 tokenId) external view returns (address user, uint64 since, uint64 expires) {
        return (_users[tokenId], _userSince[tokenId], _userExpires[tokenId]);
    }

    /// @notice True if `who` may settle usage for the period [periodStart, periodEnd):
    ///         an owner or renter whose recorded ownership/rental interval covered the
    ///         entire period (history survives transfer, expiry, revocation and re-renting;
    ///         a current holder is not blanket-authorized for periods before acquisition).
    function wasAuthorizedUserFor(uint256 tokenId, address who, uint64 periodStart, uint64 periodEnd)
        public
        view
        returns (bool)
    {
        if (who == address(0)) return false;
        if (_coversHistory(_ownerIntervals[tokenId][who], periodStart, periodEnd)) {
            return true;
        }
        return _coversHistory(_rentalIntervals[tokenId][who], periodStart, periodEnd);
    }

    /// @notice True if this license was usable at `ts`: grant existed, was not Voided,
    ///         `ts` was inside `[validFrom, validTo)`, grant was active at `ts`, and the
    ///         underlying work/root was Verified at `ts`. Equivalent to `wasValidAt`.
    function wasLicensedAt(uint256 tokenId, uint64 ts) external view returns (bool) {
        return _wasValidAt(tokenId, ts);
    }

    /// @notice True if this license was usable for the entire half-open period
    ///         `[periodStart, periodEnd)`: grant existed/not Voided, period inside
    ///         `[validFrom, validTo)`, grant was continuously active, and underlying
    ///         work/root was continuously Verified over the period.
    function wasLicensedThroughout(uint256 tokenId, uint64 periodStart, uint64 periodEnd) external view returns (bool) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None || g.status == Types.GrantStatus.Voided) return false;
        if (periodEnd <= periodStart) return false;
        if (periodStart < g.validFrom) return false;
        if (g.validTo != 0 && periodEnd > g.validTo) return false;
        if (!_coversHistory(_grantIntervals[tokenId], periodStart, periodEnd)) return false;
        if (g.workId != 0) {
            return workRegistry.wasVerifiedThroughout(g.workId, periodStart, periodEnd);
        }
        return workRegistry.wasWorksRootVerifiedThroughout(g.worksRoot, periodStart, periodEnd);
    }

    // ---------------------------------------------------------------------
    // EIP-5192: soulbound / locked
    // ---------------------------------------------------------------------

    /// @notice EIP-5192 permanent lock: true when the token is soulbound
    ///         (`transferable == false`) and therefore can never be transferred.
    /// @dev    Liveness (window, work/root verification, revocation) is reported
    ///         separately via `isActive` / `isAuthorizedUser`; temporary
    ///         non-transferability does not toggle `Locked`/`Unlocked` events.
    function locked(uint256 tokenId) external view returns (bool) {
        _requireOwned(tokenId);
        return !_grants[tokenId].transferable;
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice Returns the stored grant. Reverts `UnknownGrant` for tokenId 0 or > totalGrants.
    function grantOf(uint256 tokenId) public view returns (Types.Grant memory) {
        if (tokenId == 0 || tokenId > _nextId) revert UnknownGrant(tokenId);
        return _grants[tokenId];
    }

    function exists(uint256 tokenId) external view returns (bool) {
        return _ownerOf(tokenId) != address(0);
    }

    function totalGrants() external view returns (uint256) {
        return _nextId;
    }

    /// @notice True when status is Active and the wall-clock window is open.
    function isActive(uint256 tokenId) public view returns (bool) {
        return _isActive(tokenId);
    }

    /// @notice True when `who` may exercise the license right now: holder or active renter.
    /// @dev    Returns false for the zero address (which `userOf` uses as "no renter").
    function isAuthorizedUser(uint256 tokenId, address who) external view returns (bool) {
        if (who == address(0)) return false;
        if (!_isActive(tokenId)) return false;
        if (_ownerOf(tokenId) == who) return true;
        return userOf(tokenId) == who;
    }

    /// @notice True if the grant existed, was not Voided, the period lies inside
    ///         `[validFrom, validTo)` and the grant was continuously active for the whole
    ///         half-open period `[periodStart, periodEnd)` (no revoke/dispute/supersede/void
    ///         gap, including a dispute gap later followed by reinstatement).
    /// @dev    Does not check source-work/root verification; combine with
    ///         `wasLicensedThroughout` or use `wasValidAt`/`wasLicensedAt` for full
    ///         point-in-time validity. For full audit reconstruction replay events.
    function wasActiveThroughout(uint256 tokenId, uint64 periodStart, uint64 periodEnd) external view returns (bool) {
        if (periodEnd <= periodStart) return false;
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None || g.status == Types.GrantStatus.Voided) return false;
        if (periodStart < g.validFrom) return false;
        if (g.validTo != 0 && periodEnd > g.validTo) return false;
        return _coversHistory(_grantIntervals[tokenId], periodStart, periodEnd);
    }

    /// @notice Historical check: was this grant within its valid window at `ts`?
    /// @dev    Semantics:
    ///           - `Voided` grants are treated as never valid (forged).
    ///           - `validFrom` is inclusive and `validTo` is exclusive: valid iff
    ///             `validFrom <= ts < validTo` (unless `validTo == 0`, perpetual).
    ///           - Grant-active periods are append-only intervals closed on revoke,
    ///             supersede, dispute and void, and reopened on reinstatement. A dispute
    ///             or revocation gap therefore stays invalid forever, while periods
    ///             before/after it remain valid.
    ///           - The source work/root must also have been `Verified` at `ts`
    ///             (append-only verified intervals in WorkRegistry).
    ///         For full audit reconstruction (transfers, rental history) replay events.
    function wasValidAt(uint256 tokenId, uint64 ts) public view returns (bool) {
        return _wasValidAt(tokenId, ts);
    }

    function _wasValidAt(uint256 tokenId, uint64 ts) private view returns (bool) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status == Types.GrantStatus.None || g.status == Types.GrantStatus.Voided) {
            return false;
        }
        if (ts < g.validFrom || ts < g.mintedAt) return false;
        if (g.validTo != 0 && ts >= g.validTo) return false;
        if (!_grantActiveAt(tokenId, ts)) return false;
        // The grant is only historically valid while its source was Verified.
        if (g.workId != 0) {
            if (!workRegistry.wasVerifiedAt(g.workId, ts)) return false;
        } else {
            if (!workRegistry.wasWorksRootVerifiedAt(g.worksRoot, ts)) return false;
        }
        return true;
    }

    // ---------------------------------------------------------------------
    // Merkle coverage for collective grants
    // ---------------------------------------------------------------------

    /// @notice Leaf convention for work sets: double-hash of the work id.
    function leafFor(uint256 workId) public pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(workId))));
    }

    /// @notice Does the currently-active grant `tokenId` cover work `workId`?
    /// @dev    Returns false for grants that are not currently active (revoked, voided,
    ///         disputed, expired, or whose underlying work/root is no longer verified).
    function isWorkCovered(uint256 tokenId, uint256 workId, bytes32[] calldata proof) external view returns (bool) {
        if (!_isActive(tokenId)) return false;
        Types.Grant storage g = _grants[tokenId];
        if (g.workId != 0) return g.workId == workId;
        return MerkleProof.verifyCalldata(proof, g.worksRoot, leafFor(workId));
    }

    // ---------------------------------------------------------------------
    // ERC-721 plumbing
    // ---------------------------------------------------------------------

    /// @dev Checks transferability after applying the transfer; revert unwinds it.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = super._update(to, tokenId, auth);
        // ERC-721 self-transfer is a no-op for AILR history and active rental state
        // (the standard Transfer(from, from, tokenId) event is still emitted by super).
        if (from != address(0) && from == to) {
            return from;
        }
        uint64 nowTs = Time.nowTs();
        if (from == address(0) && to != address(0)) {
            _ownerIntervals[tokenId][to].push(Types.TimeInterval({start: nowTs, end: 0}));
        } else if (from != address(0) && to != address(0)) {
            Types.Grant storage g = _grants[tokenId];
            if (!g.transferable) revert TokenNotTransferable(tokenId);
            // Transfers are only allowed while the grant is fully live (active status,
            // open validity window, and a still-verified underlying work/root).
            if (g.status != Types.GrantStatus.Active || !_isActive(tokenId)) {
                revert InvalidStatus(tokenId, g.status);
            }
            _closeOwnerInterval(tokenId, from, nowTs);
            _ownerIntervals[tokenId][to].push(Types.TimeInterval({start: nowTs, end: 0}));
            _clearUser(tokenId);
            emit GrantTransferred(tokenId, from, to);
        }
    }

    /// @dev Currently live: Active status and not past its validTo (ignores
    ///      validFrom so future-dated exclusives still conflict).
    function _isLive(uint256 tokenId) private view returns (bool) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status != Types.GrantStatus.Active) return false;
        if (_ownerOf(tokenId) == address(0)) return false;
        if (g.validTo != 0 && Time.nowTs() >= g.validTo) return false;
        return true;
    }

    function _isActive(uint256 tokenId) private view returns (bool) {
        Types.Grant storage g = _grants[tokenId];
        if (g.status != Types.GrantStatus.Active) return false;
        if (_ownerOf(tokenId) == address(0)) return false;
        uint64 nowTs = Time.nowTs();
        if (nowTs < g.validFrom) return false;
        if (g.validTo != 0 && nowTs >= g.validTo) return false;

        // A grant is only as live as the claim it rests on.
        if (g.workId != 0) {
            if (!workRegistry.isLicensable(g.workId)) return false;
        } else {
            if (!workRegistry.isWorksRootLicensable(g.worksRoot)) return false;
        }
        return true;
    }

    function _clearExclusive(uint256 tokenId, uint256 workId) private {
        if (workId != 0 && _exclusiveGrant[workId] == tokenId) {
            delete _exclusiveGrant[workId];
        }
    }

    function _closeGrantInterval(uint256 tokenId, uint64 ts) private {
        Types.TimeInterval[] storage list = _grantIntervals[tokenId];
        uint256 len = list.length;
        if (len != 0 && list[len - 1].end == 0) {
            list[len - 1].end = ts;
        }
    }

    /// @dev Index of the last interval whose start <= ts, plus one (0 if none).
    ///      Intervals are appended in non-decreasing start order; binary search keeps
    ///      history queries O(log n) storage reads instead of scanning the whole history.
    function _startedCount(Types.TimeInterval[] storage list, uint64 ts) private view returns (uint256) {
        uint256 lo = 0;
        uint256 hi = list.length;
        while (lo < hi) {
            uint256 mid = lo + (hi - lo) / 2;
            if (list[mid].start <= ts) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        return lo;
    }

    /// @dev True if the grant was continuously active at instant `ts`.
    function _grantActiveAt(uint256 tokenId, uint64 ts) private view returns (bool) {
        Types.TimeInterval[] storage list = _grantIntervals[tokenId];
        uint256 n = _startedCount(list, ts);
        if (n == 0) return false;
        Types.TimeInterval storage iv = list[n - 1];
        return iv.end == 0 || ts < iv.end;
    }

    function _closeOwnerInterval(uint256 tokenId, address user, uint64 ts) private {
        Types.TimeInterval[] storage list = _ownerIntervals[tokenId][user];
        uint256 len = list.length;
        if (len != 0) {
            list[len - 1].end = ts;
        }
    }

    /// @dev True if one recorded interval for `who` covers the whole [start, end) range.
    function _coversHistory(Types.TimeInterval[] storage list, uint64 start, uint64 end) private view returns (bool) {
        if (end <= start) return false;
        uint256 n = _startedCount(list, start);
        if (n == 0) return false;
        Types.TimeInterval storage iv = list[n - 1];
        return iv.end == 0 || iv.end >= end;
    }

    /// @dev Closes the active rental's history interval at `ts` (never extends it past
    ///      the recorded expiry) while preserving the history for arrears settlement.
    function _closeActiveRental(uint256 tokenId, address user, uint64 ts) private {
        Types.TimeInterval[] storage list = _rentalIntervals[tokenId][user];
        uint256 len = list.length;
        if (len != 0 && list[len - 1].end > ts) {
            list[len - 1].end = ts;
        }
    }

    function _clearUser(uint256 tokenId) private {
        address user = _users[tokenId];
        if (user != address(0)) {
            _closeActiveRental(tokenId, user, Time.nowTs());
        }
        if (_users[tokenId] != address(0) || _userExpires[tokenId] != 0) {
            delete _users[tokenId];
            delete _userSince[tokenId];
            delete _userExpires[tokenId];
            emit UpdateUser(tokenId, address(0), 0);
        }
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC721, AccessControl) returns (bool) {
        return interfaceId == type(IERC4907).interfaceId || interfaceId == type(IERC5192).interfaceId
            || super.supportsInterface(interfaceId);
    }
}
