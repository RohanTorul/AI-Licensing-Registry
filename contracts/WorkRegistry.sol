// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Types} from "./Types.sol";
import {Time} from "./libraries/Time.sol";

/// @title WorkRegistry
/// @notice Permissionless claims over creative works, gated to `Verified` by an
///         off-chain verifier attestation before any license can be issued.
/// @dev    Work tokens are soulbound: a claim belongs to the claiming key.
contract WorkRegistry is ERC721, AccessControl {
    bytes32 public constant VERIFIER_ROLE = keccak256("VERIFIER_ROLE");
    bytes32 public constant ARBITER_ROLE = keccak256("ARBITER_ROLE");

    error ZeroHash();
    error ZeroAddress();
    error UnknownWork(uint256 workId);
    error UnknownWorksRoot(bytes32 root);
    error InvalidWorkStatus(uint256 workId, Types.WorkStatus status);
    error InvalidWorksRootStatus(bytes32 root, Types.WorkStatus status);
    error WorksRootAlreadyRegistered(bytes32 root);
    error CannotReinstateUnverifiedWork(uint256 workId);
    error CannotReinstateUnverifiedWorksRoot(bytes32 root);
    error WorkNotTransferable(uint256 tokenId);
    error NotClaimant(uint256 workId, address caller);

    event WorkClaimed(uint256 indexed workId, address indexed claimant, bytes32 contentHash, string metadataURI);
    event WorkMetadataUpdated(uint256 indexed workId, string metadataURI);
    event WorkVerified(uint256 indexed workId, bytes32 attestationUid);
    event WorkAttestationUpdated(uint256 indexed workId, bytes32 attestationUid);
    event WorkDisputed(uint256 indexed workId, address indexed by);
    event WorkAdjudicated(uint256 indexed workId, bool voided, address indexed arbiter);

    event WorksRootClaimed(bytes32 indexed root, address indexed owner, string metadataURI);
    event WorksRootVerified(bytes32 indexed root, bytes32 attestationUid);
    event WorksRootAttestationUpdated(bytes32 indexed root, bytes32 attestationUid);
    event WorksRootDisputed(bytes32 indexed root, address indexed by);
    event WorksRootAdjudicated(bytes32 indexed root, bool voided, address indexed arbiter);

    uint256 private _nextId;
    mapping(uint256 => Types.Work) private _works;
    mapping(bytes32 => Types.WorksRootClaim) private _worksRoots;

    constructor(address admin) ERC721("WorkClaim", "WORK") {
        if (admin == address(0)) revert ZeroAddress();
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(VERIFIER_ROLE, admin);
        _grantRole(ARBITER_ROLE, admin);
    }

    // ---------------------------------------------------------------------
    // Artist actions
    // ---------------------------------------------------------------------

    /// @notice Claim authorship of a work. Permissionless: anyone may file a claim,
    ///         but only a verifier attestation makes it licensable.
    function claimWork(bytes32 contentHash, string calldata metadataURI) external returns (uint256 workId) {
        if (contentHash == bytes32(0)) revert ZeroHash();

        workId = ++_nextId;
        _works[workId] = Types.Work({
            claimant: msg.sender,
            contentHash: contentHash,
            metadataURI: metadataURI,
            verificationUid: bytes32(0),
            status: Types.WorkStatus.Claimed,
            claimedAt: Time.nowTs(),
            verifiedAt: 0,
            terminatedAt: 0
        });

        _safeMint(msg.sender, workId);
        // Emitted after the ERC-721 Transfer log; all state is already final and a
        // receiver hook can only create further claims, not corrupt this one.
        // forge-lint: disable-next-line(reentrancy-events)
        emit WorkClaimed(workId, msg.sender, contentHash, metadataURI);
    }

    /// @notice The claimant may update the metadata pointer while the claim is live.
    function updateMetadata(uint256 workId, string calldata metadataURI) external {
        Types.Work storage w = _work(workId);
        if (msg.sender != w.claimant) revert NotClaimant(workId, msg.sender);
        // Metadata can only be edited while the claim is still unverified. Once a
        // verifier has attested it (or a dispute is open), the claim is frozen.
        if (w.status != Types.WorkStatus.Claimed) {
            revert InvalidWorkStatus(workId, w.status);
        }
        w.metadataURI = metadataURI;
        emit WorkMetadataUpdated(workId, metadataURI);
    }

    // ---------------------------------------------------------------------
    // Artist actions: collective roots
    // ---------------------------------------------------------------------

    /// @notice Register a Merkle root of works as a collective licensing source.
    ///         Caller becomes the root owner; no collective grant can be issued
    ///         over the root until a verifier attests it.
    function registerWorksRoot(bytes32 root, string calldata metadataURI) external {
        if (root == bytes32(0)) revert ZeroHash();
        if (_worksRoots[root].owner != address(0)) revert WorksRootAlreadyRegistered(root);

        _worksRoots[root] = Types.WorksRootClaim({
            owner: msg.sender,
            attestationUid: bytes32(0),
            metadataURI: metadataURI,
            status: Types.WorkStatus.Claimed,
            claimedAt: Time.nowTs(),
            verifiedAt: 0,
            terminatedAt: 0
        });
        emit WorksRootClaimed(root, msg.sender, metadataURI);
    }

    // ---------------------------------------------------------------------
    // Verifier / arbiter actions
    // ---------------------------------------------------------------------

    /// @notice Attach a verifier attestation and mark the claim licensable.
    /// @dev    Only `Claimed` claims can be verified. A verifier cannot overturn a
    ///         `Disputed` claim — only the arbiter can resolve a dispute.
    function verifyWork(uint256 workId, bytes32 attestationUid) external onlyRole(VERIFIER_ROLE) {
        Types.Work storage w = _work(workId);
        if (w.status != Types.WorkStatus.Claimed) {
            revert InvalidWorkStatus(workId, w.status);
        }

        if (attestationUid == bytes32(0)) revert ZeroHash();
        w.verificationUid = attestationUid;
        w.status = Types.WorkStatus.Verified;
        w.verifiedAt = Time.nowTs();
        w.terminatedAt = 0;
        emit WorkVerified(workId, attestationUid);
    }

    /// @notice Rotate or correct the verifier attestation UID of a `Verified` claim
    ///         without changing its status or verification timestamp.
    function updateWorkAttestation(uint256 workId, bytes32 attestationUid) external onlyRole(VERIFIER_ROLE) {
        Types.Work storage w = _work(workId);
        if (w.status != Types.WorkStatus.Verified) {
            revert InvalidWorkStatus(workId, w.status);
        }
        if (attestationUid == bytes32(0)) revert ZeroHash();

        w.verificationUid = attestationUid;
        emit WorkAttestationUpdated(workId, attestationUid);
    }

    /// @notice Flag a claim as contested (e.g. a rightsholder challenge was filed).
    function disputeWork(uint256 workId) external onlyRole(VERIFIER_ROLE) {
        Types.Work storage w = _work(workId);
        if (w.status != Types.WorkStatus.Claimed && w.status != Types.WorkStatus.Verified) {
            revert InvalidWorkStatus(workId, w.status);
        }

        if (w.status == Types.WorkStatus.Verified) {
            w.terminatedAt = Time.nowTs();
        }
        w.status = Types.WorkStatus.Disputed;
        emit WorkDisputed(workId, msg.sender);
    }

    /// @notice Resolve a dispute. Arbiter can void the claim or reinstate it.
    function adjudicate(uint256 workId, bool voidWork) external onlyRole(ARBITER_ROLE) {
        Types.Work storage w = _work(workId);
        if (w.status != Types.WorkStatus.Disputed) {
            revert InvalidWorkStatus(workId, w.status);
        }

        if (voidWork) {
            if (w.terminatedAt == 0) w.terminatedAt = Time.nowTs();
            w.status = Types.WorkStatus.Voided;
        } else {
            // An unverified claim can only be voided. Reinstating requires an existing
            // verifier attestation so an arbiter alone cannot create a licensable claim.
            if (w.verificationUid == bytes32(0)) revert CannotReinstateUnverifiedWork(workId);
            w.status = Types.WorkStatus.Verified;
            w.verifiedAt = Time.nowTs();
            w.terminatedAt = 0;
        }
        emit WorkAdjudicated(workId, voidWork, msg.sender);
    }

    // ---------------------------------------------------------------------
    // Verifier / arbiter actions: collective roots
    // ---------------------------------------------------------------------

    function verifyWorksRoot(bytes32 root, bytes32 attestationUid) external onlyRole(VERIFIER_ROLE) {
        Types.WorksRootClaim storage r = _worksRoot(root);
        if (r.status != Types.WorkStatus.Claimed) {
            revert InvalidWorksRootStatus(root, r.status);
        }
        if (attestationUid == bytes32(0)) revert ZeroHash();

        r.attestationUid = attestationUid;
        r.status = Types.WorkStatus.Verified;
        r.verifiedAt = Time.nowTs();
        r.terminatedAt = 0;
        emit WorksRootVerified(root, attestationUid);
    }

    /// @notice Rotate or correct the attestation UID of a `Verified` collective root.
    function updateWorksRootAttestation(bytes32 root, bytes32 attestationUid) external onlyRole(VERIFIER_ROLE) {
        Types.WorksRootClaim storage r = _worksRoot(root);
        if (r.status != Types.WorkStatus.Verified) {
            revert InvalidWorksRootStatus(root, r.status);
        }
        if (attestationUid == bytes32(0)) revert ZeroHash();

        r.attestationUid = attestationUid;
        emit WorksRootAttestationUpdated(root, attestationUid);
    }

    function disputeWorksRoot(bytes32 root) external onlyRole(VERIFIER_ROLE) {
        Types.WorksRootClaim storage r = _worksRoot(root);
        if (r.status != Types.WorkStatus.Claimed && r.status != Types.WorkStatus.Verified) {
            revert InvalidWorksRootStatus(root, r.status);
        }

        if (r.status == Types.WorkStatus.Verified) {
            r.terminatedAt = Time.nowTs();
        }
        r.status = Types.WorkStatus.Disputed;
        emit WorksRootDisputed(root, msg.sender);
    }

    function adjudicateWorksRoot(bytes32 root, bool voidRoot) external onlyRole(ARBITER_ROLE) {
        Types.WorksRootClaim storage r = _worksRoot(root);
        if (r.status != Types.WorkStatus.Disputed) {
            revert InvalidWorksRootStatus(root, r.status);
        }

        if (voidRoot) {
            if (r.terminatedAt == 0) r.terminatedAt = Time.nowTs();
            r.status = Types.WorkStatus.Voided;
        } else {
            if (r.attestationUid == bytes32(0)) {
                revert CannotReinstateUnverifiedWorksRoot(root);
            }
            r.status = Types.WorkStatus.Verified;
            r.verifiedAt = Time.nowTs();
            r.terminatedAt = 0;
        }
        emit WorksRootAdjudicated(root, voidRoot, msg.sender);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    function getWork(uint256 workId) external view returns (Types.Work memory) {
        return _work(workId);
    }

    /// @notice Reverts with UnknownWork for workId 0 or ids that were never claimed.
    function claimantOf(uint256 workId) external view returns (address) {
        return _work(workId).claimant;
    }

    /// @notice Only `Verified` works may be licensed. Reverts for unknown work ids.
    function isLicensable(uint256 workId) external view returns (bool) {
        return _work(workId).status == Types.WorkStatus.Verified;
    }

    function exists(uint256 workId) external view returns (bool) {
        return _nextId >= workId && workId != 0;
    }

    function totalClaims() external view returns (uint256) {
        return _nextId;
    }

    function getWorksRoot(bytes32 root) external view returns (Types.WorksRootClaim memory) {
        return _worksRoot(root);
    }

    function worksRootOwner(bytes32 root) external view returns (address) {
        return _worksRoot(root).owner;
    }

    /// @notice Only verifier-attested roots may back collective grants. Reverts for unknown roots.
    function isWorksRootLicensable(bytes32 root) external view returns (bool) {
        return _worksRoot(root).status == Types.WorkStatus.Verified;
    }

    /// @notice True if the work was `Verified` at timestamp `ts` (between its most
    ///         recent verification/reinstatement and any later dispute/void).
    function wasVerifiedAt(uint256 workId, uint64 ts) public view returns (bool) {
        Types.Work storage w = _work(workId);
        if (w.verifiedAt == 0 || ts < w.verifiedAt) return false;
        if (w.terminatedAt != 0 && ts >= w.terminatedAt) return false;
        return true;
    }

    /// @notice Root counterpart of `wasVerifiedAt`.
    function wasWorksRootVerifiedAt(bytes32 root, uint64 ts) public view returns (bool) {
        Types.WorksRootClaim storage r = _worksRoot(root);
        if (r.verifiedAt == 0 || ts < r.verifiedAt) return false;
        if (r.terminatedAt != 0 && ts >= r.terminatedAt) return false;
        return true;
    }

    // ---------------------------------------------------------------------
    // Internals
    // ---------------------------------------------------------------------

    function _work(uint256 workId) private view returns (Types.Work storage) {
        if (workId == 0 || workId > _nextId) revert UnknownWork(workId);
        return _works[workId];
    }

    function _worksRoot(bytes32 root) private view returns (Types.WorksRootClaim storage) {
        Types.WorksRootClaim storage r = _worksRoots[root];
        if (r.owner == address(0)) revert UnknownWorksRoot(root);
        return r;
    }

    /// @dev Soulbound: transfers between non-zero addresses are rejected.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = super._update(to, tokenId, auth);
        if (from != address(0) && to != address(0)) {
            revert WorkNotTransferable(tokenId);
        }
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC721, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}
