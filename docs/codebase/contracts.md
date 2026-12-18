# Contract Reference

This is the function-level reference for every Solidity source file in
`contracts/` and the deploy-related solver interfaces they rely on. It documents
intended behavior and revert conditions from the code; it is not a substitute for
the audit reports or an independent security review.

> **Explanation — Solidity custom error**
> Solidity 0.8.4+ supports `error Foo(args);` declarations. `revert Foo(...)`
> aborts the transaction and returns a 4-byte selector plus ABI-encoded arguments
> instead of a string. It is cheaper than revert strings and lets clients/tests
> match errors by exact type (`abi.encodeWithSelector(...)`). The tables below
> list each contract's errors; OpenZeppelin-inherited reverts (e.g.
> `AccessControlUnauthorizedAccount`, ERC-721 errors, `ReentrancyGuardReentrantCall`)
> may also occur and are not repeated as custom errors.

> **Explanation — checks-effects-interactions and reentrancy**
> State-changing functions update their own state first (checks and effects), then
> call external contracts (interactions), and are additionally protected by
> OpenZeppelin's `ReentrancyGuard` (`nonReentrant` modifier) where a callback could
> re-enter. External contracts here are ERC-20 tokens (during offers/vault
> transfers) and ERC-721 receiver hooks (during minting). If an external call
> fails, the whole transaction (including earlier state changes) reverts atomically.

Compiler/config: `pragma solidity ^0.8.24;` in contracts/scripts (tests import
0.8.26; `foundry.toml` pins `solc_version = "0.8.26"`, EVM `cancun`, optimizer on
with 200 runs, warnings denied in build/lint). OpenZeppelin Contracts v5 is
vendored as `lib/openzeppelin-contracts`.

---

## 1. `contracts/Types.sol`

A library (`library Types`) containing shared enums and structs. The `library`
does not deploy code; types are inlined into contract ABIs. Enum numeric values
are part of external API (`uint8` in ABI / Rust mirrors).

### `Types.WorkStatus`

| Value | Name | Notes |
|---:|---|---|
| 0 | `None` | Never claimed/default |
| 1 | `Claimed` | Permissionless claim, not licensable |
| 2 | `Verified` | Verifier-attested, licensable |
| 3 | `Disputed` | Suspended pending arbiter |
| 4 | `Voided` | Terminal, not licensable |

### `Types.GrantStatus`

| Value | Name | Notes |
|---:|---|---|
| 0 | `None` | Never minted/default |
| 1 | `Active` | Issued; liveness still checked separately (`isActive`) |
| 2 | `Revoked` | Grantor-terminated |
| 3 | `Disputed` | Suspended, arbitrable |
| 4 | `Voided` | Terminal, treated as never valid by `wasValidAt` |
| 5 | `Superseded` | Replaced by `supersededBy` |

### `Types.OfferStatus`

| Value | Name | Notes |
|---:|---|---|
| 0 | `None` | Never created/default |
| 1 | `Open` | Acceptable |
| 2 | `Accepted` | Mints grant, links `acceptedGrantTokenId` |
| 3 | `Cancelled` | Withdrawn before acceptance |

### Struct layouts

**`Types.Work`**

| Field | Type | Description |
|---|---|---|
| `claimant` | `address` | Claiming account; holder of soulbound Work NFT |
| `contentHash` | `bytes32` | Asset content hash or Merkle root for a set |
| `metadataURI` | `string` | Off-chain metadata pointer; editable only while `Claimed` |
| `verificationUid` | `bytes32` | Verifier attestation UID; 0 until verified |
| `status` | `WorkStatus` | Current status |
| `claimedAt` | `uint64` | Claim timestamp |
| `verifiedAt` | `uint64` | Latest transition into Verified; 0 = never |
| `terminatedAt` | `uint64` | Last time it left Verified; 0 = not terminated |

**`Types.TimeInterval`**: `start uint64`, `end uint64`; half-open `[start, end)`;
`end == 0` means open-ended/current.

**`Types.WorksRootClaim`**

| Field | Type | Description |
|---|---|---|
| `owner` | `address` | Registrar; only this account can use root as grantor |
| `attestationUid` | `bytes32` | Verifier UID; 0 until verified |
| `metadataURI` | `string` | Off-chain pointer; no update function exists |
| `status` | `WorkStatus` | Same lifecycle as Work |
| `claimedAt`, `verifiedAt`, `terminatedAt` | `uint64` | Same semantics as Work |

**`Types.Grant`**

| Field | Type | Description |
|---|---|---|
| `workId` | `uint256` | Single work id; 0 for collective root |
| `worksRoot` | `bytes32` | Collective Merkle root; 0 for single work |
| `grantor` | `address` | Issuer; claimant/root owner at mint |
| `beneficiary` | `address` | Royalty/upfront payee; defaults to grantor if input 0 |
| `deedHash` | `bytes32` | Non-zero commitment to legal deed |
| `scopeHash` | `bytes32` | Non-zero commitment to scope JSON |
| `validFrom` | `uint64` | License window start |
| `validTo` | `uint64` | License window end; 0 = perpetual; exclusive boundary (`validFrom <= t < validTo`) |
| `mintedAt` | `uint64` | Mint timestamp |
| `revokedAt` | `uint64` | Termination timestamp; 0 = never/cleared on reinstatement |
| `transferable` | `bool` | ERC-721 transferability; false = soulbound |
| `exclusive` | `bool` | Exclusive work license; requires !transferable and single work |
| `status` | `GrantStatus` | Current status |
| `supersededBy` | `uint256` | Successor token id when Superseded |

**`Types.Offer`**

| Field | Type | Description |
|---|---|---|
| `grantor` | `address` | Offer creator |
| `beneficiary` | `address` | Upfront price payee; defaults to grantor |
| `token` | `address` | ERC-20 address for price; 0 only if price == 0 |
| `workId` | `uint256` | Single work id; 0 for root |
| `worksRoot` | `bytes32` | Root; 0 for single work |
| `deedHash` | `bytes32` | Legal deed commitment |
| `scopeHash` | `bytes32` | Scope JSON commitment |
| `licenseValidFrom` | `uint64` | 0 = accept time |
| `licenseValidTo` | `uint64` | 0 = perpetual |
| `offerExpiresAt` | `uint64` | 0 = never; offer expired when `now >= expiry` (exclusive) |
| `price` | `uint256` | Upfront price in token base units; 0 = free |
| `transferable` | `bool` | Grant transferability |
| `exclusive` | `bool` | Exclusive grant flag |
| `status` | `OfferStatus` | Open/Accepted/Cancelled |
| `acceptedBy` | `address` | Acceptor address; 0 until accepted |
| `acceptedGrantTokenId` | `uint256` | Minted grant token id; 0 until accepted |

---

## 2. `contracts/libraries/Time.sol`

```solidity
library Time {
    function nowTs() internal view returns (uint64) {
        return uint64(block.timestamp);
    }
}
```

- `block.timestamp` is seconds since Unix epoch (uint256 in Solidity); cast to
  `uint64` is safe for any realistic chain timestamp (< 1.8e19 seconds).
- All contract timestamps use this helper; tests use `vm.warp` to advance time.
- `Time` is internal (inlined); no external calls.

> **Explanation — `block.timestamp` / Unix time**
> `block.timestamp` is the timestamp (seconds since 1970-01-01 UTC) of the block
> containing the transaction, chosen by the block producer subject to consensus
> rules (not a high-precision clock; can drift slightly). AILR uses it for license
> validity windows, offer expiry, dispute/termination records and rental periods.
> All stored times are Unix seconds in `uint64`; the TUI converts them to UTC for
> display.

---

## 3. `contracts/WorkRegistry.sol`

Inheritance: `ERC721` ("WorkClaim", symbol "WORK"), `AccessControl`,
`ReentrancyGuard`.

Purpose: permissionless, soulbound claims over creative works and collective
Merkle roots, gated by `VERIFIER_ROLE`, with dispute/adjudication and append-only
verified-period history. One ERC-721 token is minted per claim (`workId` = token
id, starting at 1).

### Constants / roles

- `VERIFIER_ROLE = keccak256("VERIFIER_ROLE")`
- `ARBITER_ROLE = keccak256("ARBITER_ROLE")`

### Constructor `constructor(address admin)`

- Reverts `ZeroAddress` if `admin == 0`.
- Mints nothing.
- Grants `DEFAULT_ADMIN_ROLE`, `VERIFIER_ROLE`, `ARBITER_ROLE` to `admin`.

### State

- `_nextId` — last assigned workId.
- `_works[workId]` — `Types.Work`.
- `_worksRoots[root]` — `Types.WorksRootClaim`.
- `_workIntervals[workId]` — append-only verified intervals.
- `_rootIntervals[root]` — append-only verified intervals.

### Errors

`ZeroHash()`, `ZeroAddress()`, `UnknownWork(uint256 workId)`,
`UnknownWorksRoot(bytes32 root)`,
`InvalidWorkStatus(uint256 workId, Types.WorkStatus status)`,
`InvalidWorksRootStatus(bytes32 root, Types.WorkStatus status)`,
`WorksRootAlreadyRegistered(bytes32 root)`,
`CannotReinstateUnverifiedWork(uint256 workId)`,
`CannotReinstateUnverifiedWorksRoot(bytes32 root)`,
`WorkNotTransferable(uint256 tokenId)`, `NotClaimant(uint256 workId, address caller)`.

### Events

- `WorkClaimed(uint256 indexed workId, address indexed claimant, bytes32 contentHash, string metadataURI)`
- `WorkMetadataUpdated(uint256 indexed workId, string metadataURI)`
- `WorkVerified(uint256 indexed workId, bytes32 attestationUid)`
- `WorkAttestationUpdated(uint256 indexed workId, bytes32 attestationUid)`
- `WorkDisputed(uint256 indexed workId, address indexed by)`
- `WorkAdjudicated(uint256 indexed workId, bool voided, address indexed arbiter)`
- `WorksRootClaimed(bytes32 indexed root, address indexed owner, string metadataURI)`
- `WorksRootVerified(bytes32 indexed root, bytes32 attestationUid)`
- `WorksRootAttestationUpdated(bytes32 indexed root, bytes32 attestationUid)`
- `WorksRootDisputed(bytes32 indexed root, address indexed by)`
- `WorksRootAdjudicated(bytes32 indexed root, bool voided, address indexed arbiter)`

Plus inherited ERC-721 `Transfer`, `Approval`, `ApprovalForAll`; `SafeMint`
emits `Transfer(0, claimant, workId)` before `WorkClaimed` (tested).

### Functions

#### `claimWork(bytes32 contentHash, string calldata metadataURI) external nonReentrant returns (uint256 workId)`

- Reverts `ZeroHash` if `contentHash == 0`.
- Increments `_nextId`; stores `Work` with `claimant = msg.sender`, `status =
  Claimed`, `claimedAt = now`, `verificationUid = 0`, `verifiedAt = 0`,
  `terminatedAt = 0`.
- `_safeMint(msg.sender, workId)` (ERC-721 receiver hook can run; state already
  final, guarded by `nonReentrant` so reentrant `claimWork`/other nonReentrant
  mutators revert).
- Emits `Transfer` (from mint), then `WorkClaimed`.
- Permissionless; duplicates by different keys are allowed (verifier gate is the
  defence).

#### `updateMetadata(uint256 workId, string calldata metadataURI) external nonReentrant`

- Reverts `UnknownWork` for id 0/> `_nextId`.
- Only `msg.sender == w.claimant` (`NotClaimant`).
- Only while `status == Claimed` (`InvalidWorkStatus` otherwise).
- Updates `metadataURI`, emits `WorkMetadataUpdated`.
- Frozen once Verified, Disputed or Voided.

#### `registerWorksRoot(bytes32 root, string calldata metadataURI) external nonReentrant`

- `root != 0` (`ZeroHash`); unregistered (`owner == 0`, else
  `WorksRootAlreadyRegistered`).
- Stores status `Claimed`, `owner = msg.sender`, `claimedAt = now`.
- Emits `WorksRootClaimed`.
- No function to update root metadata; no separate root NFT (roots are keyed by
  `bytes32 root` in a mapping).

#### `verifyWork(uint256 workId, bytes32 attestationUid) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Only `Claimed` (`InvalidWorkStatus`; cannot verify Disputed or Verified).
- Non-zero attestation (`ZeroHash`).
- Sets `verificationUid`, `status = Verified`, `verifiedAt = now`,
  `terminatedAt = 0`; appends `[now, 0)` to `_workIntervals[workId]`.
- Emits `WorkVerified`.
- Does not verify the attestation contents or uniqueness; `attestationUid` is an
  opaque commitment (e.g., EAS UID).

#### `updateWorkAttestation(uint256 workId, bytes32 attestationUid) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Only while `Verified` (`InvalidWorkStatus`).
- Non-zero UID (`ZeroHash`).
- Rotates `verificationUid`; does not change `status`, `verifiedAt`, or intervals.
- Emits `WorkAttestationUpdated`.

#### `disputeWork(uint256 workId) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Accepts `Claimed` or `Verified`; other statuses revert `InvalidWorkStatus`.
- If was `Verified`: sets `terminatedAt = now`, closes the last open verified
  interval at `now`.
- Sets `status = Disputed`; emits `WorkDisputed`.
- Can be called by verifier only (not arbitrary disputer); no reason field.

#### `adjudicate(uint256 workId, bool voidWork) external nonReentrant onlyRole(ARBITER_ROLE)`

- Requires `status == Disputed` (`InvalidWorkStatus`).
- If `voidWork`:
  - if `terminatedAt == 0`, sets it to `now`;
  - closes any open interval at `now` (no-op if none);
  - `status = Voided`; emits `WorkAdjudicated(workId, true, msg.sender)`.
- If `!voidWork` (reinstate):
  - requires non-zero `verificationUid`, else `CannotReinstateUnverifiedWork`;
  - `status = Verified`; `verifiedAt = now`; `terminatedAt = 0`; appends a new
    verified interval `[now, 0)`;
  - emits `WorkAdjudicated(workId, false, msg.sender)`.
- A claim disputed while `Claimed` has no UID and can only be voided. A fresh
  claim under a new id is the intended recovery path.

#### `verifyWorksRoot(bytes32 root, bytes32 attestationUid) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Only `Claimed` root; non-zero UID; sets Verified, verifiedAt=now,
  terminatedAt=0, appends root interval; emits `WorksRootVerified`.
- Unknown root reverts `UnknownWorksRoot` via `_worksRoot`.

#### `updateWorksRootAttestation(bytes32 root, bytes32 attestationUid) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Only Verified root; non-zero UID; rotates `attestationUid`; emits
  `WorksRootAttestationUpdated`.

#### `disputeWorksRoot(bytes32 root) external nonReentrant onlyRole(VERIFIER_ROLE)`

- Claimed or Verified; if Verified, sets terminatedAt=now and closes root
  interval; status Disputed; emits `WorksRootDisputed`.

#### `adjudicateWorksRoot(bytes32 root, bool voidRoot) external nonReentrant onlyRole(ARBITER_ROLE)`

- Requires Disputed; `true` closes interval/voids; `false` requires non-zero
  attestationUid (else `CannotReinstateUnverifiedWorksRoot`), sets Verified,
  verifiedAt=now, terminatedAt=0, appends interval; emits `WorksRootAdjudicated`.

### Views

| Function | Behavior |
|---|---|
| `getWork(uint256)` → `Types.Work` | Reverts `UnknownWork` for 0 or > `_nextId` |
| `claimantOf(uint256)` → `address` | Reverts unknown; returns claimant |
| `isLicensable(uint256)` → `bool` | Reverts unknown; `status == Verified` |
| `exists(uint256)` → `bool` | `_nextId >= workId && workId != 0` (no revert) |
| `totalClaims()` → `uint256` | `_nextId` |
| `getWorksRoot(bytes32)` → `Types.WorksRootClaim` | Reverts `UnknownWorksRoot` if owner==0 |
| `worksRootOwner(bytes32)` → `address` | Reverts unknown; returns owner |
| `isWorksRootLicensable(bytes32)` → `bool` | Reverts unknown; `status == Verified` |
| `wasVerifiedAt(uint256, uint64 ts)` → `bool` | Reverts unknown; latest interval with `start <= ts` covers instant (`end==0 || ts<end`) |
| `wasVerifiedThroughout(uint256, uint64 s, uint64 e)` → `bool` | Reverts unknown; requires `e > s` and one interval with `start <= s` and `(end==0 || end >= e)` |
| `wasWorksRootVerifiedAt(bytes32, uint64 ts)` | Root version; reverts unknown |
| `wasWorksRootVerifiedThroughout(bytes32, uint64 s, uint64 e)` | Root version; reverts unknown |

> **Explanation — `internal` helper `_worksRoot(root)`**
> It returns a storage reference or reverts `UnknownWorksRoot` if `owner == 0`.
> That means roots cannot be zero or unregistered for any function that calls it;
> unlike `_work`, which checks id range, it relies on owner being set during
> registration.

### ERC-721 / interface overrides

- `_update(address to, uint256 tokenId, address auth)`: calls `super._update`;
  if `from != 0 && to != 0` reverts `WorkNotTransferable(tokenId)`. Mint
  (`from == 0`) and burn-to-zero (not exposed) pass. `_safeMint` receiver hook is
  invoked after state is written because `claimWork` is nonReentrant and state is
  final; the receiver can still call view functions or non-guarded functions.
- `supportsInterface(bytes4)`: resolves ERC-721 + AccessControl interfaces via
  `super`.
- **Not implemented:** `tokenURI` override (ERC-721 returns empty string);
  `metadataURI` lives in `Types.Work`; no IERC5192 `locked()` function/interface
  (soulbound enforced by `_update` revert only).
- No burn function, no `approve` restrictions — transfers always revert even if
  approved, so approvals cannot move a Work token.

---

## 4. `contracts/LicenseRegistry.sol`

Inheritance: `ERC721` ("AILicense", "AIL"), `AccessControl`, `IERC4907`,
`IERC5192`, `ReentrancyGuard`.

Purpose: issues license grant ERC-721 tokens, standing offers, ERC-4907 rentals,
EIP-5192 soulbound locks, collective Merkle-root grants, lifecycle transitions,
and historical validity queries. Token IDs and offer IDs are independent counters
starting at 1.

### Constants / roles

- `DISPUTER_ROLE = keccak256("DISPUTER_ROLE")`
- `ARBITER_ROLE = keccak256("ARBITER_ROLE")`

### Constructor `constructor(address admin, WorkRegistry workRegistry_)`

- `ZeroAddress` if admin or workRegistry is zero.
- Sets immutable `workRegistry`.
- Grants `DEFAULT_ADMIN_ROLE`, `DISPUTER_ROLE`, `ARBITER_ROLE` to `admin`.

### State

| Name | Description |
|---|---|
| `workRegistry` | Immutable WorkRegistry address |
| `_nextId` | Last grant token id |
| `_grants[tokenId]` | `Types.Grant` |
| `_grantIntervals[tokenId]` | Append-only active intervals |
| `_users[tokenId]` / `_userSince` / `_userExpires` | Active ERC-4907 rental fields |
| `_rentalIntervals[tokenId][renter]` | Append-only rental intervals |
| `_ownerIntervals[tokenId][owner]` | Append-only ownership intervals |
| `_exclusiveGrant[workId]` | Marker: exclusive token id for work (0 if none) |
| `_nextOfferId` | Last offer id |
| `_offers[offerId]` | `Types.Offer` |

### Errors

`ZeroHash()`, `ZeroAddress()`, `UnknownGrant(uint256)`,
`InvalidWorkReference()`, `WorkNotLicensable(uint256)`,
`WorksRootNotLicensable(bytes32)`, `NotWorksRootOwner(bytes32,address)`,
`NotClaimant(uint256,address)`, `InvalidWindow()`,
`InvalidStatus(uint256, Types.GrantStatus)`, `NotGrantor(uint256,address)`,
`NotAuthorized(uint256,address)`, `TokenNotTransferable(uint256)`,
`ExclusiveMustBeNonTransferable()`, `ExclusiveConflict(uint256,uint256)`,
`ExclusiveRequiresWork()`, `ExclusiveNotRentable()`, `InvalidExpiry()`,
`InvalidSuccessor(uint256,uint256)`, `NotDisputed(uint256, Types.GrantStatus)`,
`UnknownOffer(uint256)`, `OfferNotOpen(uint256, Types.OfferStatus)`,
`OfferExpired(uint256)`, `NotOfferGrantor(uint256,address)`, `InvalidPrice()`,
`PriceTransferMismatch(uint256 expected, uint256 received)`.

### Events

- `GrantIssued(uint256 indexed tokenId, uint256 indexed workId, address indexed grantor, address holder, bytes32 deedHash)`
- `GrantTransferred(uint256 indexed tokenId, address indexed from, address indexed to)`
- `GrantRevoked(uint256 indexed tokenId, address indexed by)`
- `GrantSuperseded(uint256 indexed tokenId, address indexed by, uint256 indexed supersededBy)`
- `GrantDisputed(uint256 indexed tokenId, address indexed by)`
- `GrantAdjudicated(uint256 indexed tokenId, bool voided, address indexed arbiter)`
- `OfferCreated(uint256 indexed offerId, address indexed grantor, uint256 indexed workId, uint256 price)`
- `OfferCancelled(uint256 indexed offerId, address indexed by)`
- `OfferAccepted(uint256 indexed offerId, address indexed acceptedBy, uint256 indexed tokenId, uint256 price)`
- EIP-5192 `Locked(uint256 indexed tokenId)` (emitted at mint when `!transferable`); `Unlocked` declared in interface but never emitted because locks are permanent.
- ERC-4907 `UpdateUser(uint256 indexed tokenId, address indexed user, uint64 expires)`.
- Inherited ERC-721 `Transfer`, `Approval`, `ApprovalForAll`.

### Input structs

`LicenseRegistry.GrantParams` and `LicenseRegistry.OfferParams` mirror the
corresponding `Types.Grant`/`Types.Offer` fields as documented in `Types.sol`
and `architecture.md`.

### Issuance

#### `grant(GrantParams calldata p) external nonReentrant returns (uint256 tokenId)`

Issues a grant with `grantor = msg.sender` via internal `_issue`. See `_issue`
rules below. Direct grant needs no payment and no offer. Registers caller as
grantor; caller must be claimant of a Verified work or owner of a Verified root.

#### Internal `_issue(address grantor, GrantParams memory p) internal returns (uint256 tokenId)`

Shared by `grant` and `acceptOffer`; all checks and state writes happen before
`safeMint`:

1. `grantor != 0` (`ZeroAddress`).
2. Exactly one of `workId != 0` and `worksRoot != 0` (`InvalidWorkReference`).
3. `deedHash != 0`, `scopeHash != 0` (`ZeroHash`).
4. `holder != 0` (`ZeroAddress`).
5. `exclusive && transferable` reverts `ExclusiveMustBeNonTransferable`.
6. `start = p.validFrom == 0 ? now : p.validFrom`;
   `validTo != 0` requires `validTo > start` and `validTo > now` (`InvalidWindow`).
7. Single work:
   - `workRegistry.claimantOf(p.workId) == grantor` else `NotClaimant`;
   - `workRegistry.isLicensable(p.workId)` else `WorkNotLicensable`;
   - if exclusive and existing `_exclusiveGrant[workId]` is live (`Active`, owner
     exists, `now < validTo`; ignores validFrom), revert
     `ExclusiveConflict(workId, existing)`.
8. `worksRoot != 0` (collective):
   - `workRegistry.worksRootOwner(p.worksRoot) == grantor` else
     `NotWorksRootOwner`;
   - `workRegistry.isWorksRootLicensable(p.worksRoot)` else
     `WorksRootNotLicensable`;
   - exclusive forbidden (`ExclusiveRequiresWork`).
9. Increments `_nextId`; writes `Types.Grant` with `beneficiary =
   p.beneficiary == 0 ? grantor : p.beneficiary`, status `Active`, `mintedAt =
   now`, `revokedAt = 0`, `supersededBy = 0`, `validFrom = start`.
10. Appends grant active interval `[now, 0)` (start is **mint time**; not
    `validFrom`).
11. If exclusive, sets `_exclusiveGrant[p.workId] = tokenId` before mint.
12. `_safeMint(p.holder, tokenId)` — ERC-721 receiver hook may run; state is
    final, guarded by caller's `nonReentrant`.
13. If `!transferable`, emits `Locked(tokenId)`.
14. Emits `GrantIssued(tokenId, workId, grantor, holder, deedHash)`. Note
    `GrantIssued.workId` is `0` for collective grants; `worksRoot` is in the
    grant struct/events otherwise only via transaction calldata (indexers may
    need to fetch `grantOf` or inspect input). Events follow `Transfer`.

### Offers

#### `createOffer(OfferParams calldata p) external nonReentrant returns (uint256 offerId)`

- Same single/root XOR, non-zero hashes, exclusive rules, and price/token rule
  (`price != 0 && token == 0` → `InvalidPrice`).
- `start = p.licenseValidFrom == 0 ? now : p.licenseValidFrom`;
  `licenseValidTo != 0` must be `> start` and `> now` (`InvalidWindow`).
- `offerExpiresAt != 0` must be `> now` (`InvalidExpiry`); expiry is exclusive
  (`now < offerExpiresAt` remains acceptable).
- Single: msg.sender must be claimant and work `isLicensable`; root: msg.sender
  must be root owner and root `isWorksRootLicensable`. Reverts `NotClaimant`,
  `WorkNotLicensable`, `NotWorksRootOwner`, `WorksRootNotLicensable`.
- `beneficiary` default = `msg.sender` if input zero.
- Stores offer `status = Open`, emits `OfferCreated(offerId, msg.sender,
  p.workId, p.price)` (note event only has `workId`; collective root offers emit
  `workId = 0` and root is only in storage/calldata).

#### `cancelOffer(uint256 offerId) external nonReentrant`

- `_offer` reverts `UnknownOffer` for 0/> `_nextOfferId`.
- Only grantor (`NotOfferGrantor`); only Open (`OfferNotOpen`).
- Sets `Cancelled`; emits `OfferCancelled`.

#### `acceptOffer(uint256 offerId) external nonReentrant returns (uint256 tokenId)`

- Reverts `OfferNotOpen` unless Open; reverts `OfferExpired` if `offerExpiresAt
  != 0 && now >= offerExpiresAt` (expiry is exclusive on both creation and
  acceptance; at exact expiry second it is expired).
- Sets `status = Accepted`, `acceptedBy = msg.sender` (effects before
  interactions).
- If `price != 0 && msg.sender != beneficiary`:
  - `token = IERC20(o.token)`; reads beneficiary balance before;
  - `safeTransferFrom(msg.sender, beneficiary, price)`;
  - requires measured `received == price`, else `PriceTransferMismatch`.
- Calls `_issue` with `grantor = o.grantor`, copied terms, `holder = msg.sender`,
  `beneficiary = o.beneficiary`; this re-validates work/root status, windows,
  exclusivity etc. If any check fails, the offer status/payment revert
  atomically.
- Records `acceptedGrantTokenId = tokenId`; emits `OfferAccepted(offerId,
  msg.sender, tokenId, o.price)`.
- Self-acceptance by beneficiary skips token transfer entirely (`price` still
  shown in event; indexers must not treat event price as transferred amount in
  that case, per code comment).

#### `offerOf(uint256 offerId) external view returns (Types.Offer memory)`

- Reverts `UnknownOffer` for 0 or > `_nextOfferId` (`_offer`).
- Returns stored offer.

#### `totalOffers() external view returns (uint256)`

- `_nextOfferId`.

### Grant lifecycle

#### `revoke(uint256 tokenId) external nonReentrant`

- Unknown if status None (`UnknownGrant`).
- Only `msg.sender == g.grantor` (`NotGrantor`); only while status `Active`
  (`InvalidStatus`; expired Active still allowed).
- Sets status `Revoked`, `revokedAt = now`, closes grant interval at now, clears
  exclusive marker if it points to this token, clears active renter
  (`_clearUser`), emits `GrantRevoked`.
- Does not refund any upfront payment or prevent arrears settlement for valid
  pre-revocation periods.

#### `supersede(uint256 tokenId, uint256 successorTokenId) external nonReentrant`

- Caller must be grantor; source status must be `Active` (`NotGrantor`,
  `InvalidStatus`).
- `successorTokenId != 0 && != tokenId` (`InvalidSuccessor`).
- Successor must have status != None, same grantor, `_isLive(successorTokenId)`
  (Active status, owner exists, `validTo == 0 || now < validTo`; ignores
  `validFrom`), same `workId`, same `worksRoot`; otherwise `InvalidSuccessor`.
- Sets source status `Superseded`, `revokedAt = now`, `supersededBy =
  successorTokenId`, closes interval, clears exclusive marker, clears renter,
  emits `GrantSuperseded(tokenId, msg.sender, successorTokenId)`.
- The successor itself is untouched (must already exist and be live).

#### `dispute(uint256 tokenId) external nonReentrant onlyRole(DISPUTER_ROLE)`

- Unknown status None (`UnknownGrant`); must be `Active` (`InvalidStatus`).
- Sets status `Disputed`, `revokedAt = now`, closes grant interval, clears
  active renter, emits `GrantDisputed`. Does **not** clear `_exclusiveGrant`
  marker (reinstatement checks conflict).
- Expired Active grants can still be disputed.

#### `adjudicate(uint256 tokenId, bool voided) external nonReentrant onlyRole(ARBITER_ROLE)`

- Only status `Disputed` (`NotDisputed`; unknown status also `NotDisputed` after
  None check? Code checks None first → `UnknownGrant`, then if != Disputed →
  `NotDisputed`).
- If `voided`: sets status `Voided`, `revokedAt = now`, closes grant interval,
  clears exclusive marker, clears renter.
- If `!voided` (reinstate):
  - if `g.exclusive && g.workId != 0`: checks existing
    `_exclusiveGrant[g.workId]`; if existing != 0, != tokenId and `_isLive(existing)`
    → revert `ExclusiveConflict`; otherwise sets marker to tokenId;
  - status `Active`, `revokedAt = 0`, appends new active interval `[now, 0)`.
- Emits `GrantAdjudicated(tokenId, voided, msg.sender)`.

#### `voidGrant(uint256 tokenId) external nonReentrant onlyRole(ARBITER_ROLE)`

- Allows source status `Active` or `Disputed`; otherwise `InvalidStatus`.
- Sets `Voided`, `revokedAt = now`, closes interval, clears exclusive marker,
  clears renter; emits `GrantAdjudicated(tokenId, true, msg.sender)`.
- Intended for obviously fraudulent grants without prior dispute.

### ERC-4907 rentals

#### `setUser(uint256 tokenId, address user, uint64 expires) external nonReentrant`

Order of checks:

1. `_requireOwned(tokenId)` (inherited; reverts if nonexistent).
2. `msg.sender == ownerOf(tokenId)` else `NotAuthorized`.
3. `g.exclusive` → revert `ExclusiveNotRentable` (even if inactive).
4. `g.status == Active && _isActive(tokenId)` else `InvalidStatus(tokenId, status)`.
5. `user != 0 && expires <= now` → `InvalidExpiry`.
6. Replace logic as described in architecture §4.4:
   - different old active user: close old interval at now;
   - `user == 0`: delete fields and emit `UpdateUser(tokenId, 0, 0)` if any
     nonzero field existed; return;
   - same active user (`oldUser == user && _userExpires > now`) and history
     nonempty: set last interval end = expires, update expiry, emit UpdateUser,
     return (start preserved);
   - otherwise push new interval `[now, expires)`, set `_users`, `_userSince`,
     `_userExpires`, emit `UpdateUser`.
- Does not clear existing expired rental fields if setting a new user (overwrites
  active fields; old interval remains with its expiry).
- Deliberate ERC-4907 deviation: only the token owner can call `setUser`;
  ERC-721 approved operators cannot, even though the standard would allow them.

#### `userOf(uint256 tokenId) public view returns (address)`

- Returns `_users[tokenId]` if `uint256(_userExpires[tokenId]) >
  uint256(Time.nowTs())`, else `address(0)`. Does not revert for unknown token
  (returns 0 because fields default 0).

#### `userExpires(uint256 tokenId) external view returns (uint256)`

- Returns raw `_userExpires[tokenId]` (0 if none/cleared); may be a past timestamp
  if rental expired but not cleared.

#### `rentalOf(uint256 tokenId) external view returns (address user, uint64 since, uint64 expires)`

- Returns raw stored `_users`, `_userSince`, `_userExpires` even when expired or
  (for user) when cleared is zero; does not apply expiry check.

### Historical views and ERC-721

#### `wasAuthorizedUserFor(uint256 tokenId, address who, uint64 periodStart, uint64 periodEnd) public view returns (bool)`

- Returns false if `who == 0` or `end <= start`.
- True if owner history for `who` has an interval covering whole period, else
  rental history for `who` covers whole period (`_coversHistory`: scan backwards
  for latest interval with `start <= periodStart`; requires `end == 0 || end >=
  periodEnd`).
- History survives transfer, expiry, revocation, re-renting, etc.

#### `wasLicensedAt(uint256 tokenId, uint64 ts) external view returns (bool)`

- Equivalent to `wasValidAt(tokenId, ts)`: false for `None`/`Voided`; requires
  `validFrom <= ts < validTo` (or perpetual), `ts >= mintedAt`, grant-active
  interval at `ts`, and source work/root verified at `ts`.

#### `wasLicensedThroughout(uint256 tokenId, uint64 periodStart, uint64 periodEnd) external view returns (bool)`

- Full period-usability check: false for `None`/`Voided`, `periodEnd <=
  periodStart`, `periodStart < validFrom`, or `periodEnd > validTo` (when
  `validTo != 0`); requires a grant-active interval covering `[periodStart,
  periodEnd)` and continuous source work/root verification over the period.
  Uses the binary-search interval helper.

#### `locked(uint256 tokenId) external view returns (bool)` (IERC5192)

- Calls `_requireOwned(tokenId)` first (reverts for unknown/nonexistent token).
- Returns `!grant.transferable`; permanent for the lifetime of the token.

#### `grantOf(uint256 tokenId) public view returns (Types.Grant memory)`

- Reverts `UnknownGrant(tokenId)` for `tokenId == 0` or `tokenId > totalGrants()`.
- Returns the stored grant for existing ids (consistent with `offerOf` /
  `getWork` / `getManifest`).

#### `exists(uint256 tokenId) external view returns (bool)`

- `_ownerOf(tokenId) != address(0)`. No burn, so true for all minted ids.

#### `totalGrants() external view returns (uint256)`

- `_nextId`.

#### `isActive(uint256 tokenId) public view returns (bool)`

- Private `_isActive` checks: status Active; owner exists; `now >= validFrom`;
  `validTo == 0 || now < validTo` (exclusive); source work `isLicensable` or root
  `isWorksRootLicensable`. Returns false for unknown.

#### `isAuthorizedUser(uint256 tokenId, address who) external view returns (bool)`

- Returns false if `who == address(0)` (zero-address guard), not `_isActive`, or
  neither owner nor active renter. True if `_isActive` and `ownerOf(tokenId) ==
  who` or `userOf(tokenId) == who`. Current-only, not historical.

#### `wasActiveThroughout(uint256 tokenId, uint64 s, uint64 e) external view returns (bool)`

- Returns false if `e <= s`, status `None`/`Voided`, `s < validFrom`, or (`validTo
  != 0 && e > validTo`); otherwise returns grant-active interval coverage via
  `_coversHistory` (binary-search latest interval with start <= s; coverage
  requires `end == 0 || end >= e`).
- Enforces status and window; source verification is checked separately by
  `wasLicensedThroughout` / `wasValidAt`.

#### `wasValidAt(uint256 tokenId, uint64 ts) public view returns (bool)`

- False for None or Voided.
- Requires `ts >= validFrom` and `ts >= mintedAt`; if `validTo != 0`, requires
  `ts < validTo` (exclusive; `ts == validTo` is false).
- Requires grant-active interval at `ts` (latest interval with start <= ts
  covers `ts < end` or open; binary search).
- Requires source work/root verified at `ts` (`wasVerifiedAt` /
  `wasWorksRootVerifiedAt`).
- This is the combined lightweight point-in-time validity check; does not check
  who held it or payer authorization. `wasLicensedAt` returns the same result.

### Merkle coverage

#### `leafFor(uint256 workId) public pure returns (bytes32)`

- `keccak256(bytes.concat(keccak256(abi.encode(workId))))`.

#### `isWorkCovered(uint256 tokenId, uint256 workId, bytes32[] calldata proof) external view returns (bool)`

- Returns false unless `_isActive(tokenId)` (current liveness incl. source
  verification and window).
- If single-work grant: returns `g.workId == workId`.
- If root grant: `MerkleProof.verifyCalldata(proof, g.worksRoot, leafFor(workId))`
  using OpenZeppelin commutative sorted-pair hashing.
- Does not verify the leaf work itself exists or is verified in WorkRegistry; it
  only proves membership under the root.

### ERC-721 plumbing / interface support

- `_update(to, tokenId, auth)`:
  - calls `super._update`;
  - if `from == 0 && to != 0` (mint): pushes owner interval `[now, 0)` for `to`;
  - if `from != 0 && to != 0` (transfer):
    - requires `g.transferable` else `TokenNotTransferable`;
    - requires `g.status == Active && _isActive(tokenId)` else `InvalidStatus
      (tokenId, g.status)` (note: error carries `g.status`, not the liveness
      reason);
    - closes old owner's interval at now, pushes new owner interval for `to`,
      clears active renter (`_clearUser`), emits `GrantTransferred`.
  - `from == 0` mint is handled by `_safeMint`; no public burn exists.
  - If `from != 0 && from == to` (ERC-721 self-transfer), `_update` returns after
    `super._update` without touching owner/rental history or emitting
    `GrantTransferred`; only the standard `Transfer(owner, owner, id)` log is
    emitted. Internal `_startedCount` binary search backs the history helpers.
- `supportsInterface`: returns true for IERC4907 interface id (0xad092b5c),
  IERC5192 interface id (0xb45a3c0e), ERC721 and AccessControl via `super`.
- `tokenURI` is not overridden (returns empty string).
- `transferFrom`/`safeTransferFrom`/`approve`/`setApprovalForAll` come from
  OpenZeppelin ERC-721. `_update` enforces transferability and liveness; the
  inherited functions are not wrapped in `ReentrancyGuard` (no external calls
  happen inside `_update`; `safeTransferFrom` receiver callback happens after
  state updates).

### Duplicate NatSpec notices (doc nit)

`supersede` has two consecutive `@notice` lines ("Grantor marks a grant as
replaced by a new agreement." and "...replaced by a specific successor grant."),
and `isWorkCovered` has two `@notice` lines (old and new wording). No runtime
effect; noted in `CONCERNS.md`.

---

## 5. `contracts/ModelRegistry.sol`

Inheritance: `AccessControl` only (no ERC-721, no ReentrancyGuard; no external
state-mutating calls). Immutable `licenseRegistry` reference.

Purpose: model manifests, declarations of held/rented license tokens, and
auditor-anchored coverage attestation UIDs.

### Constants / role

- `AUDITOR_ROLE = keccak256("AUDITOR_ROLE")`
- `MAX_DECLARED_LICENSES = 64` (public constant; bounds declaration arrays and
  coverage loops).

### Constructor `constructor(address admin, LicenseRegistry licenseRegistry_)`

- Reverts `ZeroAddress` if admin or licenseRegistry zero.
- Sets immutable `licenseRegistry`.
- Grants `DEFAULT_ADMIN_ROLE` and `AUDITOR_ROLE` to admin.

### `struct Manifest`

`operator address`, `manifestHash bytes32`, `manifestURI string`,
`coverageUid bytes32`, `publishedAt uint64`, `active bool`. See
`architecture.md` §3.4.

### State

- `_nextId` — last manifest id.
- `_manifests[manifestId]` — Manifest.
- `_linkedLicenses[manifestId]` — uint256[] of declared token ids.
- `_isLinked[manifestId][licenseTokenId]` — bool dedupe flag.

### Errors

`ZeroHash()`, `ZeroAddress()`, `UnknownManifest(uint256)`,
`NotOperator(uint256,address)`, `LicenseNotHeld(uint256,address)`,
`AlreadyDeclared(uint256,uint256)`, `LicenseNotDeclared(uint256,uint256)`,
`DeclarationNotLive(uint256,uint256)`, `ManifestInactive(uint256)`,
`NoLicensesDeclared(uint256)`,
`TooManyDeclaredLicenses(uint256 requested, uint256 maximum)`.

### Events

- `ManifestPublished(uint256 indexed manifestId, address indexed operator, bytes32 manifestHash, string manifestURI)`
- `ManifestUpdated(uint256 indexed manifestId, bytes32 manifestHash, string manifestURI)`
- `ManifestDeactivated(uint256 indexed manifestId)`
- `LicenseDeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId)`
- `LicensesCleared(uint256 indexed manifestId)`
- `LicenseUndeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId)`
- `CoverageAttested(uint256 indexed manifestId, bytes32 attestationUid)`
- `CoverageCleared(uint256 indexed manifestId)`

### Functions

#### `publish(bytes32 manifestHash, string calldata manifestURI) external returns (uint256 manifestId)`

- Reverts `ZeroHash` if hash == 0.
- Increments `_nextId`, stores Manifest with `operator = msg.sender`, hash, URI,
  `coverageUid = 0`, `publishedAt = now`, `active = true`.
- Emits `ManifestPublished`. Anyone can publish; no role required.

#### `update(uint256 manifestId, bytes32 manifestHash, string calldata manifestURI) external`

- `_manifest` reverts `UnknownManifest` for 0/> total.
- Only operator (`NotOperator`); only active (`ManifestInactive`); non-zero hash
  (`ZeroHash`).
- Overwrites hash/URI.
- If coverageUid != 0: sets zero and emits `CoverageCleared`.
- Calls `_clearLicenses`: clears all `_isLinked` flags; if array non-empty,
  deletes array and emits `LicensesCleared`.
- Emits `ManifestUpdated`. Declarations must be re-declared after any update.

#### `deactivate(uint256 manifestId) external`

- Only operator; only active (`ManifestInactive` on repeat).
- Sets `active = false`; clears `coverageUid` if non-zero (emits
  `CoverageCleared`); clears declarations via `_clearLicenses` (emits
  `LicensesCleared` if non-empty); emits `ManifestDeactivated`.
- Terminal: no reactivation function. Raw getters show `active=false`,
  `coverageUid=0`, empty `linkedLicenses`.
- Inactive manifest rejects `update`, `declareLicenses`, `unlinkLicense`,
  `attestCoverage`; `isDeclarationLive`/`isCoverageValid` return false.

#### `declareLicenses(uint256 manifestId, uint256[] calldata licenseTokenIds) external`

- Only operator; only active. An empty array is a no-op (after those checks) and
  does not clear existing coverage.
- Loops over input in order:
  - if already linked → `AlreadyDeclared` (this check precedes cap check);
  - if `!licenseRegistry.isAuthorizedUser(tokenId, msg.sender)` → `LicenseNotHeld`;
    this requires currently active grant + owner or active renter;
  - if current linked count >= 64 → `TooManyDeclaredLicenses(len+1, 64)`;
  - marks linked, pushes token id, emits `LicenseDeclared`.
- After at least one new declaration, if `m.coverageUid != 0`, clears it and
  emits `CoverageCleared` (changing the declared set invalidates coverage).
- Duplicate ids within the same call: first insert succeeds, second reverts
  `AlreadyDeclared` (whole tx reverts atomically).
- Cap check is per accepted new declaration; exact 64 allowed.

#### `unlinkLicense(uint256 manifestId, uint256 licenseTokenId) external`

- Only operator; only active; must be currently linked (`LicenseNotDeclared`).
- Linear search finds token; moves last element into its slot, pops last;
  clears dedupe flag. Array order changes (swap-remove).
- If coverageUid != 0, clears and emits `CoverageCleared`.
- Emits `LicenseUndeclared(manifestId, licenseTokenId)`.

#### `attestCoverage(uint256 manifestId, bytes32 attestationUid) external onlyRole(AUDITOR_ROLE)`

- Requires active (`ManifestInactive`); non-zero UID (`ZeroHash`).
- Requires linked array length > 0 (`NoLicensesDeclared`).
- For every linked token, requires
  `licenseRegistry.isAuthorizedUser(tokenId, m.operator)` else
  `DeclarationNotLive(manifestId, tokenId)`.
- Sets `coverageUid = attestationUid`; emits `CoverageAttested`.
- Does not verify attestation contents, expiry, or that `manifestHash` matches
  declared tokens; auditor is trusted for that.
- Can overwrite an existing non-zero coverageUid with a new one (no requirement
  to clear first).

#### `clearCoverage(uint256 manifestId) external onlyRole(AUDITOR_ROLE)`

- `_manifest` reverts unknown.
- If `coverageUid` is already zero: no-op (no event).
- Otherwise sets `coverageUid = 0`; emits `CoverageCleared`. Allowed on inactive
  manifests (normally already zero after `deactivate`).

### Views

| Function | Behavior |
|---|---|
| `getManifest(uint256)` → `Manifest` | Reverts `UnknownManifest` if 0 or > `_nextId` |
| `linkedLicenses(uint256)` → `uint256[]` | Reverts unknown; returns stored array (current order after swap-removes) |
| `isDeclarationLive(uint256 manifestId, uint256 licenseTokenId)` → `bool` | False if inactive, not linked, or operator not currently authorized via `licenseRegistry.isAuthorizedUser` |
| `isCoverageValid(uint256 manifestId)` → `bool` | False if inactive, coverageUid 0, empty linked array, or any linked token not currently authorized for operator |
| `totalManifests()` → `uint256` | `_nextId` |

Internal `_clearLicenses` clears flags for all linked tokens, deletes array only
if non-empty, emits `LicensesCleared`; internal `_manifest` reverts
`UnknownManifest` for invalid id.

---

## 6. `contracts/RoyaltyVault.sol`

Inheritance: `ReentrancyGuard` only. No AccessControl, no admin, no upgrade,
no rescue/sweep, no payable functions.

Purpose: settle metered usage payments against a license token and track
withdrawable balances per beneficiary in one immutable ERC-20.

### State / immutables

- `IERC20 public immutable paymentToken`
- `LicenseRegistry public immutable licenseRegistry`
- `mapping(address => uint256) public accrued` — withdrawable balance per
  beneficiary
- `mapping(uint256 => uint256) public totalPaid` — per grant, net received
- `mapping(uint256 => uint256) public totalUnits` — per grant, declared units
- `mapping(uint256 => uint256) public reportCount` — per grant, number of
  accepted reports
- Inherited `ReentrancyGuard` `_status`.

### Constructor `constructor(IERC20 paymentToken_, LicenseRegistry licenseRegistry_)`

- Reverts `ZeroAddress` if either address is zero.
- Sets immutables. Does not check token code/interface; deploy script checks
  `PAYMENT_TOKEN.code.length`.

### Errors

`ZeroAmount()`, `ZeroAddress()`, `InvalidPeriod()`, `UnknownLicense(uint256)`,
`LicenseNotActive(uint256)`, `NotAuthorizedPayer(uint256,address)`,
`PeriodOutsideGrant(uint256)`, `SourceNotVerifiedAtPeriod(uint256)`,
`ZeroUnits()`, `ZeroReportHash()`, `FuturePeriod()`, `NothingToWithdraw()`.

### Events

- `UsagePaid(uint256 indexed licenseTokenId, address indexed payer, address indexed beneficiary, uint256 amount, uint64 periodStart, uint64 periodEnd, uint256 units, bytes32 reportHash)`
  — `amount` is the actual net received (after any token transfer fee).
- `Withdrawn(address indexed account, uint256 amount)`
- `WithdrawnTo(address indexed account, address indexed to, uint256 amount)`

### `payLicense(uint256 licenseTokenId, uint256 amount, uint64 periodStart, uint64 periodEnd, uint256 units, bytes32 reportHash) external nonReentrant`

Validation order (exact as in code; transaction reverts on first failure):

1. `amount != 0` (`ZeroAmount`).
2. `units != 0` (`ZeroUnits`).
3. `reportHash != 0` (`ZeroReportHash`).
4. `periodEnd > periodStart` (`InvalidPeriod`).
5. `Time.nowTs() >= periodEnd` — future end reverts `FuturePeriod`; period ending
   exactly at current timestamp is accepted.
6. Checks `licenseRegistry.exists(licenseTokenId)`; if false → `UnknownLicense`.
   Reads `Types.Grant g = licenseRegistry.grantOf(licenseTokenId)` (now reverts
   `UnknownGrant` for unknown ids; the `exists` precheck preserves the vault's
   stable `UnknownLicense` error). If `g.status == None` → `UnknownLicense`.
7. If `g.status == Voided` → `LicenseNotActive` (voided grants never settle,
   even for pre-void periods). Other terminated/expired grants may settle
   arrears for valid periods.
8. If `periodStart < g.validFrom` or (`g.validTo != 0 && periodEnd > g.validTo`)
   → `PeriodOutsideGrant`. Grant windows are half-open `[validFrom, validTo)`, so
   `periodEnd == validTo` is accepted and `validTo` itself is not an active
   instant.
9. If `!licenseRegistry.wasActiveThroughout(tokenId, periodStart, periodEnd)` →
   `LicenseNotActive` (covers revoke/supersede/dispute gaps, even if later
   reinstated).
10. If `!licenseRegistry.wasAuthorizedUserFor(tokenId, msg.sender,
    periodStart, periodEnd)` → `NotAuthorizedPayer` (current/former owner or
    renter whose interval covered whole period; unrelated addresses rejected).
11. If `!licenseRegistry.wasLicensedThroughout(tokenId, periodStart, periodEnd)`
    → `SourceNotVerifiedAtPeriod` (work/root must have been Verified throughout).
12. Balance-delta transfer:
    - `balanceBefore = paymentToken.balanceOf(address(this))`
    - `paymentToken.safeTransferFrom(msg.sender, address(this), amount)`
    - `received = balanceOf(this) - balanceBefore`
    - if `received == 0` → `ZeroAmount`
13. Accounting:
    - `accrued[g.beneficiary] += received`
    - `totalPaid[licenseTokenId] += received`
    - `totalUnits[licenseTokenId] += units`
    - `reportCount[licenseTokenId] += 1`
14. Emits `UsagePaid(licenseTokenId, msg.sender, g.beneficiary, received,
    periodStart, periodEnd, units, reportHash)`.

Notes:

- No check that `amount`/`units` match `scopeHash` rate or report content; no
  minimum amount per unit.
- A fee-on-transfer payment token will credit only net received (does not
  revert, unlike `acceptOffer`).
- Multiple payments for the same period are allowed; each is additive and emits
  its own receipt.
- Payments by a contract must approve the vault first; token transfer callback
  reentrancy is blocked by `nonReentrant`.
- `g.beneficiary` could be a contract that cannot call withdraw; funds remain
  accrued for it (no rescue).

### `withdraw() external nonReentrant`

- Reads `amount = accrued[msg.sender]`; 0 → `NothingToWithdraw`.
- Sets `accrued[msg.sender] = 0` before transfer; `paymentToken.safeTransfer
  (msg.sender, amount)`; emits `Withdrawn(msg.sender, amount)`.
- If the transfer itself reverts, state zeroing reverts atomically.

### `withdrawTo(address to) external nonReentrant`

- Zero `to` → `ZeroAddress`; 0 accrued → `NothingToWithdraw`.
- Zeroes `accrued[msg.sender]`; transfers to `to`; emits
  `WithdrawnTo(msg.sender, to, amount)`.
- Any beneficiary can direct their own balance to any non-zero address (e.g.,
  multisig/treasury). No access control needed because only caller's own accrued
  balance is movable.

---

## 7. Interfaces

### `contracts/interfaces/IERC4907.sol`

ERC-4907 rentable NFT interface:

- Event `UpdateUser(uint256 indexed tokenId, address indexed user, uint64 expires)`
- `setUser(uint256 tokenId, address user, uint64 expires)`
- `userOf(uint256 tokenId) → address`
- `userExpires(uint256 tokenId) → uint256`
- `LicenseRegistry.supportsInterface` returns `type(IERC4907).interfaceId`
  (the interface comment lists it as `0xad092b5c`), alongside ERC-721 and
  AccessControl interfaces.

Note: `LicenseRegistry.userExpires` returns `uint256` per interface while the
stored field is `uint64`; `setUser` implementation also adds AILR-specific
restrictions (`exclusive` cannot be rented, only owner can call, liveness
required).

### `contracts/interfaces/IERC5192.sol`

EIP-5192 soulbound NFT minimal interface:

- Event `Locked(uint256 tokenId)`
- Event `Unlocked(uint256 tokenId)`
- `locked(uint256 tokenId) → bool`

`LicenseRegistry` implements the interface; `Unlocked` is never emitted because
`soulbound` is permanent for a grant (`transferable` is immutable after mint).
`WorkRegistry` does **not** implement IERC5192 despite its tokens being
non-transferable.

### `contracts/mocks/MockUSDC.sol`

Test-only ERC-20 (`ERC20("Mock USD Coin", "mUSDC")`) with an unrestricted
`mint(address to, uint256 amount)` callable by any account. It overrides
`decimals()` to return **6**, matching real USDC, so tests/demo `1e6` units are
consistent. Used in tests and local Anvil deployments when `ALLOW_MOCK_USDC=true`
on chain 31337. **Not for production:** anyone can mint infinite supply. The
deploy script deploys it only when no payment token is configured on chain 31337
and the explicit opt-in flag is set.

---

## 8. Cross-contract integration notes and gotchas

1. **Unknown-id behavior is consistent across registries:** `grantOf` reverts
   `UnknownGrant` (0 or > total), `offerOf` reverts `UnknownOffer`,
   `getWork`/`getManifest` revert unknown ids, `getWorksRoot`/`worksRootOwner`
   revert unknown roots. `RoyaltyVault.payLicense` prechecks `exists()` to retain
   its `UnknownLicense` error; CLI/TUI check `exists` before `grantOf`.
2. **Historical helpers are hardened:** `wasActiveThroughout` enforces status +
   window + active intervals; `wasLicensedAt` equals `wasValidAt`;
   `wasLicensedThroughout` enforces status + window + active intervals + source
   verification; `wasValidAt` uses exclusive `validTo`. `validTo` is exclusive
   everywhere (`[validFrom, validTo)`); offer expiry is exclusive
   (`now < offerExpiresAt`).
3. **Status vs expiry/liveness:** Expired grants keep `Active` status; UI should
   display `isActive`, not just `status`. `deactivate` clears coverage and
   declarations, but `isCoverageValid` can still become false dynamically for
   active manifests when a license is revoked/expired/disputed or a rental
   lapses; tools should display/check `isCoverageValid`.
4. **Event fields for collective grants:** `GrantIssued.workId` and
   `OfferCreated.workId` are 0 for works-root grants/offers; the root is in
   storage (`grantOf`/`offerOf`), not in those indexed event fields. Indexers
   should also listen to `GrantIssued` calldata or fetch the grant struct.
5. **Offer token vs vault token:** an offer can be denominated in any ERC-20
   (`OfferParams.token`), while usage royalties always use `RoyaltyVault
   .paymentToken` (fixed at deploy). Check both for a given deployment, and treat
   offer tokens with caution: a malicious token can spoof `balanceOf` deltas, so
   the `PriceTransferMismatch` check only works for honest/trusted tokens.
6. **No fee-on-transfer upfront offers:** they revert atomically with
   `PriceTransferMismatch`; fee-on-transfer usage tokens are accepted but credit
   net received.
7. **No ERC-721 `tokenURI`:** Work metadata is `Types.Work.metadataURI` and
   Grant terms are hashes only; do not expect marketplace metadata resolution.
8. **No burn / no deletion:** all "removals" are status changes/events; token
   ids and manifest ids never get reused; arrays of linked licenses can change
   order on unlink (swap-remove).
9. **Same-block multiple actions:** time checks use `block.timestamp`; many
   operations at the same timestamp are allowed unless a status transition
   prevents them. Boundary semantics are explicit: offer expiry is exclusive
   (`now >= offerExpiresAt` rejected); license `validTo` is exclusive (`now <
   validTo` active; settlement `periodEnd <= validTo`); `userOf` uses `expires >
   now`; `FuturePeriod` requires `now >= periodEnd`; ERC-721 self-transfers are
   no-ops for AILR history/renter state.
10. **No admin rescue / no pause:** funds sent directly to the vault outside
    `payLicense`, or tokens with non-standard behavior, are not recoverable. A
    bad `beneficiary` address (e.g., a contract that cannot withdraw) locks its
    accrued funds by design.
