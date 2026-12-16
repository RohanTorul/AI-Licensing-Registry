# Follow-up Audit — Audit-Fix Branch (`audit-fix-2026-12-16`)

**Question asked:** audit the fixes that were made in response to `AUDIT.md`.
**Method:** read the full `master..HEAD` diff (95 commits, 32 files), re-read every contract,
Rust crate, script, test and doc; ran `forge build --sizes`, `forge fmt --check`,
`forge lint -D warnings`, `forge test`, `cargo fmt --check`, `cargo clippy -D warnings`,
`cargo test --workspace`; ran anvil + `Deploy.s.sol` end-to-end; and wrote 8 throw-away
regression/exploit tests to confirm the residual issues below (tree left clean, PoC file deleted).

**CI-equivalent results:** all green.
- 97/97 Foundry tests pass (10 suites, incl. 2 invariants × 64 runs, fuzz).
- `forge fmt --check`, `forge lint -D warnings` clean (0 lint warnings).
- `forge build --sizes`: LicenseRegistry 18,681 B runtime (5,895 B margin under EIP-170),
  all others comfortably below limit.
- `cargo fmt`, `cargo clippy --all-targets -- -D warnings`, `cargo test --workspace` (16
  encoding + 5 CLI, including real ABI-drift check against `out/`) pass.
- `anvil` + `ALLOW_MOCK_USDC=true forge script Deploy.s.sol --broadcast` works; writes a
  correct `deployments/31337.json` (`startBlock: 1`, checksummed `paymentToken`); the CI grep
  matches.
- Two solc warnings remain (both in tests, see R11).

---

## 1. Verification of the original findings

All 39 findings from `AUDIT.md` have a substantive fix and (almost all) targeted tests.

| Finding | Status | Notes / residual |
|---|---|---|
| C1 collective grants unanchored | **Fixed** | `WorkRegistry.registerWorksRoot` + verifier attestation + owner check in `_issue`/`createOffer`; tests `test_collectiveGrantRejectsUnregisteredOrUnverifiedRoot`, `test_verifiedRootCanOnlyBeUsedByItsOwner` |
| C2 exclusive reentrancy | **Fixed** | state written before `_safeMint`, `nonReentrant` on all mutators, `ExclusiveReentrancy.t.sol` |
| C3 work void doesn't kill grants | **Fixed (live views)** | `_isActive` checks `isLicensable`/`isWorksRootLicensable`; but **historical `wasValidAt` still wrong** (R2) |
| C4 unverified claim adjudicated to Verified | **Fixed** | `adjudicate` requires `verificationUid != 0`; test `test_unverifiedClaimCannotBeReinstated` |
| C5 verifier overturns dispute | **Fixed** | `verifyWork` only from `Claimed`; test `test_verifierCannotOverturnDispute` |
| C6 `wasValidAt` on Superseded/Disputed | **Fixed (grant-level)** | `revokedAt` set on supersede/dispute; reinstatement resets it. Work-level dispute/void residual (R2) |
| H1 vault settles inactive grants | **Fixed** | `isActive` + period-in-window check; tests `test_rejectsInactiveGrants`, `test_periodMustLieInsideGrantWindow`. Introduces design regression (R3) |
| H2 vault auth/report validation | **Fixed** | holder/renter only, non-zero amount/units/reportHash, no future periods; tests |
| H3 exclusive grant rentable | **Fixed** | `setUser` reverts `ExclusiveNotRentable`; test |
| H4 future-dated exclusive / marker drift | **Fixed** | `_isLive` ignores `validFrom`; `_clearExclusive` guarded; reinstatement conflict check; 3 tests |
| H5 expired window minted/accepted | **Fixed** | `_issue` and `createOffer` reject expired; accept-after-expiry reverts atomically (test) |
| H6 manifest update keeps stale links | **Fixed** | `update` clears declarations + coverage; test |
| H7 declarations never unlinked/revalidated | **Fixed** | `unlinkLicense`, `isDeclarationLive`, `isCoverageValid`, `attestCoverage` revalidation; residual minor (R7) |
| M1 `isWorkCovered` ignores status | **Fixed** | `_isActive` gate; tests |
| M2 acceptOffer token safety | **Fixed** | `nonReentrant` + received-amount delta; `AcceptOfferTokenSafety.t.sol`. **New edge-case regression (R1)** |
| M3 setUser approval escalation | **Fixed** | owner-only; tests |
| M4 `userOf` off-by-one | **Fixed** | `expires > now`; test |
| M5 renter declarations | **Fixed dynamically** | attestation/coverage revalidate; test. Link remains stored until unlink (documented) |
| M6 inactive manifest mutations | **Fixed** | `update`/`declare`/`unlink`/`attest` require active; tests |
| M7 distinct coverage-cleared event | **Fixed** | `CoverageCleared`; test |
| M8 unknown work views | **Fixed** | `claimantOf`/`isLicensable` revert `UnknownWork`; test |
| M9 zero admin/registry | **Fixed** | all constructors revert; tests |
| M10 vault withdrawTo | **Fixed** | `withdrawTo`; test |
| M11 supersede successor | **Fixed (mostly)** | successor exists + same grantor; **inactive successor allowed (R6)** |
| M12 collective exclusive offer | **Fixed** | rejected in `createOffer`; test |
| M13 verify overwrite | **Fixed** | `verifyWork` only from `Claimed`; tests. **No rotation path (R4)** |
| L1 fee-on-transfer accounting | **Fixed** | vault + acceptOffer use received delta; tests |
| L2 `locked` semantics | **Changed** | now `!(transferable && _isActive)`. Documentation/tests updated, but see R5 (events) |
| L3 metadata edits | **Fixed** | only while `Claimed`; test |
| L4 transfer liveness | **Fixed** | transfer requires active status & live window/work; test |
| L5 deploy hardening | **Fixed** | zero admin, token code check, mock opt-in, no overwrite, handover env; smoke-tested |
| L6 startBlock | **Fixed** | `getBlockNumber() + 1`; verified 1 on fresh anvil |
| L7 CLI robustness | **Fixed** | chain-id check, code check, errors propagated, `--file`, 5 tests + ABI drift |
| L8 encoding hardening | **Fixed** | domain prefixes v1, duplicate rejection, sorting, float rejection, `verify_proof(leaf, proof, root)`; one weak test (R12), one unvalidated pub fn (R17) |
| L9 rust deps | **Fixed** | alloy sub-crates only |
| L10 tests/roles | **Fixed** | 97 tests, separate role addresses (`disputer`, `auditor`), `voidGrant`/`clearCoverage`/`deactivate`/deploy/CLI tests. Invariant scope still narrow (R13) |
| L11 docs | **Fixed** | README/contracts README/SECURITY/DESIGN reconciled |
| L12 lint/CI | **Mostly** | 0 forge-lint warnings, CI workflow; **2 solc warnings remain (R11)** |
| L13 hygiene | **Fixed** | `.env.example`, `.gitattributes`, `.gitignore`, `verify_sources.py` |

---

## 2. Defects introduced or missed by the fixes

### R1 — Medium: `acceptOffer` always reverts when the acceptor is the beneficiary
`contracts/LicenseRegistry.sol:271-276` (received-amount delta check).
`before = balanceOf(beneficiary); safeTransferFrom(msg.sender, beneficiary, price); received =
balanceOf(beneficiary) - before`. When `msg.sender == o.beneficiary` (artist accepting own
offer, treasury/lab accepting an offer where it is the designated beneficiary), the transfer
is to self, so `received == 0` and the call reverts `PriceTransferMismatch(price, 0)`. Paid
offers can never be accepted by their own beneficiary. **Reproduced.**
*Fix:* if `msg.sender == o.beneficiary`, skip the delta check (transfer to self is a no-op);
otherwise keep it. Add a test.

### R2 — Medium: `wasValidAt` still ignores work/root dispute and void (C3/C6 residual)
`contracts/LicenseRegistry.sol:447-470`. `_isActive` now correctly returns false when the
underlying work/root is disputed or voided, but the grant row is untouched (`status` stays
`Active`, `revokedAt` stays 0), so `wasValidAt(tokenId, now)` — and even `now + 1e9` — returns
**true** for a grant whose work was voided, and returns true throughout a work dispute. In the
same state `isActive`, `isAuthorizedUser` and `isWorkCovered` all return false. Inconsistent
evidence layer. **Reproduced (both void-after-grant and during-dispute).**
*Fix:* record termination time on the work/root (e.g., `voidedAt`/`disputedAt` in
`WorkRegistry`) and check it in `wasValidAt`; or at minimum fail `wasValidAt` for timestamps
after the work/root stopped being `Verified` using a stored timestamp. Add tests.

### R3 — Medium (design regression): the vault cannot settle in arrears
`contracts/RoyaltyVault.sol:84-96`. Requiring `licenseRegistry.isActive(tokenId)` plus
`periodEnd <= validTo` means:
1. A license window `[T1, T2]` can only be paid while `now <= T2`; a report wholly inside
   `[T1, T2]` submitted after `T2` (normal invoicing lag) reverts `LicenseNotActive`.
2. A revoked/disputed grant can never settle usage accrued before termination.
3. An ERC-4907 renter cannot pay after the rental expires even for usage during the rental.
All three **reproduced**. The literal H1 fix is safe against forged/voided grants but breaks
metered settlement timing and can be used by a licensee to withhold payment until expiry.
*Fix:* allow settlement when the **period** is inside `[validFrom, validTo]` and the grant is
not `None`/`Voided` (and was not superseded before `periodStart`); optionally require the
payer was authorized at the time or is the current owner; for renters, require the rental
covered the period. Keep rejecting grants whose work was already void at period start.

### R4 — Medium: a Verified claim's attestation UID can never be rotated or corrected
`contracts/WorkRegistry.sol:84-99` (`verifyWork` requires `Claimed`) and
`adjudicate(..., false)` keeps the existing `verificationUid`. Once a claim (or works root) is
`Verified`, there is no path to set a new `verificationUid` — a revoked/re-issued EAS
attestation leaves a permanently stale pointer; a typo in the UID is unfixable except by
creating a new workId (losing grants/offers continuity). Same for `verifyWorksRoot`.
*Fix:* add a verifier-only `updateAttestation(workId, newUid)` allowed on `Verified` (does
not change status), with an event; or accept a new UID in reinstatement. Add tests.

### R5 — Low/Medium: EIP-5192 event/interface inconsistency from the new `locked()` semantics
`contracts/LicenseRegistry.sol:379-387`. `locked()` now flips dynamically
(`transferable && _isActive`), so a transferable grant reports `locked=true` when its window
is future/expired, when revoked/disputed, or when its work is disputed, and `locked=false`
again after reinstatement or window start. But `Locked` is only emitted at mint for
non-transferable grants, and `Unlocked` is never emitted anywhere (only declared in
`IERC5192`). Indexers/marketplaces tracking lock events will diverge from `locked()`.
Also `supportsInterface(IERC5192)` is always true. **Confirmed by inspection/grep.**
*Fix:* either (a) emit `Locked`/`Unlocked` on every transition, or (b) keep `locked()`
strictly for permanent soulbound tokens (`!transferable`) as EIP-5192 intends and expose
liveness separately (`isActive` already exists). Option (b) matches EIP-5192's permanence
assumption better. Update tests/README accordingly.

### R6 — Low: `supersede` accepts an inactive or unrelated successor
`contracts/LicenseRegistry.sol:322-345` checks only that the successor exists and has the
same grantor. A revoked, voided, expired, superseded, or different-work grant is accepted as
"the replacement agreement". **Reproduced with a revoked successor.**
*Fix:* require successor `status == Active` (or at least not Revoked/Voided/Superseded and
same workId/worksRoot).

### R7 — Low: `ModelRegistry.isDeclarationLive` ignores inactive manifests
`contracts/ModelRegistry.sol:164-168`. Returns true on a deactivated manifest if the token is
linked and live, while `isCoverageValid` checks `m.active`. **Reproduced.**
*Fix:* `if (!m.active) return false;`.

### R8 — Low: event ordering changed in `_issue`/`claimWork`
`LicenseRegistry.sol:186-196` and `WorkRegistry.sol:64-74` now emit business events
(`Locked`, `GrantIssued`, `WorkClaimed`) **before** ERC-721 `Transfer` (mint). Reverts roll
back events, so no integrity issue, but indexers that order by log index may be surprised.
Minor; note in docs or move `_safeMint` before emits where safe (C2 requires state before
`_safeMint`, not events; events can still come after `_safeMint` if reentrancy to mutators is
blocked by `nonReentrant` — `WorkRegistry.claimWork` is not guarded though).

### R9 — Low: `WorkRegistry` has no recovery for a mistaken dispute of an unverified claim
A `Claimed` claim that a verifier disputes can only be voided (adjudicate-to-Verified
requires an attestation), never returned to `Claimed`; the artist must re-claim (new id).
Acceptable workflow cost, but undocumented in contracts/README.

### R10 — Low: unbounded loops over declared licenses
`ModelRegistry.attestCoverage`, `isCoverageValid`, `_clearLicenses` perform an external call
(or storage op) per declared token. A manifest with a very large declared set can exceed
block gas for `attestCoverage`/`update` and RPC gas for views. Operator-controlled, so
self-griefing only; consider a cap or pagination.

### R11 — Low: 2 solc warnings remain (L12 not fully closed)
- `test/Base.t.sol:141` `_offerParams()` can be `pure` (pre-existing, was reported in the
  original audit).
- `test/LicenseRegistry.t.sol:538` unused local `workId`.
CI runs `forge lint -D warnings` but not solc warnings as errors (`--deny-warnings` not set
for solc). Fix the two lines and consider denying compiler warnings in CI.

### R12 — Low: `hash_domains_are_separated` test does not prove domain separation
`crates/encoding/src/lib.rs` test: `deed_hash("same-payload")` hashes the raw bytes
`same-payload`, while `scope_hash(&json!("same-payload"))` hashes canonical JSON
`"same-payload"` **including quotes**. The payloads already differ, so the test would pass
even without the prefixes. Compare `deed_hash("\"same-payload\"")` against
`scope_hash(&json!("same-payload"))` (identical payload bytes) instead. The prefixes
themselves are correctly non-overlapping.

### R13 — Low: invariant suite covers only one slice of the state machine
`test/Invariants.t.sol` exercises only single-work grants/revoke/dispute/adjudicate/void/
time; no collective roots, offers, ERC-4907 renters, vault, or ModelRegistry. `verifyAll` in
the handler always reverts once verified (254/254 reverts in the run) wasting fuzz actions.
`_countsAsLiveExclusive` ignores `validFrom` and work licensability (strictly stronger, so
safe). Consider adding handlers for roots/offers/rentals and skipping no-op actions.

### R14 — Low: deploy `RENOUNCE_ADMIN` can renounce a just-granted handover role
If any of `VERIFIER_ADDRESS`/`ARBITER_ADDRESS`/`DISPUTER_ADDRESS`/`AUDITOR_ADDRESS` equals
the deployer, `_grantHandoverRoles` grants to self and `_renounceAllBootstrapRoles`
immediately renounces it, leaving that role unheld. Add `require(cfg.X != deployer)` when
handover is used. (Not exploitable, operational footgun.)

### R15 — Low: CLI ABI-drift test silently passes when `out/` is absent
`crates/cli/src/main.rs` `sol_structs_match_compiled_artifacts`: prints a skip message and
returns OK if `out/` is missing. Combined with `cargo test` outside CI (no prior
`forge build`), drift can go unnoticed. Prefer failing unless an explicit skip env is set.

### R16 — Low: `canonical_value` is public and bypasses float validation
`crates/encoding/src/lib.rs`: `canonical_json` runs `validate_integers`, but the public
`canonical_value` does not. A Rust consumer calling it directly can still emit floats
(and cross-language mismatch). Make it private or have it validate.

### R17 — Low: `verify_sources.py` is untested and shell-adjacent
It shells out to `cast`/`forge` and is not exercised by CI (no `--dry-run` job). One
`--dry-run` step in CI would catch command/argument drift cheaply.

---

## 3. Bottom line

The remediation is thorough and materially raises the bar: every original Critical/High
finding is addressed in code and tests, the tests/lint/fmt/size gates are real, and the
deploy/verify/CLI tooling is now operable. The remaining issues are narrower than the
original set: **R1 (self-beneficiary accept reverts)**, **R2 (`wasValidAt` vs work-level
void/dispute)**, **R3 (vault cannot settle in arrears)**, and **R4 (no attestation rotation)**
are the four I would fix before calling the branch audit-complete; R5–R17 are polish /
test-hardening. No funds-movement or external-actor Critical/High regression was found in the
fix diff itself.
