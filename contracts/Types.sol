// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title Types
/// @notice Shared enums and structs for the Work / License / Model / Royalty registries.
library Types {
    /// @dev A claim can exist unverified, but only `Verified` claims can be licensed.
    enum WorkStatus {
        None,
        Claimed,
        Verified,
        Disputed,
        Voided
    }

    /// @dev `None` means the token id was never minted.
    enum GrantStatus {
        None,
        Active,
        Revoked,
        Disputed,
        Voided,
        Superseded
    }

    struct Work {
        address claimant; // artist signing key that filed the claim
        bytes32 contentHash; // keccak256 of the asset, or a Merkle root for a set
        string metadataURI; // IPFS / Arweave pointer
        bytes32 verificationUid; // verifier attestation UID (EAS)
        WorkStatus status;
        uint64 claimedAt;
        uint64 verifiedAt; // when the claim last became Verified (0 = never)
        uint64 terminatedAt; // when it last left Verified via dispute/void (0 = not terminated)
    }

    /// @notice Half-open time interval `[start, end)`; `end == 0` means open-ended.
    ///         Used for append-only verification, ownership and rental histories.
    struct TimeInterval {
        uint64 start;
        uint64 end;
    }

    /// @notice A collective (Merkle-root) grant source. Roots must be registered by their
    ///         owner and verifier-attested before any collective grant/offer can reference them.
    struct WorksRootClaim {
        address owner;
        bytes32 attestationUid;
        string metadataURI;
        WorkStatus status;
        uint64 claimedAt;
        uint64 verifiedAt; // when the root last became Verified (0 = never)
        uint64 terminatedAt; // when it last left Verified via dispute/void (0 = not terminated)
    }

    struct Grant {
        uint256 workId; // single-work grant (0 when worksRoot is used)
        bytes32 worksRoot; // collective / Merkle-root grant (0 when workId is used)
        address grantor; // artist that signed the grant
        address beneficiary; // receives royalties (defaults to grantor)
        bytes32 deedHash; // keccak256(legal license text)
        bytes32 scopeHash; // keccak256(canonical ODRL-style scope JSON)
        uint64 validFrom;
        uint64 validTo; // 0 = perpetual
        uint64 mintedAt;
        uint64 revokedAt; // 0 = never revoked
        bool transferable;
        bool exclusive;
        GrantStatus status;
        uint256 supersededBy; // successor token id when status == Superseded
    }

    /// @dev A standing offer to license a work on fixed terms. Anyone can accept
    ///      it by paying `price` in `token`, which issues a Grant to the acceptor.
    enum OfferStatus {
        None,
        Open,
        Accepted,
        Cancelled
    }

    struct Offer {
        address grantor; // artist that published the offer
        address beneficiary; // receives the upfront price (defaults to grantor)
        address token; // ERC-20 used for the upfront price (0 when price == 0)
        uint256 workId; // single-work offer (0 when worksRoot is used)
        bytes32 worksRoot; // collective / Merkle-root offer
        bytes32 deedHash;
        bytes32 scopeHash;
        uint64 licenseValidFrom; // 0 => accept time
        uint64 licenseValidTo; // 0 => perpetual
        uint64 offerExpiresAt; // 0 => never expires
        uint256 price; // upfront price in `token` base units (0 => free)
        bool transferable;
        bool exclusive;
        OfferStatus status;
        address acceptedBy;
        uint256 acceptedGrantTokenId;
    }
}
