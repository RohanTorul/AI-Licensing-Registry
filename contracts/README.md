# Contracts

Four registries implementing the protocol described in [`../README.md`](../README.md).

| File | Role |
|---|---|
| `Types.sol` | shared enums / structs (`Work`, `Grant`, `Offer`) |
| `WorkRegistry.sol` | permissionless claims, verifier attestation gate, dispute/adjudication; soulbound |
| `LicenseRegistry.sol` | one NFT per license grant; standing offers (`createOffer` / `acceptOffer`), EIP-5192 lock, ERC-4907 rental, revoke/void/supersede, Merkle-root collective grants, historical validity |
| `ModelRegistry.sol` | operator manifests + declared license tokens; auditor coverage attestation anchor |
| `RoyaltyVault.sol` | metered usage payments split; **100% to the grant beneficiary, no fee, no admin** |
| `mocks/MockUSDC.sol` | test-only ERC-20 |

## Core rules encoded

1. **Nothing is licensable until a verifier attests the claim** (`WorkRegistry.isLicensable`).
2. **Only the claimant can grant** on a work; grants for works via a Merkle root are open (collective grants).
3. **Standing offers let a lab buy a license without the artist being online**: `createOffer` publishes terms + upfront price; `acceptOffer` pays the offer beneficiary directly and mints the grant.
4. **The legal text is never stored on-chain** — only `deedHash` / `scopeHash` (content commitments).
5. **State is append-only**: revoke / dispute / void / supersede change status and emit events; tokens and history are never deleted.
6. **Soulbound is enforced at the token level**: `transferable == false` ⇒ transfer reverts and `locked(tokenId) == true`.
7. **Exclusive grants must be soulbound**, and a second live exclusive on the same work reverts (`ExclusiveConflict`).
8. **Forged mints are containable**: `dispute` → `adjudicate(tokenId, true)` voids the grant and kills `isActive` / `isAuthorizedUser` / `wasValidAt`, without touching the event history.
9. **Rentals carry the right, not title**: `setUser` (ERC-4907) lets a lab grant a time-bounded renter; transfer / revoke / void clears it.
10. **Royalties follow `beneficiary`** (defaults to grantor) and are pull-withdrawn. A manifest change invalidates its previous coverage opinion.

## Known limits (read before mainnet)

- `wasValidAt` is a **lightweight** check. Exact reconstruction of who held what and when (transfers, dispute windows) must replay events through an indexer.
- **Merkle-root grants do not split royalties** on-chain — one `beneficiary`; a collective settles internally.
- **No on-chain duplicate-content detection**: the same asset can be claimed twice by different keys. The verifier gate is the only defence.
- **Verifier / arbiter / auditor roles are trusted keys** (`VERIFIER_ROLE`, `ARBITER_ROLE`, `DISPUTER_ROLE`, `AUDITOR_ROLE`). Governance of those keys is the real security surface.
- `ModelRegistry.declareLicenses` validates holdings **at declaration time**. Ongoing enforcement is the auditor's off-chain job (and the `LicenseCoverage` attestation).
- Artifact-level binding (C2PA-style manifest attached to the model file) is off-chain and not in these contracts.
- **Unaudited.**

## Run

```bash
forge build                                     # compile contracts (Foundry)
forge test                                      # 47 Foundry tests
forge test --match-test test_EndToEndDemo -vv   # annotated end-to-end demo
cargo test --workspace                          # Rust encoding golden vectors
```
