# Architecture & Protocol Design

This document explains the AILR architecture as it exists in the code, including
the state machines, data flows, trust model, commitments and the subtle rules
around historical validity and money movement.

> **Explanation — smart contract / EVM**
> A smart contract is code deployed at a blockchain address. The Ethereum Virtual
> Machine (EVM) executes it deterministically; any state change must be triggered
> by a transaction, and every full node can verify the result. "EVM-compatible"
> chains (Base, Optimism/OP Mainnet, Arbitrum, local Anvil, etc.) run the same
> bytecode and expose the same JSON-RPC calls. AILR's four contracts are deployed
> once per chain; the chain is the shared source of truth.

> **Explanation — immutability / no proxy**
> The contracts are not upgradeable: there is no proxy, `delegatecall`, admin
> upgrade function, or pause function. Constructor-injected addresses are
> `immutable`, so the same address always points to the same code and the same
> linked registry addresses. Fixing a deployed contract requires deploying a new
> contract and migrating clients to the new deployment descriptor.

---

## 1. System purpose and boundaries

AILR is a public, append-only **evidence and settlement layer** for licensing
creative works and voices to AI models. It records:

- **who claimed** a work (a soulbound claim token),
- **who verified** the claim/collective root (verifier attestation UID),
- **what terms** attach to a license (hashes of legal deed and machine-readable scope),
- **who holds / rents / may exercise** a license (ERC-721 owner, ERC-4907 renter,
  EIP-5192 lock, append-only histories),
- **who gets paid** (`beneficiary`) and what usage payments were actually received
  (`RoyaltyVault`),
- **what a model operator declares** (manifest hash + declared license token IDs),
- **whether an auditor attested coverage** (coverage attestation UID).

It deliberately does **not** do:

- verify the truth of off-chain attesters beyond the trusted role keys,
- store legal text, personal data, model weights, or rate cards on-chain,
- detect duplicate work claims on-chain (the verifier is the defence),
- prove what a model was trained on or enforce scope terms (use, territory,
  sublicensing, rate) on-chain,
- run a company, take a protocol fee, issue a token, or hold user funds for
  rescue/refund,
- provide fiat payment rails, invoicing, tax, KYC, or off-chain indexers.

---

## 2. Actors and trust model

| Actor | Typical identity | On-chain abilities | Trust assumption |
|---|---|---|---|
| **Artist / rightsholder** | `msg.sender` claiming work or publishing offers/grants | `claimWork`, `updateMetadata` (while Claimed), `registerWorksRoot`, `createOffer`, `cancelOffer`, `grant`, `revoke`, `supersede`, `setUser` on tokens they hold, accept offers, pay vault if authorized | Identity and authorship are established off-chain via the verifier role; claimant controls their own keys |
| **Verifier** (`VERIFIER_ROLE` in `WorkRegistry`) | Independent attester, guild, or multisig | `verifyWork`, `verifyWorksRoot`, `updateWorkAttestation`, `updateWorksRootAttestation`, `disputeWork`, `disputeWorksRoot` | Trusted key; can verify claims and suspend them by dispute, but cannot issue grants, void claims, alter terms, or move funds |
| **Disputer** (`DISPUTER_ROLE` in `LicenseRegistry`) | Independent reviewer / compliance guard | `dispute(tokenId)` on an Active grant | Trusted key; can suspend any Active grant; cannot void (only arbiter can) or move funds |
| **Arbiter** (`ARBITER_ROLE` in `WorkRegistry` and `LicenseRegistry`) | Multisig / independent arbiter | Work: `adjudicate`, root `adjudicateWorksRoot`; License: `adjudicate`, `voidGrant` | Trusted key; can void or reinstate; cannot delete events, change hashes, or move funds |
| **Auditor** (`AUDITOR_ROLE` in `ModelRegistry`) | Independent assessor / guild | `attestCoverage`, `clearCoverage` | Trusted key; anchors or clears coverage UIDs; cannot declare licenses for an operator or move funds |
| **Admin** (`DEFAULT_ADMIN_ROLE` in all three AccessControl contracts) | Deploy-time admin / multisig | Grants/revokes roles (inherited from OpenZeppelin `AccessControl`) | Can reassign all roles, therefore should be a multisig or renounced after handover; cannot directly move vault funds or edit records |
| **License holder / operator / lab** | Owner of a license token | `acceptOffer`, accept direct `grant`, `setUser`, transfer if transferable, `declareLicenses`, `publish`/`update`/`deactivate` manifests, `payLicense` if authorized | Controls its keys; responsible for reporting and payments |
| **Renter / sub-user** | ERC-4907 `user` | May pay `RoyaltyVault.payLicense` for periods fully covered by an active or historical rental; otherwise no ownership powers | Must have been granted rental by the holder; cannot rent an exclusive grant |
| **Auditor of off-chain reports** | Off-chain | None directly on-chain | Reports are committed as `reportHash` but not verified by the contract |

> **Explanation — role / RBAC**
> OpenZeppelin `AccessControl` associates each role (a `bytes32` value, here
> `keccak256("ROLE_NAME")`) with a set of accounts. `DEFAULT_ADMIN_ROLE` is the
> special role that can grant and revoke other roles. `onlyRole(X)` modifiers
> revert with `AccessControlUnauthorizedAccount(account, role)` when the caller
> does not hold `X`. A role holder cannot do anything outside functions guarded by
> that role; there is no "superuser can move funds" role.

### Role wiring at deployment

`script/Deploy.s.sol` deploys in this order:

1. optional `MockUSDC` (only on chain 31337 with `ALLOW_MOCK_USDC=true`) or uses
   `PAYMENT_TOKEN` / built-in USDC address,
2. `WorkRegistry(admin)`,
3. `LicenseRegistry(admin, workRegistry)`,
4. `ModelRegistry(admin, licenseRegistry)`,
5. `RoyaltyVault(paymentToken, licenseRegistry)`.

Constructor grants:

- `WorkRegistry`: `DEFAULT_ADMIN_ROLE`, `VERIFIER_ROLE`, `ARBITER_ROLE` to `admin`.
- `LicenseRegistry`: `DEFAULT_ADMIN_ROLE`, `DISPUTER_ROLE`, `ARBITER_ROLE` to `admin`.
- `ModelRegistry`: `DEFAULT_ADMIN_ROLE`, `AUDITOR_ROLE` to `admin`.
- `RoyaltyVault`: **no AccessControl at all**; no roles, no admin, no upgrade.

Optional handover environment variables (only when `ADMIN_ADDRESS == deployer`):
`VERIFIER_ADDRESS` (Work verifier), `ARBITER_ADDRESS` (both arbiters),
`DISPUTER_ADDRESS` (License disputer), `AUDITOR_ADDRESS` (Model auditor).
`RENOUNCE_ADMIN=true` additionally requires all four addresses and makes the
deployer renounce its own bootstrap roles on all three registries.

---

## 3. Core data model

All shared enums and structs live in `contracts/Types.sol` (plus contract-local
structs in `LicenseRegistry` and `ModelRegistry`).

### 3.1 Work status (`Types.WorkStatus`)

| Value | Name | Meaning |
|---:|---|---|
| 0 | `None` | Never claimed (or default zero value); functions on unknown ids revert where noted |
| 1 | `Claimed` | Permissionless claim exists; not licensable yet |
| 2 | `Verified` | Verifier attested; licensable |
| 3 | `Disputed` | Suspended pending arbiter resolution; not licensable |
| 4 | `Voided` | Terminal; not licensable, never revivable |

### 3.2 Grant status (`Types.GrantStatus`)

| Value | Name | Meaning |
|---:|---|---|
| 0 | `None` | Never minted; default zero struct |
| 1 | `Active` | Issued and not revoked/disputed/voided/superseded; still subject to time window and source liveness in `isActive` |
| 2 | `Revoked` | Terminated by grantor; terminal |
| 3 | `Disputed` | Suspended by disputer; can be reinstated or voided by arbiter |
| 4 | `Voided` | Terminal; treated as never valid by `wasValidAt` and rejected by `RoyaltyVault.payLicense` |
| 5 | `Superseded` | Replaced by a later grant via `supersede`; terminal |

### 3.3 Offer status (`Types.OfferStatus`)

| Value | Name | Meaning |
|---:|---|---|
| 0 | `None` | Never created |
| 1 | `Open` | Acceptable while `now < offerExpiresAt` (0 = never; exclusive expiry) |
| 2 | `Accepted` | Paid for / accepted; grant minted and `acceptedGrantTokenId` recorded |
| 3 | `Cancelled` | Withdrawn by grantor before acceptance |

### 3.4 Structs

**`Types.Work`** (`WorkRegistry.getWork`)

| Field | Type | Notes |
|---|---|---|
| `claimant` | `address` | Original claimant; also owner of the soulbound Work NFT |
| `contentHash` | `bytes32` | Hash of asset or Merkle root for a set; non-zero |
| `metadataURI` | `string` | Off-chain metadata pointer; editable only while `Claimed` |
| `verificationUid` | `bytes32` | Verifier attestation UID; 0 until verified; rotatable by verifier while Verified |
| `status` | `WorkStatus` | Current state |
| `claimedAt` | `uint64` | Unix timestamp of claim |
| `verifiedAt` | `uint64` | Timestamp of the latest transition into Verified; 0 if never |
| `terminatedAt` | `uint64` | Timestamp the work most recently left Verified; 0 if not terminated |

**`Types.TimeInterval`**: `{uint64 start; uint64 end;}` — half-open `[start, end)`;
`end == 0` means open-ended (still current). Used for append-only histories.

**`Types.WorksRootClaim`** (`WorkRegistry.getWorksRoot`)

| Field | Type | Notes |
|---|---|---|
| `owner` | `address` | Registrant; only owner can use root as grantor/grant source |
| `attestationUid` | `bytes32` | Verifier attestation UID; 0 until verified |
| `metadataURI` | `string` | Off-chain pointer; no update function exists |
| `status`, `claimedAt`, `verifiedAt`, `terminatedAt` | same semantics as `Work` |

**`Types.Grant`** (`LicenseRegistry.grantOf`)

| Field | Type | Notes |
|---|---|---|
| `workId` | `uint256` | Single-work grant (`0` when `worksRoot != 0`) |
| `worksRoot` | `bytes32` | Collective Merkle root (`0` when `workId != 0`) |
| `grantor` | `address` | Artist/root owner who issued the grant |
| `beneficiary` | `address` | Payee for usage royalties and recipient of upfront offer price; defaults to grantor at mint |
| `deedHash` | `bytes32` | Hash committing to legal deed text; non-zero |
| `scopeHash` | `bytes32` | Hash committing to scope JSON; non-zero |
| `validFrom` | `uint64` | Start of license window (defaults to mint time if 0) |
| `validTo` | `uint64` | End of license window; `0` = perpetual; exclusive boundary (`validFrom <= t < validTo`) |
| `mintedAt` | `uint64` | Creation timestamp |
| `revokedAt` | `uint64` | Timestamp of revoke/supersede/dispute/void; `0` when never terminated or after reinstatement |
| `transferable` | `bool` | If false, token is permanently soulbound (EIP-5192 `locked() == true`) |
| `exclusive` | `bool` | Must be non-transferable and single-work; blocks other live exclusive grants and cannot be rented |
| `status` | `GrantStatus` | Current state |
| `supersededBy` | `uint256` | Successor token id when `Superseded`; 0 otherwise |

**`LicenseRegistry.GrantParams`** — input to `grant`:

`workId`, `worksRoot`, `deedHash`, `scopeHash`, `validFrom`, `validTo`,
`transferable`, `exclusive`, `holder`, `beneficiary` (0 defaults to grantor).
`validFrom` 0 defaults to current time; `validTo` 0 means perpetual.

**`Types.Offer`** (`LicenseRegistry.offerOf`)

| Field | Type | Notes |
|---|---|---|
| `grantor` | `address` | Offer creator; must be work claimant / root owner |
| `beneficiary` | `address` | Receives upfront price; defaults to grantor if input was 0 |
| `token` | `address` | ERC-20 used for upfront price; `0` allowed only when `price == 0` |
| `workId` / `worksRoot` | as in `Grant` | Exactly one must be set |
| `deedHash` / `scopeHash` | `bytes32` | Terms commitments |
| `licenseValidFrom` | `uint64` | 0 defaults to accept time |
| `licenseValidTo` | `uint64` | 0 = perpetual |
| `offerExpiresAt` | `uint64` | 0 = never; offer cannot be accepted at/after this timestamp (`now >= expiry`; exclusive) |
| `price` | `uint256` | Upfront amount in `token` base units; 0 = free |
| `transferable`, `exclusive` | `bool` | Same rules as grants |
| `status` | `OfferStatus` | Open / Accepted / Cancelled |
| `acceptedBy` | `address` | Acceptor; 0 while open/cancelled |
| `acceptedGrantTokenId` | `uint256` | Minted grant id; 0 until accepted |

**`LicenseRegistry.OfferParams`** — input to `createOffer`; same fields except
status/accepted fields.

**`ModelRegistry.Manifest`** (`ModelRegistry.getManifest`)

| Field | Type | Notes |
|---|---|---|
| `operator` | `address` | Publisher; sole account allowed to update/deactivate/declare/unlink |
| `manifestHash` | `bytes32` | Commitment to canonical manifest JSON; non-zero |
| `manifestURI` | `string` | Off-chain pointer |
| `coverageUid` | `bytes32` | Auditor-anchored attestation UID; 0 when none |
| `publishedAt` | `uint64` | Creation timestamp |
| `active` | `bool` | Set false permanently by `deactivate`; no reactivation function |

---

## 4. State machines

### 4.1 Work claim / collective root lifecycle

```
                 claimWork / registerWorksRoot
                             │
                             ▼
                         ┌────────┐   verifyWork / verifyWorksRoot   ┌──────────┐
                         │ Claimed│ ───────────────────────────────► │ Verified │
                         └────┬───┘                                  └────┬─────┘
                              │ disputeWork / disputeWorksRoot             │ disputeWork / disputeWorksRoot
                              ▼                                            ▼
                         ┌─────────────────────────────────────────────────┐
                         │                    Disputed                      │
                         └───────────────┬─────────────────┬───────────────┘
                                         │ adjudicate(true)│ adjudicate(false)
                                         ▼                 ▼
                                    ┌────────┐      ┌──────────┐
                                    │ Voided │      │ Verified │   (only if verificationUid != 0;
                                    └────────┘      └──────────┘    Claimed→Disputed cannot reinstate)
```

Rules:

- `updateMetadata` works only for single works and only while `status == Claimed`.
  There is no metadata update function for roots.
- `verifyWork` / `verifyWorksRoot` only accept `Claimed`; a verifier cannot verify
  a `Disputed` claim (prevents overriding an arbiter's dispute) and cannot
  overwrite an already `Verified` attestation; use `updateWorkAttestation` /
  `updateWorksRootAttestation` to rotate an attestation UID while `Verified`.
- `disputeWork` accepts `Claimed` or `Verified`; only a previously `Verified` item
  contributes a closed verified interval at dispute time. A `Claimed` item has
  no verified interval.
- `adjudicate(..., false)` (reinstate) requires a stored non-zero
  `verificationUid`; a claim that was disputed while still `Claimed` can only be
  voided. This is intentional: an arbiter cannot create a verified claim out of
  an unverified one.
- Reinstate sets `verifiedAt = now`, `terminatedAt = 0`, and appends a new verified
  interval `[now, 0)`. The previous closed interval remains in history.
- Void closes any open verified interval (if none open, `terminatedAt` is set to
  now if it was 0) and sets status `Voided`.
- Work NFT is soulbound via `_update` override: transfers between non-zero
  addresses revert `WorkNotTransferable`. It is not an EIP-5192 implementation
  (no `locked()` function / interface id).

### 4.2 License grant lifecycle

Status transitions (in addition to time window and source-liveness checks):

```
              grant / acceptOffer
                      │
                      ▼
                  ┌────────┐
        ┌────────►│ Active │◄──────────────┐
        │         └──┬──┬──┘               │ adjudicate(false)
        │            │  │                  │ (only from Disputed;
        │            │  │                  │  exclusive conflict checked)
        │            │  │ dispute(tokenId) │
        │            │  ▼                  │
        │            │ ┌──────────┐────────┘
        │            │ │ Disputed │
        │            │ └────┬─────┘
        │            │      │ adjudicate(true) / voidGrant
        │            │      ▼
        │            │ ┌────────┐
        │            │ │ Voided │
        │            │ └────────┘
        │            │
        │            ├─ revoke(tokenId) ────────► Revoked
        │            ├─ supersede(tokenId, sucessor) ──► Superseded
        │            ├─ voidGrant(tokenId) ──────► Voided
        │            └─ (expiry does not change status; isActive becomes false)
        │
        └── only a Disputed grant can be reinstated
```

Important details:

- **Status vs liveness:** `status == Active` is not the same as "currently
  usable". `LicenseRegistry.isActive(tokenId)` additionally requires:
  - an existing owner (ERC-721 token exists / not burned — there is no burn),
  - `validFrom <= now`,
  - `validTo == 0 || now < validTo` (license windows are half-open
    `[validFrom, validTo)`; settlement periods are half-open too, so `periodEnd
    <= validTo` is allowed and the last valid instant is `validTo - 1` in integer
    seconds),
  - underlying work is currently `Verified` (or root currently `Verified`).
  A grant whose status is still `Active` can therefore be expired or suspended
  indirectly when its source work/root leaves `Verified`.
- **Revocation / supersede / dispute / void** set `revokedAt = now` (unless already
  set? they overwrite with current time; only `adjudicate(false)` clears it to 0),
  close the open grant-active interval at `now`, clear any active exclusive
  marker where applicable, clear the active ERC-4907 renter, and emit events.
  They never delete the token, grant struct, intervals or past events.
- **Expired grants** stay `Active` in status; `revoke`, `dispute`, `supersede`,
  `voidGrant` still check status `Active` (they do not require currently-live
  window). `revoke` on an expired Active grant is allowed; `supersede` requires a
  live successor; `dispute` on expired Active is allowed; `voidGrant` on expired
  Active is allowed. Transfers and `setUser` require `_isActive`, so they fail
  once expired.
- **Exclusive grants**:
  - `exclusive == true` requires `transferable == false` and single-work
    (`worksRoot == 0`).
  - At mint, `_exclusiveGrant[workId]` is checked against any existing exclusive
    that is `_isLive` (status Active, owner exists, `now < validTo`; ignores
    `validFrom`, so a future-dated exclusive conflicts too). The marker is set
    before the mint callback.
  - `voidGrant` / revoke / supersede / adjudicate(true) clear the marker when it
    points to this token (dispute leaves it for the reinstatement conflict
    check); reinstatement of a disputed exclusive checks for a newer live
    exclusive and reverts `ExclusiveConflict` if one exists, otherwise restores
    the marker.
  - Exclusive grants cannot be rented (`setUser` checks `g.exclusive` first and
    reverts `ExclusiveNotRentable`).
- **Supersede:** successor must be an existing `Active` grant that is `_isLive`
  (not expired) by the same grantor, over the same `workId` and `worksRoot`, and
  successor id non-zero and different from tokenId. The old token records
  `supersededBy = successorTokenId`, closes its interval, clears exclusive/renter,
  status `Superseded`.
- **Reinstatement of a non-exclusive grant** does not check anything else beyond
  being `Disputed`; it becomes `Active`, clears `revokedAt`, and appends a new
  active interval. A disputed exclusive reinstatement has the extra conflict
  check above.
- **Voided vs wasValidAt:** `wasValidAt` treats `Voided` as never valid at any
  timestamp. `Revoked`, `Superseded`, `Disputed`, and `Active` grants can still
  answer historical questions for periods before their gaps.

### 4.3 Offers

```
createOffer ──► Open ──(cancelOffer by grantor)──► Cancelled
                  │
                  └─(acceptOffer by anyone, pays price, mints grant)──► Accepted
```

- Creation requires `grantor` to be the current claimant of a `Verified` work
  or owner of a verified `worksRoot`; exactly one of `workId`/`worksRoot` set;
  non-zero deed/scope hashes; `price == 0` or `token != 0`; exclusive rules;
  license window not already expired (`licenseValidTo == 0` perpetual or `> now`
  and `> start`); `offerExpiresAt == 0` or `> now`.
- Offers do not auto-expire in storage; `acceptOffer` checks
  `offerExpiresAt != 0 && now >= offerExpiresAt` and reverts `OfferExpired`
  (exclusive expiry, consistent with creation rejecting `offerExpiresAt <= now`).
  Acceptance also re-runs `_issue`, which re-checks source claimant/root owner
  and current verification; if the work/root was voided after offer publication,
  acceptance reverts `WorkNotLicensable` / `WorksRootNotLicensable`. If the
  license window has ended in the meantime, `_issue` reverts `InvalidWindow`.
- `acceptOffer` sets offer `status = Accepted` and `acceptedBy = msg.sender`
  before external token call and mint (checks-effects-interactions); the whole
  transaction reverts atomically if payment or mint fails.
- **Payment:** if `price != 0` and `msg.sender != beneficiary`,
  `safeTransferFrom(msg.sender, beneficiary, price)` is called on the offer's
  ERC-20 `token`; the beneficiary's balance delta must equal `price` exactly or
  `PriceTransferMismatch` reverts (rejects fee-on-transfer tokens). There is no
  escrow and no protocol fee. If `msg.sender == beneficiary`, transfer is skipped
  entirely (self-payment no-op; `OfferAccepted.price` still records the agreed
  price, not an actual transfer).
- Free offers (`price == 0`) skip the token call and may have `token == 0`.

### 4.4 ERC-4907 rental

- `setUser(tokenId, user, expires)` can only be called by the current token owner
  (`msg.sender == ownerOf(tokenId)`; ERC-721 approvals/operators cannot rent).
  This is a deliberate deviation from ERC-4907's standard allowance for approved
  operators; `supportsInterface` still advertises ERC-4907.
- Reverts `ExclusiveNotRentable` if grant is exclusive, even before status checks.
- Requires grant `status == Active` and `_isActive(tokenId)` (currently within
  window and underlying source verified).
- `user != address(0)` requires `expires > now`. `user == address(0)` clears
  active rental (used to end a rental).
- Active rental state is `_users`, `_userSince`, `_userExpires`; `userOf` returns
  `_users` only while `_userExpires > now`, otherwise zero. `userExpires` returns
  raw stored expiry even if past; `rentalOf` returns raw stored fields even if
  expired (until cleared).
- A new different renter closes the old active interval at `now` (if its recorded
  end is later than now), pushes a new `[now, expires)` rental interval, and
  updates active fields.
- Re-setting the same still-active renter (`oldUser == user && _userExpires > now`)
  updates the last interval's `end` to the new `expires` (preserves original start;
  allows extension or shortening while still > now) and emits `UpdateUser`.
- Transfer, revoke, void, dispute and supersede call `_clearUser`, which closes
  the active rental interval at `now` (never extends past recorded expiry) and
  deletes active fields, emitting `UpdateUser(token, 0, 0)`. Historical rental
  intervals are retained for arrears settlement and `wasAuthorizedUserFor`.
- ERC-721 self-transfers (`transferFrom(owner, owner, tokenId)`) are treated as a
  no-op for AILR owner history, renter state and `GrantTransferred` events; only
  the standard ERC-721 `Transfer(owner, owner, tokenId)` log is emitted.
- `userOf` implements the ERC-4907 standard `UpdateUser` event and interface id
  0xad092b5c; `supportsInterface` also advertises EIP-5192 0xb45a3c0e.

### 4.5 Manifests and coverage

- `publish` creates an active manifest with `coverageUid = 0`.
- `update` is operator-only, active-only, requires non-zero hash; overwrites
  `manifestHash`/`manifestURI`, clears `coverageUid` if set (emits
  `CoverageCleared`), clears all declared licenses via `_clearLicenses` (emits
  `LicensesCleared` only if there was at least one), then emits `ManifestUpdated`.
- `deactivate` is operator-only, active-only and terminal (no reactivation
  function). It sets `active = false`, clears `coverageUid` if set (emits
  `CoverageCleared`), clears declarations via `_clearLicenses` (emits
  `LicensesCleared` if non-empty), and emits `ManifestDeactivated`. Raw getters
  and the CLI/TUI therefore cannot show stale coverage/declarations on an inactive
  manifest. Inactive manifests reject update/declare/unlink/attest and
  `isDeclarationLive`/`isCoverageValid` return false.
- `declareLicenses(manifestId, tokenIds[])` is operator-only, active-only:
  - iterates in caller-supplied order,
  - rejects duplicate already-linked token (`AlreadyDeclared`),
  - rejects if operator is not currently authorized (`isAuthorizedUser(tokenId,
    operator)` — holder or active renter of a live, non-exclusive etc. grant),
  - enforces total linked count <= `MAX_DECLARED_LICENSES = 64`; duplicate check
    runs before cap check, so a duplicate at the cap reports `AlreadyDeclared`,
  - appends token IDs and sets flags, emits `LicenseDeclared` per token,
  - an empty `tokenIds` array is a no-op (after operator/active checks) and does
    not clear existing coverage;
  - if any coverage existed and at least one token was declared, clears it and
    emits `CoverageCleared` at the end.
- `unlinkLicense` is operator-only, active-only, requires token currently linked;
  swap-removes from the array (last element moves into the removed slot; order is
  not preserved), clears flag, clears coverage if present (`CoverageCleared`),
  emits `LicenseUndeclared`.
- `attestCoverage(manifestId, attestationUid)` is `AUDITOR_ROLE`-only; requires
  active manifest, non-zero UID, at least one declared license, and **every**
  declared license currently authorized to the operator; then sets
  `coverageUid` and emits `CoverageAttested`.
- `clearCoverage(manifestId)` is `AUDITOR_ROLE`-only; exists-check via `_manifest`.
  If `coverageUid` is already zero it is a no-op (no event); otherwise sets it to
  zero and emits `CoverageCleared`.
- Dynamic views:
  - `isDeclarationLive(manifestId, tokenId)`: active manifest + linked + operator
    currently authorized (`isAuthorizedUser`).
  - `isCoverageValid(manifestId)`: active + non-zero coverageUid + non-empty
    linked list + every linked token currently authorized to operator. It does
    not consult the off-chain attestation contents; it is a live on-chain
    consistency check.
  - If a rental lapses, a grant is revoked/voided/disputed/expired, the work/root
    leaves Verified, or manifest becomes inactive, `isCoverageValid` becomes false
    even though `coverageUid` remains stored.

---

## 5. Historical time model (append-only intervals)

Five separate interval histories exist:

| History | Stored in | Pushed on | Closed on |
|---|---|---|---|
| Work verified intervals | `WorkRegistry._workIntervals[workId]` | `verifyWork`, `adjudicate(workId,false)` | `disputeWork` if was Verified, `adjudicate(true)` |
| Root verified intervals | `WorkRegistry._rootIntervals[root]` | `verifyWorksRoot`, `adjudicateWorksRoot(false)` | `disputeWorksRoot` if Verified, `adjudicateWorksRoot(true)` |
| Grant active intervals | `LicenseRegistry._grantIntervals[tokenId]` | `_issue`, `adjudicate(token,false)` | revoke, supersede, dispute, void, adjudicate(true) |
| Owner intervals | `LicenseRegistry._ownerIntervals[tokenId][owner]` | mint (`_update` from 0) + each transfer recipient | outgoing transfer (before new owner interval) |
| Rental intervals | `LicenseRegistry._rentalIntervals[tokenId][renter]` | `setUser` new rental; extension/shortening reuses last interval | replacing renter, clearing user, transfer/revoke/void/dispute/supersede, or expiry boundary check in `_closeActiveRental` |

> **Explanation — half-open time interval**
> `[start, end)` includes the instant/range starting at `start` and excludes
> `end`. For a verified work at `[100, 200)` and a settlement period
> `[100, 200)`, the work was verified for the whole period. If the work was
> disputed at `200`, an interval ending at `200` still covers a period ending at
> `200`; a period ending at `201` does not. Using half-open intervals avoids
> ambiguity about which side owns a boundary second.

Helpers and their exact meanings:

| Helper | Checks | Notes / traps |
|---|---|---|
| `WorkRegistry.wasVerifiedAt(workId, ts)` | Last verified interval with `start <= ts`; true if `end == 0 || ts < end` | Reverts for unknown work id (`_work` called) |
| `WorkRegistry.wasVerifiedThroughout(workId, s, e)` | `e > s` and an interval with `start <= s` and `(end == 0 || end >= e)` | A single interval must cover the whole period; gaps between closed and reopened intervals are not merged |
| `WorkRegistry.wasWorksRootVerifiedAt/Throughout` | Same for roots | Reverts unknown root |
| `LicenseRegistry.wasActiveThroughout(tokenId, s, e)` | Rejects `e <= s`, status `None`/`Voided`, `s < validFrom`, or `e > validTo` (when `validTo != 0`); requires a grant-active interval covering `[s, e)`. Does **not** check source verification (use `wasLicensedThroughout` or `wasValidAt`/`wasLicensedAt`). | Window/status are enforced; future-dated/expired periods are rejected. Historical lookups are O(log n) via binary search over sorted intervals |
| `LicenseRegistry.wasValidAt(tokenId, ts)` | Rejects `None`/`Voided`; requires `ts >= validFrom`, `ts >= mintedAt`, `validTo == 0 || ts < validTo` (exclusive), grant active interval at `ts`, and source work/root verified at `ts` | Combined point-in-time validity; does not check payer authorization or transfers |
| `LicenseRegistry.wasAuthorizedUserFor(tokenId, who, s, e)` | `who != 0`; returns true if owner interval or rental interval for `who` covers `[s, e)` | Historical owner/renter can settle for their period; a new holder cannot settle for a pre-acquisition period; intervals are append-only across transfers/re-renting |
| `LicenseRegistry.wasLicensedAt(tokenId, ts)` | Equivalent to `wasValidAt(tokenId, ts)` | Full point-in-time usability check (status/window/active interval/source) |
| `LicenseRegistry.wasLicensedThroughout(tokenId, s, e)` | Rejects `e <= s`, status `None`/`Voided`, window violation; requires grant-active interval and source verified throughout `[s, e)` | Full period usability check; O(log n) interval lookup |

`WorkRegistry.wasVerifiedAt` scalar fields vs intervals:

- `Work.verifiedAt` and `WorksRootClaim.verifiedAt` are overwritten with `now` on
  every reinstatement; the intervals preserve the full history.
- `terminatedAt` is set on dispute if previously Verified (or on void if not
  already set), and reset to 0 on reinstatement.
- Interval histories are appended in non-decreasing start order. Both registries
  use a binary search (`_startedCount`) to find the latest interval starting at or
  before a timestamp, making historical lookups O(log n) storage reads instead of
  O(n) scans. Histories can still grow via role-driven dispute/reinstate cycles or
  rentals; storage growth remains, but query gas grows logarithmically.
- `LicenseRegistry` active intervals start at **mint time**, not at `validFrom`,
  even for future-dated grants. `wasValidAt`/`wasActiveThroughout` therefore also
  check the `validFrom`/`validTo` window and `mintedAt`.

> **Explanation — append-only history**
> Instead of overwriting past state, the contracts append closed time intervals
> (and emit events) and only edit the currently-open interval's `end` when a
> state transition happens. Closed intervals are never rewritten. This lets
> third parties reconstruct whether a work, grant, ownership or rental was valid
> at a past timestamp, even after later disputes, reinstatements, transfers or
> re-rentals. It is not a full event-replay system: current status fields are
> mutable summaries; exact full reconstruction (transfers, who owned what at
> every instant, all offer/revocation events) requires replaying events from an
> indexer.

---

## 6. End-to-end flows

### 6.1 Claim → verify → license (direct grant)

```
artist:  WorkRegistry.claimWork(contentHash, metadataURI) ──► workId, status Claimed, soulbound NFT
verifier: WorkRegistry.verifyWork(workId, attestationUid) ──► status Verified, verifiedAt=now, interval [now,0)
artist:  LicenseRegistry.grant(GrantParams{workId, deedHash, scopeHash, holder, ...})
         └─ checks msg.sender == WorkRegistry.claimantOf(workId), isLicensable(workId),
            hashes non-zero, valid window, exclusive conflict if exclusive
         └─ mints License NFT #tokenId to holder; status Active; interval [now,0)
         └─ if !transferable emits Locked(tokenId), then GrantIssued(...)
```

`grant` itself moves no money and requires no payment; it is an artist-issued
license (or, for collective roots, a verified root owner issuing over the root).

### 6.2 Standing offer → payment → license

```
artist:  LicenseRegistry.createOffer(OfferParams{token, workId/worksRoot, price, terms...})
         └─ checks verified claimant/root owner, terms, price/token consistency, windows
buyer:   ERC20(token).approve(LicenseRegistry, price)
buyer:   LicenseRegistry.acceptOffer(offerId)
         └─ offer Open, not expired
         └─ status=Accepted, acceptedBy=buyer
         └─ if price != 0 && buyer != beneficiary:
              safeTransferFrom(buyer -> beneficiary, price); check exact received delta
         └─ _issue(...): re-validate source/terms and mint grant to buyer
         └─ link offer.acceptedGrantTokenId = tokenId
         └─ emit OfferAccepted(offerId, acceptedBy, tokenId, price)
```

### 6.3 Rental (ERC-4907)

```
holder: LicenseRegistry.setUser(tokenId, renter, expires)
        └─ requires msg.sender == current owner, non-exclusive, Active status,
           _isActive(tokenId), expires > now if renter != 0
        └─ records active rental + appends [now, expires) to rental history
renter: may pay usage royalties for periods fully inside their rental interval
```

### 6.4 Transfer, revoke, supersede, dispute, void

```
holder (if transferable): transferFrom / safeTransferFrom
  └─ _update checks grant.transferable, Active status, _isActive (window + source)
  └─ closes old owner interval, opens new owner interval, clears active renter,
     emits GrantTransferred

grantor: revoke(tokenId)          Active -> Revoked; revokedAt=now; interval closed;
                                  exclusive marker cleared; renter cleared
grantor: supersede(tokenId, succ) Active -> Superseded; succ must be live same grantor/source;
                                  supersededBy=succ; interval closed; exclusive/renter cleared
disputer: dispute(tokenId)        Active -> Disputed; revokedAt=now; interval closed; renter cleared
arbiter: adjudicate(tokenId,true) Disputed -> Voided; interval closed; exclusive/renter cleared
arbiter: adjudicate(tokenId,false) Disputed -> Active; revokedAt=0; new interval [now,0)
                                   exclusive conflict checked and marker restored
arbiter: voidGrant(tokenId)       Active or Disputed -> Voided; same cleanup
```

Note: `dispute` does not clear the exclusive marker immediately (only renter is
cleared via `_clearUser`; `_clearExclusive` is not called in `dispute`). While a
disputed exclusive token blocks `supersede`? `_isLive(existing)` returns false
because status is `Disputed`, so a new exclusive can be minted; if the dispute is
reinstated later, `adjudicate(false)` checks `_exclusiveGrant` and reverts if a
newer live exclusive exists. `voidGrant` and `adjudicate(true)` clear the marker.
This is consistent with tests and invariants (at most one live exclusive).

### 6.5 Metered usage settlement

```
authorized payer (current/former owner or renter covering whole period):
  ERC20(vault.paymentToken).approve(RoyaltyVault, amount)
  RoyaltyVault.payLicense(licenseTokenId, amount, periodStart, periodEnd, units, reportHash)
    └─ validates non-zero amount/units/reportHash, periodEnd > periodStart,
       periodEnd <= now
    └─ grant exists and status != Voided
    └─ periodStart >= grant.validFrom, periodEnd <= grant.validTo (if validTo != 0)
    └─ grant continuously active over [periodStart, periodEnd)
    └─ msg.sender authorized user (owner/renter interval) over whole period
    └─ source work/root continuously Verified over whole period
    └─ transferFrom(msg.sender -> vault, amount); measured received > 0
    └─ accrued[grant.beneficiary] += received
    └─ totalPaid[tokenId] += received; totalUnits[tokenId] += units; reportCount[tokenId]++
    └─ emit UsagePaid(tokenId, payer, beneficiary, received, periodStart, periodEnd, units, reportHash)

beneficiary: RoyaltyVault.withdraw()        -> transfer accrued to msg.sender
             RoyaltyVault.withdrawTo(to)    -> transfer accrued to `to`
```

Key properties:

- `amount` is not computed from `units` or from an on-chain rate; the caller
  supplies both. The rate card lives only in the off-chain scope JSON whose hash
  is in the grant. There is no on-chain check that the amount is sufficient or
  matches the report.
- `reportHash` is merely a non-zero 32-byte commitment; the contract never reads
  report contents.
- The vault credits only the **actual received** token delta (fee-on-transfer safe
  for accounting), not the nominal `amount`.
- Credited amounts are a liability to `beneficiary`; `withdraw`/`withdrawTo`
  transfer the exact accrued amount. Tokens sent directly to the vault outside
  `payLicense` are not credited and cannot be rescued (no admin, no rescue).
- `withdrawTo` accepts any non-zero `to`; anyone who controls the beneficiary
  address can direct its balance there. If the beneficiary is a contract, it must
  be able to call `withdraw`/`withdrawTo`.
- Payments are final: no refund, escrow, reversal, chargeback, or admin freeze.

### 6.6 Model manifest + declared licenses + coverage

```
operator: ModelRegistry.publish(manifestHash, manifestURI) ──► manifestId, active=true
operator: ModelRegistry.declareLicenses(manifestId, [tokenIds...])
          └─ each token must currently satisfy isAuthorizedUser(tokenId, operator)
          └─ coverage cleared if it existed
auditor:  ModelRegistry.attestCoverage(manifestId, coverageUid)
          └─ active, non-empty declarations, all currently authorized
          └─ sets coverageUid; emits CoverageAttested
views:    isDeclarationLive / isCoverageValid re-check current status dynamically
```

Operators can `update` (changes hash/URI, clears declarations and coverage),
`unlinkLicense` (removes one declaration, clears coverage), and `deactivate`
(permanent; no reactivation function). Auditor can `clearCoverage` at any time.
The contract does not verify that the off-chain manifest matches license token
IDs or that the auditor opinion is sound; it only anchors UIDs and checks
live authorizations on-chain.

### 6.7 Collective license (Merkle root)

1. Root owner calls `WorkRegistry.registerWorksRoot(root, metadataURI)`, status
   `Claimed`.
2. Verifier calls `verifyWorksRoot(root, attestationUid)`; status `Verified`.
3. Root owner creates grant/offer with `worksRoot = root`, `workId = 0`
   (exclusive forbidden for roots). `LicenseRegistry` verifies `worksRootOwner ==
   grantor` and `isWorksRootLicensable(root)`.
4. `LicenseRegistry.isWorkCovered(tokenId, workId, proof)`:
   - returns false if `_isActive(tokenId)` is false,
   - for single-work grants returns `g.workId == workId`,
   - for root grants verifies `MerkleProof.verifyCalldata(proof, g.worksRoot,
     leafFor(workId))` where `leafFor(workId) = keccak256(bytes.concat(keccak256(abi.encode(workId))))`.
5. `crates/encoding::build_merkle_tree` produces a compatible sorted,
   duplicate-rejecting tree and proofs (see `offchain-rust.md`).

---

## 7. Commitments and hashing

The chain stores only hashes/fingerprints for legal and machine-readable terms.
The full content lives off-chain (IPFS/Arweave/etc.) and can be verified later by
re-hashing.

| On-chain value | Off-chain helper | Exact digest formula |
|---|---|---|
| `deedHash` | `ailr_encoding::deed_hash` | `keccak256("ailr:v1:deed:" || utf8(deed_text))` |
| `scopeHash` | `ailr_encoding::scope_hash` | `keccak256("ailr:v1:scope:" || canonical_json(scope))` |
| `manifestHash` | `ailr_encoding::manifest_hash` | `keccak256("ailr:v1:manifest:" || canonical_json(manifest))` |
| `reportHash` | `ailr_encoding::report_hash` | `keccak256("ailr:v1:report:" || canonical_json(report))` |
| Merkle leaf | `ailr_encoding::work_leaf` / `LicenseRegistry.leafFor` | `keccak256(keccak256(abi.encode(uint256 workId)))` (32-byte big-endian encoding) |
| Merkle pair hash | `ailr_encoding::hash_pair` / OZ `MerkleProof` | `keccak256(sorted(a,b))` where `a,b` are two 32-byte hashes sorted lexicographically ascending |

> **Explanation — commitment / hash**
> A cryptographic hash (here `keccak256`) maps arbitrary data to a fixed 32-byte
> value from which the input is computationally infeasible to recover. Storing
> only the hash on-chain proves that a later-revealed document is byte-for-byte
> the one committed to, without putting the document itself on the public chain.
> It does **not** prove the document is truthful or that the signer had authority;
> those rely on the verifier/arbiter roles and off-chain process.

> **Explanation — canonical JSON**
> JSON objects are unordered by specification, and whitespace/spacing varies
> between serializers. If two clients serialize the same object differently,
> hashes differ. The `crates/encoding` canonicalizer sorts object keys
> lexicographically, removes insignificant whitespace, preserves array order, and
> rejects non-integer JSON numbers (floats must be represented as strings such as
> `"0.0004"` or integers). That makes hashing deterministic across languages.

> **Explanation — domain separation**
> Prefixing a payload with a type-specific string (`ailr:v1:deed:`,
> `ailr:v1:scope:`, etc.) ensures that a hash produced for one kind of document
> cannot be passed off as a hash for another kind, even if the underlying bytes
> happen to be identical. The `hash_domains_are_separated` test specifically
> checks the four prefixes differ. Contracts themselves only compare/store
> opaque `bytes32` values; clients must use the correct formula.

Contracts do not validate that a `deedHash` or `scopeHash` matches any particular
off-chain schema; only non-zero is enforced. Likewise, `verificationUid`,
`attestationUid` and `coverageUid` are opaque bytes32 values from the contracts'
perspective (EAS or another attestation system is an off-chain/integration
choice).

---

## 8. Payments and money flows

| Path | Token | Payer | Payee | When | Finality |
|---|---|---|---|---|---|
| Upfront offer price | `Offer.token` (any ERC-20 chosen by artist; 0 allowed if price 0) | Acceptor (`acceptOffer` caller) | `Offer.beneficiary` | Same transaction as grant mint | Final; no refund/escrow |
| Metered usage | `RoyaltyVault.paymentToken` (immutable; set at deploy; USDC default on supported chains) | Authorized holder or historical renter (`payLicense` caller) | `Grant.beneficiary` via `accrued` then `withdraw`/`withdrawTo` | After period ends (arrears allowed) | Final; no admin reversal |

- **No protocol fee, no fee switch, no token issuance, no native ETH acceptance**
  (functions are non-payable; no `receive`/`fallback`). Gas is paid by the
  transaction sender in the chain's native currency; that is separate from AILR.
- **Different tokens possible:** `Offer.token` is unrestricted (aside from
  non-zero when price > 0 and failing transfer checks); `RoyaltyVault` accepts
  only its constructor-set `paymentToken`. An offer can therefore be priced in
  token A while usage royalties settle in token B. Integrators must check both.
- **Token checks:** `acceptOffer` rejects fee-on-transfer tokens by requiring the
  received delta equals the price; `payLicense` credits the measured net received
  amount and rejects zero received. No token is validated at deploy beyond
  `PAYMENT_TOKEN.code.length > 0` (script) and non-zero constructor argument.
- **USDC defaults:** `Deploy.s.sol` and `setup.rs` hard-code USDC addresses for
  chain 10 (OP Mainnet), 8453 (Base), 42161 (Arbitrum One), 84532 (Base Sepolia);
  other chains require an explicit `PAYMENT_TOKEN`, or chain 31337 with
  `ALLOW_MOCK_USDC=true` deploys test-only `MockUSDC` (permissionless `mint`,
  never for production).
- **MockUSDC** is in `contracts/mocks/MockUSDC.sol`, is an ERC-20 with 6 decimals
  (matching USDC) whose `mint` is callable by anyone; that is intentional for
  local tests and a deliberate hazard if mistakenly used on a real deployment.
- **Offer token trust:** offers can be denominated in any ERC-20 selected by the
  grantor; the balance-delta check cannot prove payment for a malicious token
  that spoofs `balanceOf`. Acceptors must verify `Offer.token` is a trusted token
  (e.g. USDC). See `CONCERNS.md` F-07/C-16.

---

## 9. Trust boundaries and security model

**On-chain enforcement (deterministic, verifiable by anyone):**

- Signature/role authorization via `msg.sender` and OpenZeppelin `AccessControl`.
- State-machine rules, revert conditions, uniqueness of live exclusives, one
  owner/token via ERC-721.
- Payment transfer execution via ERC-20 `transferFrom`/`transfer` with exact
  account checks.
- Append-only interval histories and historical helper answers.
- Reentrancy protection: `ReentrancyGuard` wraps `WorkRegistry.claimWork` and the
  state-mutating LicenseRegistry entry points that perform external token calls or
  mint callbacks (`grant`, `createOffer`/`cancelOffer`, `acceptOffer`, `revoke`,
  `supersede`, `dispute`, `adjudicate`, `voidGrant`, `setUser`); `RoyaltyVault`
  guards `payLicense`, `withdraw`, `withdrawTo`. Inherited ERC-721
  `transferFrom`/`safeTransferFrom` are not wrapped in `ReentrancyGuard`, but
  `_update` performs no external call; `safeTransferFrom`'s receiver hook runs
  after state is consistent. See `AcceptOfferTokenSafety.t.sol` and
  `ExclusiveReentrancy.t.sol`.
- Event ordering: ERC-721 `Transfer` mint log precedes business events so
  indexers see mint then `WorkClaimed`/`Locked`/`GrantIssued`.
- Constructor zero-address guards on all four contracts.

**Trusted or off-chain assumptions (not proven by the contracts):**

- **Verifier** truthfully verifies authorship and does not verify duplicate or
  stolen claims (no duplicate-content detection on-chain).
- **Disputer/Arbiter/Auditor/Admin** are honest/accountable role holders
  (multisig recommended); roles can suspend/void grants, anchor/clear coverage,
  verify claims, and admin can reassign roles. They cannot move vault funds,
  edit deed/scope hashes, delete history, or upgrade contracts.
- **Attestation UIDs** (verification/coverage) are not checked against an
  on-chain attestation registry like EAS; the contract merely stores the UID.
- **Metadata URIs, legal deeds, scope texts, rate cards, manifests, usage
  reports** live off-chain; hashes prove integrity only if the off-chain content
  is available and the witness matches.
- **Usage reporting:** nobody can force an operator to call `payLicense`, and
  amounts/units are caller-declared; compliance relies on off-chain contracts,
  auditing, reputation/bonds or future oracle/reporting integrations.
- **Off-chain infrastructure:** RPC endpoints, indexers, explorer/verification
  APIs, fiat payment processors, KYC/tax systems are external and not part of
  this repository.

> **Explanation — reentrancy**
> Reentrancy is when an external call (for example, an ERC-20 `transferFrom` or
> an ERC-721 receiver callback) calls back into the contract before the first
> function finishes, potentially observing or changing half-updated state.
> AILR applies `ReentrancyGuard` (`nonReentrant`) on state-changing entry points
> that make external calls or mint tokens, and follows checks-effects-interactions
> in `_issue`/`claimWork`/`acceptOffer` so state is final before callbacks.

---

## 10. Off-chain components in the architecture

| Component | Role in the system | Trust/notes |
|---|---|---|
| `script/Deploy.s.sol` | Deploys four contracts (+ optional MockUSDC), configures roles/handover/renounce, writes `deployments/<chainId>.json` | Canonical deploy path; uses `PRIVATE_KEY` env; checks `PAYMENT_TOKEN.code.length`; descriptor anti-overwrite guard |
| `script/verify_sources.py` | Reads descriptor, ABI-encodes constructor args with `cast`, runs `forge verify-contract` per contract | Needs `ETHERSCAN_API_KEY`; supports `--dry-run` |
| `registry-cli setup` | Guided interactive / non-interactive wrapper around `Deploy.s.sol`, with preflight chain-id/key/token checks, simulation, confirmation, post-deploy code+role verification | Keeps key in memory/env, not on disk; uses `DescriptorBackup` to prevent simulated descriptors leaking |
| `registry-cli` (inspect/hash) | Read-only inspection of works/grants/offers/manifests; hashing helpers | Checks chain ID + contract code for the queried contract(s) before reporting; does not send transactions |
| `registry-tui` | Read-only terminal UI over works/grants/offers/manifests with background RPC worker | Checks chain ID + code of work/license/model registries; no transaction signing; no vault tab |
| `ailr-encoding` Rust crate | Canonical JSON + domain-separated hashes + Merkle tree/proofs | Must match Solidity `leafFor` and hash conventions; golden vectors pin parity |
| `deployments/<chainId>.json` | Local deployment descriptor (gitignored by default) | Written by deploy script; required by CLI/TUI; contains chainId, admin, deployer, paymentToken, mockPaymentToken, startBlock, deployedAt, 4 contract addresses |

The off-chain tooling is documented in detail in [`offchain-rust.md`](./offchain-rust.md)
and [`operations.md`](./operations.md).

---

## 11. Design invariants and properties

The invariants tested/fuzzed and intended by the code:

1. At most one live exclusive grant per work (checked including future-dated
   exclusives, reinstatements; invariant suite).
2. An active grant always has a currently licensable source work/root
   (`isActive` rechecks `isLicensable`/`isWorksRootLicensable`).
3. A grant's status alone is not liveness; `isActive` combines status, owner,
   window, and source verification.
4. Soulbound (`transferable == false`) grants can never be transferred; EIP-5192
   `locked()` returns true permanently.
5. Exclusive grants cannot be transferred (`exclusive && transferable` rejected
   everywhere) and cannot be rented.
6. Only the grantor can revoke/supersede; only disputer can dispute; only
   arbiter can adjudicate/void; only auditor can attest/clear coverage; only
   verifier can verify/dispute works/roots.
7. Voided grants are rejected by `RoyaltyVault`; settlement requires continuous
   grant-active interval, source-verified interval, correct grant window, and
   continuous owner/renter authorization over the whole period.
8. Vault accounting: `paymentToken.balanceOf(vault) >= sum(accrued)` for all
   beneficiaries under normal transfers (fee-on-transfer accounting credits net
   received; invariant checked for handler).
9. Manifest linked licenses never exceed `MAX_DECLARED_LICENSES = 64`; coverage
   validity implies active manifest, non-zero coverage UID, non-empty declarations
   and all declarations currently live for operator.
10. Constructor addresses non-zero; no admin/emergency functions over issued
    grants or vault funds; no upgrade path.
11. Event order: mint `Transfer` before business events; state mutations before
    external interactions/callbacks; reentrancy guards on mutating entry points.

---

## 12. Known limitations and extension points

See [`../FEATURES.md`](../FEATURES.md) for stakeholder-oriented gaps and
[`CONCERNS.md`](./CONCERNS.md) for code-level observations. Highlights:

- No external audit yet (only internal audit history).
- No on-chain duplicate-content detection; verifier gate is the only defence.
- No rate-card enforcement, no reporting verification, no forced payment;
  metered payment is payer-declared.
- No on-chain revenue splitting; one beneficiary per grant (a collective can use
  one treasury beneficiary; internal splits are off-chain).
- No refunds/escrow; payments final.
- No resale royalty (ERC-2981 not implemented) even if a license is transferable.
- No fiat rails, tax/KYC, invoicing, or off-ramp in the repo.
- Scope terms (`uses`, `territory`, `sublicensing`, etc.) live in hashed off-chain
  JSON and are not enforced by contracts.
- Metadata URIs are not stored in ERC-721 `tokenURI`; wallets/explorers will not
  automatically resolve them from the NFTs.
- Work tokens are soulbound by custom transfer check, not EIP-5192 (`locked()`
  only exists on LicenseRegistry).
- `ModelRegistry.deactivate` clears coverage and declarations (fixed); no
  reactivation path exists by design.
- `Offer.token` arbitrary-ERC-20 trust and permissionless root squatting remain
  risks (F-07/C-16/C-22 in `CONCERNS.md`); no on-chain fiat/rate enforcement or
  forced payment exists (C-01/C-02).
- `RENOUNCE_ADMIN=true` removes `DEFAULT_ADMIN_ROLE` from everyone, making role
  assignment permanently immutable; plan handover keys accordingly.
- Off-chain attestation systems (EAS etc.), indexer, web UI, and compliance layer
  are integration choices, not included here.
