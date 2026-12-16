# Critical Audit — Open AI Licensing Registry

**Scope audited:** 5 Solidity contracts, deploy script, 6 test files (47 tests), Rust `encoding` + `cli` crates, docs, config.
**Method:** full read of every source file, `forge build` / `forge test` / `forge lint`, `cargo test` / `cargo clippy`, plus 19 purpose-written PoC tests confirming the bugs below (all reproduced, then removed so the tree is clean). Baseline: 47/47 forge tests pass, 11/11 cargo tests pass, clippy clean — **but the passing suite misses almost every bug below.** Notable: 22 forge-lint warnings (incl. `reentrancy-events`, `unsafe-typecast`, `calls-loop`, `require-revert-in-loop`).

---

## Critical

### C1. Anyone can mint a "license" over any artist's works (collective/Merkle grants are unanchored) — `LicenseRegistry.sol:126-188`
For `worksRoot != 0`, `_issue` **never consults `WorkRegistry`**: no claimant, no verification, no ownership. An attacker can build a Merkle tree of real verified work IDs, call `grant({worksRoot: root, ...})` (or publish an offer and sell it), and get an `Active` grant token. `isWorkCovered`, `ModelRegistry.declareLicenses`, and `RoyaltyVault.payLicense` all accept it. `contracts/README.md` rule 2 calls this "open", but it makes the entire "verified claim" gate bypassable for the collective path, which README markets as covering 10k works at O(1). **PoC confirmed.**
*Fix:* require collective roots be registered/attested (e.g., a claimant-owned `worksRoot` registry entry with proof-of-consent), or require at least an approver signature/role.

### C2. Reentrancy in `_issue` lets two exclusive grants coexist — `LicenseRegistry.sol:177-184`
`_safeMint(p.holder, tokenId)` is called **before** `_exclusiveGrant[p.workId] = tokenId`. A claimant contract receives `onERC721Received` and calls `grant(exclusive=true)` again while the marker is still empty; both exclusives become `Active`. This violates the core exclusivity invariant the README/contracts README explicitly promise (rule 7). **PoC confirmed.**
*Fix:* write `_exclusiveGrant` (and all status state) before `_safeMint`, or add a `nonReentrant` guard to `_issue`/`grant`.

### C3. `workRegistry` voiding/disputing a work does not invalidate its issued grants — `LicenseRegistry.sol:507-515`
`_isActive` only checks grant status/window and never consults `WorkRegistry`. A grant issued before the work is `Voided` stays `Active`, `isAuthorizedUser` true, `declareLicenses` accepts it, and the vault pays it. DESIGN.md claims "`VOIDED` … flags every manifest referencing it" — unimplemented. `test_acceptanceFailsIfWorkWasVoidedAfterOfferPublished` only covers *accept-after-void*. **PoC confirmed.**
*Fix:* in `_isActive` (or `isAuthorizedUser`/`declareLicenses`/`payLicense`), require `workRegistry.isLicensable(g.workId)` for single-work grants; add cascade/flag for manifests.

### C4. `disputeWork` on an unverified claim + `adjudicate(false)` yields `Verified` with a zero attestation — `WorkRegistry.sol:101-121`
`disputeWork` permits `Claimed`; `adjudicate(..., false)` unconditionally sets `Verified`, leaving `verificationUid == 0`. A claim that was never verifier-attested becomes licensable (through verifier/arbiter error or collusion). **PoC confirmed.**
*Fix:* `adjudicate` to `Verified` must require `verificationUid != 0` (or restore prior status), and `disputeWork` on `Claimed` should only be voidable.

### C5. `VERIFIER_ROLE` can silently overturn an arbiter dispute — `WorkRegistry.sol:84-99`
`verifyWork` accepts `Disputed` status and sets `Verified` without `ARBITER_ROLE`. The test `test_onlyVerifierVerifies_onlyArbiterAdjudicates` never tests this path. **PoC confirmed.**

### C6. `wasValidAt` is wrong for Superseded and Disputed grants — `LicenseRegistry.sol:453-466`
`revokedAt` is never set by `supersede` or `dispute`, and the status early-return only excludes `None`/`Voided`. Result: `wasValidAt(token, farFuture)` returns **true** for a superseded or currently-disputed grant, forever. For an "evidence layer" this is a serious correctness bug. Conversely `Voided` returns false for all time (even pre-void), inconsistent with `Revoked`. **PoC confirmed.**
*Fix:* set `revokedAt` on supersede/void/dispute (or check status), and decide/document a consistent "voided = never valid" semantic.

---

## High

### H1. `RoyaltyVault.payLicense` settles payments against Revoked / Disputed / Voided / expired grants — `RoyaltyVault.sol:62-93`
Only `status == None` is rejected. Paying a **voided** (forged) grant credits the attacker `beneficiary` and counts as `totalPaid`/`totalUnits`; paying a revoked/expired grant also succeeds. It also ignores the grant's `validFrom/validTo` against `periodStart/periodEnd`. **PoC confirmed** for revoked and voided.
*Fix:* require `licenseRegistry.isActive(tokenId)` and that the period lies inside the grant window.

### H2. `payLicense` has no authorization and no report validation — `RoyaltyVault.sol:62`
Any address can pay any token and inflate `totalPaid`, `totalUnits`, `reportCount` for a license; `reportHash` may be zero; `units` may be zero; periods can be in the future or overlap infinitely. There is also no way to correct/reverse a credited payment (no admin, by design — but then bad credits are permanent).
*Fix:* at minimum require `isAuthorizedUser(tokenId, msg.sender)`, non-zero `reportHash`, and sane period bounds.

### H3. Exclusive grants can be rented out via ERC-4907 — `LicenseRegistry.sol:387-401`
`setUser` has no `!g.exclusive` check. An exclusive licensee can grant a third party a `userOf` right, and `isAuthorizedUser` + `declareLicenses` will treat that third party as licensed. Contradicts exclusivity. **PoC confirmed.**

### H4. Exclusivity is bypassable with future-dated grants, and tracking loses references — `LicenseRegistry.sol:139-147, 179-181`
Conflict check uses `_isActive(existing)` — a first exclusive with `validFrom` in the future is not "active", so a second immediate exclusive is allowed and overwrites `_exclusiveGrant[workId]`; when the clock passes `validFrom` both are Active. Also `_clearExclusive` only clears if the map points at the revoked token, so revoking the second leaves the first untracked. **PoC confirmed** for the overlap.

### H5. Offers and grants can be minted already expired / pay for an expired license — `LicenseRegistry.sol:190-208, 249-283`
`createOffer` validates the window only against each other, not against now, and doesn't forbid `licenseValidTo` passing before acceptance. A lab can accept an offer after `licenseValidTo` (with `offerExpiresAt == 0`), pay the full price, and receive an `Active`-status grant that is not `isActive`. **PoC confirmed.**

### H6. `ModelRegistry.update` invalidates coverage but keeps stale license declarations — `ModelRegistry.sol:78-90`
A material manifest change (new model/version) clears `coverageUid` but leaves `_linkedLicenses` intact forever (no unlink function at all). The auditor then attests coverage over a manifest that still declares licenses belonging to the previous model. **PoC confirmed.**

### H7. `ModelRegistry` declarations are permanently stale — `ModelRegistry.sol:102-119`
`declareLicenses` only checks at declaration time and there is no revocation/unlink, so a manifest permanently claims a license that was later revoked/expired/transferred away or whose work was voided. The README documents "auditor's job", but there is no on-chain signal (e.g. `declaredAt`/revalidation) for an auditor to rely on; `linkedLicenses` has no status metadata.

---

## Medium

- **M1. `isWorkCovered` ignores grant status and validity window** — `LicenseRegistry.sol:474-485`. Returns true for revoked/voided/disputed/expired grants. **PoC confirmed.** This is the function third parties would use to verify coverage.
- **M2. `acceptOffer` reentrancy surface via arbitrary ERC-20** — `LicenseRegistry.sol:249-283`. `createOffer` accepts any token; `acceptOffer`'s `nonReentrant` only blocks `acceptOffer` reentry, not `grant`/`setUser`/`createOffer`. Combined with C2, a malicious token contract (chosen by the grantor) gives the grantor arbitrary callback timing during acceptance. Also fee-on-transfer tokens break the "price paid = price recorded" assumption.
- **M3. `setUser` token-approval escalation** — `LicenseRegistry.sol:387-391`: any operator approved via `setApprovalForAll` (common for marketplaces/UI tooling) can rent out the holder's license for free, indefinitely. Approval on a soulbound token otherwise has no value.
- **M4. `userOf` off-by-one vs ERC-4907** — `LicenseRegistry.sol:403-408`: returns the renter when `expires == block.timestamp`, whereas ERC-4907 specifies expiry at `<= block.timestamp`. `isAuthorizedUser` inherits this. **PoC confirmed.**
- **M5. Renter can declare the license in their own manifest** — `ModelRegistry.sol:102-119` + `isAuthorizedUser`. A temporary renter (ERC-4907) can permanently link someone else's token to their own model manifest; the declaration survives rental expiry. **PoC confirmed.**
- **M6. `update` on deactivated manifest allowed; `declareLicenses` on inactive manifest allowed; `attestCoverage` on inactive/empty manifest allowed** — `ModelRegistry.sol:78-135`. Low-effort consistency gap.
- **M7. `clearCoverage` emits `CoverageAttested(id, 0)`** — `ModelRegistry.sol:138-142`: indistinguishable in logs from an attestation to a zero UID; indexers can't tell "cleared" from "attested". Needs a distinct event.
- **M8. `claimantOf(0)` returns `address(0)`** instead of reverting (inconsistent with `UnknownWork`), and `isLicensable` silently returns false for unknown/zero IDs — `WorkRegistry.sol:131-140`. **PoC confirmed.**
- **M9. Zero-address admin accepted** — all constructors pass `admin` to `_grantRole` without a zero check (OZ `AccessControl` accepts `address(0)`). Deploying with `ADMIN_ADDRESS=0x0` permanently locks out role management. **PoC confirmed.** `LicenseRegistry`/`ModelRegistry` constructors also don't validate the registry address.
- **M10. `RoyaltyVault` can permanently trap funds** — no rescue for tokens sent directly, no alternate-withdraw; if a collective `beneficiary` contract can't call `withdraw()`, funds are stuck forever (no admin by design).
- **M11. `LicenseRegistry` `grant()`/`createOffer()` allow `validTo` in the past** → minted `Active` but dead grant; also `supersede` doesn't point to the successor agreement, so "replaced by a new agreement" is unverifiable.
- **M12. Collective exclusive offers are creatable but unacceptably revert** (`createOffer` misses `ExclusiveRequiresWork` that `_issue` enforces) — dead offers that anyone can publish. **PoC confirmed.**
- **M13. `verifyWork` on `Disputed` (C5) overwrites the prior `verificationUid`** with no event history of the old value; re-verify on `Verified` correctly reverts (`InvalidWorkStatus`).

---

## Low / Quality

- **L1. `RoyaltyVault` fee-on-transfer accounting**: credits `amount` rather than received delta.
- **L2. `LicenseRegistry.locked()` on transferable grant** returns false even for revoked grants; EIP-5192 only requires lock semantics for locked tokens, so acceptable, but `supportsInterface(IERC5192)` is unconditionally true.
- **L3. `WorkRegistry.updateMetadata` allowed while `Disputed`/`Verified`**; only blocked when `Voided`. Claimant can rewrite metadata after a dispute is filed.
- **L4. `LicenseRegistry` `_update` transfer check** permits transferring `Active`-status grants that are outside their valid window and whose work was voided — low, but inconsistent with C3.
- **L5. `Deploy.s.sol`**: no zero-address check on `ADMIN_ADDRESS`; no check that `PAYMENT_TOKEN` is a contract; no role handover/renounce step despite log telling user to do it; `MockUSDC` has unrestricted `mint` (only on chain 31337, but chain ID is easy to fake on a custom RPC); `deployments/<chainId>.json` overwritten silently on re-run; no source verification.
- **L6. `Deploy.s.sol` `startBlock = block.number`** taken before broadcast; with `--broadcast` the creation tx lands in a later block, so `startBlock` is off by one or more (minor indexer bug).
- **L7. `crates/cli`**:
  - `unwrap_or(false)` / `unwrap_or("(unknown)")` silently swallow RPC failures and report `active=false` / `holder=(none)` in a security-inspection tool (`main.rs:318-360`). This is the worst CLI flaw.
  - `chain_id` CLI argument is never checked against the RPC's `eth_chainId`; passing the wrong chain reads the wrong deployment silently (`main.rs:270-360`).
  - Duplicated `sol!` struct definitions can drift from Solidity with no test; no code-existence check at addresses; no CLI tests at all.
  - `hash deed <text>` puts license text in shell history/argv.
- **L8. `crates/encoding`**: `Error::InvalidHex` is dead code; `verify_proof` returns a root rather than bool (API smell); `build_merkle_tree` doesn't sort/deduplicate leaves (order-dependent roots, no canonical ordering documented; OZ-compatible proofs still verify); no domain separation between deed/scope/manifest/report hashes (a digest can be interpreted as any of the four types); float formatting caveat documented but unenforced.
- **L9. Rust dependency weight**: `alloy = "2"` meta-crate in the CLI pulls the full stack (~10–15 min cold build, per README); could use `alloy-provider`/`alloy-contract`/`alloy-primitives` only.
- **L10. Test suite gaps (major)**: no tests for `voidGrant`, `clearCoverage`, `deactivate`, `supersede` invalidity, work void after grant, `payLicense` on inactive grants, reentrancy, collective-grant forgery, `isWorkCovered` status, expiry edge cases, deploy script, or CLI. `Base.t.sol` sets `auditor = verifier` and grants verifier `DISPUTER_ROLE`, masking role-separation bugs. One trivial fuzz test; no invariant testing. `test_hasNoProtocolFeeAndNoAdminFunctions` is vacuous. `vm.warp`/`block.timestamp` reuse triggers forge lint warnings.
- **L11. Docs inconsistency**: README "no owner privileges over issued works, grants or money" is materially overstated — `ARBITER_ROLE` can void any grant, `DISPUTER_ROLE` can disable any grant, `DEFAULT_ADMIN_ROLE` can reassign all roles, `VERIFIER_ROLE` can re-verify disputes (C5), `AUDITOR_ROLE` controls coverage. DESIGN.md says registries are "upgradeable via proxy" (shipped contracts are non-upgradeable) and describes cascade/flagging behavior not implemented (C3, M6).
- **L12. 22 `forge lint` warnings** left in the build (reentrancy-events at `LicenseRegistry.sol:179,182,281`; unsafe uint64 casts; `calls-loop`/`require-revert-in-loop` in `ModelRegistry.declareLicenses`; one `view`→`pure` in `Base.t.sol`). CI is absent; no `[lint]` config to deny warnings.
- **L13. Repo hygiene**: no CI workflow, no `.env.example`, no deployment verification script, no coverage or gas report, no audit config. `deployments/` and `out/`/`cache/` correctly gitignored.

---

## Summary table

| ID | Severity | Area | Confirmed by PoC |
|---|---|---|---|
| C1 | Critical | Collective grant forgery (unanchored Merkle root) | ✅ |
| C2 | Critical | Reentrancy → two exclusive grants | ✅ |
| C3 | Critical | Work voided after grant leaves grant active | ✅ |
| C4 | Critical | Unverified claim adjudicated to Verified | ✅ |
| C5 | Critical | Verifier overturns arbiter dispute | ✅ |
| C6 | Critical | `wasValidAt` true forever for Superseded/Disputed | ✅ |
| H1 | High | Vault settles voided/revoked/expired grants | ✅ |
| H2 | High | Vault payment unauthenticated / report unchecked | code |
| H3 | High | Exclusive grant can be rented (ERC-4907) | ✅ |
| H4 | High | Future-dated exclusive overlap / marker drift | ✅ |
| H5 | High | Accept offer after license window → expired grant | ✅ |
| H6 | High | Manifest update keeps stale license links | ✅ |
| H7 | High | Stale declarations with no unlink/revalidation | code |
| M1–M13 | Medium | Coverage status, approval/rental escalation, CLI/RPC trust, zero-admin, events, etc. | ✅ / code |
| L1–L13 | Low | Accounting, deploy script, CLI error handling, test/CI/doc gaps | code |

**Bottom line:** the architecture is coherent and the code is clean and readable, but it is not ready for any real deployment. C1–C4 are exploitable by ordinary external actors or a single mis-scoped role; C1 in particular defeats the protocol's core "only verified works are licensable" claim. The test suite's 47/47 green is misleading because it tests the happy path and omits every one of these paths. Fix C1–C6 and H1–H5 first, then add invariant/fuzz tests for the state machine and a CI gate on `forge lint`.
