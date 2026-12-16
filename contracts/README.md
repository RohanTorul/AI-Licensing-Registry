# Contracts

Four registries implementing the protocol described in [`../README.md`](../README.md). Audit findings from [`../AUDIT.md`](../AUDIT.md) are remediated in the git history (one branch per finding).

| File | Role |
|---|---|
| `Types.sol` | shared enums / structs (`Work`, `WorksRootClaim`, `Grant`, `Offer`) |
| `WorkRegistry.sol` | permissionless soulbound work claims; verifier gate (`Claimed → Verified`); disputes/adjudication; registered + verifier-attested collective `worksRoot`s; metadata editable only while `Claimed` |
| `LicenseRegistry.sol` | one ERC-721 per grant; standing offers; EIP-5192 lock, ERC-4907 rental, revoke/supersede/dispute/void, Merkle-root collective grants, live/historical views |
| `ModelRegistry.sol` | manifests + declared licenses + coverage attestations; unlink; live/revalidation views |
| `RoyaltyVault.sol` | metered usage settlement; **100% to the beneficiary, no fee, no admin, no upgrade** |
| `mocks/MockUSDC.sol` | test-only ERC-20 (deploy script requires explicit `ALLOW_MOCK_USDC=true` opt-in) |

## Core rules encoded

1. **Nothing is licensable until a verifier attests the claim** (`WorkRegistry.isLicensable`). Claims and works roots are verified only from `Claimed`; a verifier can never verify a `Disputed` claim, and an arbiter cannot reinstate an unverified claim/root. A `Claimed` claim (no attestation yet) that gets disputed can therefore only be voided — the artist must file a fresh claim under a new work id; this is the intended recovery path. A `Verified` claim/root's attestation UID can be rotated or corrected by the verifier via `updateWorkAttestation` / `updateWorksRootAttestation` without changing status or `verifiedAt`.
2. **Collective grants/offers require an anchored root**: the root must be registered in `WorkRegistry` by the grantor and verifier-attested before `LicenseRegistry` accepts it; a non-owner cannot use it.
3. **Standing offers**: `createOffer` validates terms (exclusive must be soulbound and single-work; windows must not already be expired; price requires a token). `acceptOffer` pays the beneficiary directly, measures the actual received amount (fee-on-transfer tokens revert `PriceTransferMismatch`), and mints the grant to the acceptor. `OfferAccepted.price` is the agreed offer price; when acceptor == beneficiary it is a self-payment no-op and no tokens move.
4. **The legal text is never stored on-chain** — only `deedHash` / `scopeHash` commitments, domain-separated and canonicalised by `crates/encoding`.
5. **State is append-only**: revoke / supersede / dispute / void change status and emit events; tokens and history are never deleted. `revokedAt` is set by revoke, supersede and dispute (cleared on reinstatement). `Voided` grants are treated as never valid by `wasValidAt`.
6. **Soulbound is enforced**: `transferable == false` ⇒ transfer reverts and `locked(tokenId) == true` permanently (EIP-5192 permanence; `Locked` is emitted at mint, `Unlocked` never). Liveness/non-transferability for other reasons is reported by `isActive` / `isAuthorizedUser`.
7. **Exclusivity is strict**: exclusive grants must be non-transferable and **cannot be rented** (ERC-4907). Conflicts are checked against any live exclusive (including future-dated ones); reinstating a disputed exclusive conflicts with a newer live exclusive. The exclusive marker is written before minting and state-changing entry points share a reentrancy guard.
8. **A grant is live only while its source is valid**: `isActive` requires `Active` status, an open window, and the underlying work (or collective root) still `Verified` in `WorkRegistry`. Transfers require liveness. A work/root dispute suspends all its grants; a void kills them. Verified periods and grant-active periods are recorded as append-only `TimeInterval` history: `wasVerifiedAt`/`wasValidAt` answers for a past timestamp are stable across later disputes and reinstatements (a `Voided` adjudication still marks the grant as never valid by design), and vault settlement requires the source verified and the grant continuously active for the whole period.
9. **Forged mints are containable**: `dispute` pauses a grant and sets `revokedAt`; `adjudicate(tokenId, true)` / `voidGrant` voids it permanently; history is preserved.
10. **Rentals**: ERC-4907 `setUser` can only be called by the current holder (not by ERC-721 approvals/operators), is blocked for exclusive grants, expires at `expires <= now` (standard semantics), and active rental rights are cleared by transfer/revoke/void/dispute. Rental history is kept per token/renter as append-only intervals, so a renter can still settle usage accrued during their rental after expiry, revocation, transfer or re-renting; extending the same still-active renter preserves the original start.
11. **Royalty settlement**: `payLicense` settles usage for periods inside the grant's `[validFrom, validTo]` window, even in arrears after the license/rental expired or was revoked/disputed (rejected for `Voided` grants, for periods that are not continuously active — including dispute gaps closed by a later reinstatement — or when the work/root was not verified for the whole period). Payer must be a recorded owner or renter whose ownership/rental interval covered the whole period (ownership and rental history are append-only, so former owners/renters can settle pre-transfer/pre-termination usage and a new holder cannot settle periods before acquisition); `amount`, `units`, `reportHash` must be non-zero and periods cannot end in the future. It credits the **amount actually received** (fee-on-transfer safe) to the grant `beneficiary` and is final (no admin or reversal). `withdraw` / `withdrawTo` are available.
12. **Manifests can be updated, unlinked and revalidated**: update clears declarations and coverage; `unlinkLicense` removes a declaration (clearing coverage); inactive manifests reject update/declare/unlink/attest; `attestCoverage` requires a non-empty set of live declarations; `CoverageCleared` is a distinct event; `isDeclarationLive` / `isCoverageValid` revalidate dynamically (a renter's declaration lapses with the rental). A manifest can declare at most `MAX_DECLARED_LICENSES = 64` licence tokens so all validation/coverage loops stay bounded in gas.
13. **Supersede points forward**: `supersede(tokenId, successorTokenId)` requires a live (`Active`, non-expired) successor owned by the same grantor over the same work/root, and records `supersededBy`.
14. **Event order**: the ERC-721 `Transfer` mint log is emitted before the registry business events (`WorkClaimed`, `Locked`, `GrantIssued`); state is fully written before the mint callback and mutators are reentrancy-guarded.

## Known limits (read before mainnet)

- **Unaudited externally.** Internal audit remediation only; see `AUDIT.md`.
- **Verifier/arbiter/disputer/auditor roles are trusted keys.** They can verify claims, suspend/void grants, and anchor coverage; they cannot move funds, change hashes or delete history. `DEFAULT_ADMIN_ROLE` can regrant roles. Hand roles to independent holders or renounce.
- **No on-chain duplicate-content detection**: the same asset can be claimed twice by different keys. The verifier gate is the only defence.
- **`wasValidAt` is lightweight.** Exact reconstruction (transfers, dispute windows) requires replaying events through an indexer.
- **Merkle-root grants do not split royalties** on-chain — one `beneficiary`; a collective settles internally.
- **Scope terms are not enforced on-chain** (`uses`, `territory`, `sublicensing` live in the hashed scope JSON; exclusive rental is blocked, everything else is an audit/off-chain matter).
- **Payments are final and non-rescuable.** Direct ERC-20 transfers to the vault are unrecoverable; beneficiaries must be able to call `withdraw`/`withdrawTo`.
- **Artifact-level binding** (C2PA-style manifest attached to the model file) is off-chain and not in these contracts.

## Run

```bash
forge build                                     # compile contracts (Foundry)
forge test                                      # full Foundry suite (unit, fuzz, invariants, demo)
forge test --match-test test_EndToEndDemo -vv   # annotated end-to-end demo
cargo test --workspace                          # Rust encoding + CLI tests
```
