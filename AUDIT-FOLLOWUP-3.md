# Final Audit — Fixes for S1–S10 on `audit-fix-2026-12-16`

**Question:** are the S1–S10 fixes ready to merge to `master`?
**Verdict: Yes — mergeable.** All merge-blocking findings from the previous review are
fixed in code and tests, and every gate is green. One semantic inconsistency remains
(non-security, documented conflict — see G1) plus two doc nits; fix or accept as follow-up.

**Verified on HEAD `6a487a2`:**
- **121/121** Foundry tests pass (10 suites, fuzz, 5 invariants × 64 runs).
- `forge fmt --check`, `forge build --sizes -D warnings`, `forge lint -D warnings` all clean.
- `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`,
  `cargo test --workspace` (5 CLI + 16 encoding) pass.
- Sizes: LicenseRegistry **21,773 B** runtime (2,803 B margin under EIP-170), WorkRegistry
  12,654 B, ModelRegistry 6,762 B, RoyaltyVault 3,916 B.

---

## Previous blockers — all fixed

### S1 (work/root history) — Fixed
`WorkRegistry` now stores append-only `TimeInterval[]` (`_workIntervals`, `_rootIntervals`).
- `verifyWork`/`verifyWorksRoot` push `[now, 0)`; `disputeWork`/`adjudicate(void)` close the
  open interval at the dispute timestamp; `adjudicate(false)` pushes a new open interval.
- `wasVerifiedAt` / `wasVerifiedThroughout` (and root equivalents) scan intervals backwards;
  a past timestamp's answer is stable across later disputes/reinstatements/voids.
- `wasValidAt` uses `wasVerifiedAt`, and `payLicense` uses the new
  `LicenseRegistry.wasLicensedThroughout(tokenId, periodStart, periodEnd)` so the **whole**
  period must be covered by one verified interval.
- Verified: the previously wrong test assertion was corrected
  (`test_wasValidAtRespectsWorkDisputeAndVoid` now asserts pre-dispute history true and the
  dispute gap false after reinstatement); `test_reinstatementPreservesArrearsAndHistory`
  settles pre-dispute usage in arrears and rejects gap usage.

### S2 (straddling periods) — Fixed
`RoyaltyVault.payLicense` now rejects `g.revokedAt != 0 && periodEnd > g.revokedAt` (period
ending exactly at revocation allowed; half-open boundary correct), and requires
`wasLicensedThroughout` over the whole period. Tests cover revoke, dispute, supersede, work
void and root void, including the exact-boundary acceptance cases.

### S3 (rental arrears) — Fixed
`LicenseRegistry` now keeps append-only `_rentalIntervals[token][renter]`.
- `setUser` pushes a new interval; switching renter closes the old interval at `now`;
  extending the same still-active renter updates only the last interval's end (start
  preserved — S7); clearing via `_clearUser` closes the interval instead of erasing history.
- `wasAuthorizedUserFor` checks owner intervals (S8) or rental intervals covering the whole
  period.
- Tests cover renter arrears after revoke, dispute, transfer, work void, re-rent, and that
  voided grants reject all settlement.

### S5–S8, S4, S9, S10 — Fixed
- **S5:** `WorkRegistry` inherits `ReentrancyGuard`; every mutator is `nonReentrant`
  (verified by grep of all state-changing functions). `test_claimWorkRejectsReentrantClaim`
  blocks reentrant claims and confirms no log interleaving.
- **S6:** cap check moved after duplicate/holder checks; test confirms duplicate at cap →
  `AlreadyDeclared`, new 65th → `TooManyDeclaredLicenses`. Loop is bounded (≤ cap+1 iterations).
- **S7:** `test_extendingSameRenterKeepsOriginalStart` locks in preserved rental start.
- **S8:** `_ownerIntervals` recorded on mint/transfer; `test_historicalOwnerAuthorization`
  verifies new holder cannot settle pre-acquisition and former holder can settle pre-transfer.
- **S4/S9/S10:** stale numeric test counts removed; `OfferAccepted.price` self-payment
  no-op documented; README/SECURITY link all three audits.

### New logic reviewed — no defect found
- `_coversInstant` / `_coversRange` / `_coversHistory`: latest-interval-with-`start <= ts`
  lookup is correct for non-overlapping, start-ordered intervals; boundary handling
  (`ts < end`, `periodEnd <= end`) is correct for half-open ranges; gaps and pre-first-start
  timestamps return false.
- `_update`: owner intervals written on mint and on transfer (after liveness checks, revert
  unwinds), closed for the sender; mint path does not require liveness.
- `_clearUser`: closes rental at `now` then deletes active fields; history retained.
- `setUser`: zero-user clear, switch-renter close, expired re-rent new interval, and extend
  paths are all consistent; `_users/_userSince/_userExpires` stay coherent.
- `payLicense`: order of window → revokedAt → payer history → source history is sound; a
  period ending at or before every termination/revocation boundary is accepted, anything
  straddling or after is rejected.
- Invariants extended to roots/offers/rentals/vault/manifests pass 64 runs.

---

## Non-blocking residuals

### G1 — Low/Medium semantic inconsistency: grant-level dispute gap is still erased on reinstatement
Work/root disagreements now keep append-only gap history, but a **grant** disputed and then
reinstated still has its single `revokedAt` reset to 0 by `adjudicate(tokenId, false)`:
- `wasValidAt(token, ts)` for `ts` inside the grant dispute returns **false while disputed**
  and **true after reinstatement** (the same past timestamp's answer changes).
- `RoyaltyVault.payLicense` for a period fully inside the grant dispute gap reverts
  `LicenseNotActive` while disputed, but succeeds after reinstatement.
Confirmed with a throw-away test (`reproduced`). This contradicts the new README/contracts
README claim that "`wasValidAt`/`wasVerifiedAt` answers for a past timestamp never change
after later disputes or reinstatements" (true for work/root disputes, not grant disputes).
The function doc explicitly says a reinstated grant is valid for the whole window — so this
is a deliberate policy choice, but it is inconsistent with the work/root policy and with the
new docs.
*Recommendation:* either track grant active intervals the same way (cleanest, but adds
storage/gas and LicenseRegistry has only 2.8 KB runtime margin — consider a small external
library or tighter storage), or explicitly document the asymmetry ("grant disputes are
procedural suspensions that are expunged on reinstatement; work/root disputes record a
verified gap") and soften the README claim. Not a funds-loss or privilege issue.

### Doc nits
- `SECURITY.md` table calls R1–R17 "(vanity / follow-up findings)" — "vanity" looks like a
  stray word; also it still lists `forge build --sizes` while CI now runs
  `forge build --sizes -D warnings`.
- `contracts/README.md` says "wasVerifiedAt/wasValidAt answers never change after later
  disputes or reinstatements" — same overstatement as G1 for grant disputes.
- `LicenseRegistry.rentalOf` doc says raw rental record is retained after expiry, but
  `_clearUser` deletes the active record on revoke/dispute/transfer (history now lives in
  `_rentalIntervals`); consider documenting `wasAuthorizedUserFor` as the arrears oracle.

### Operational watch
- LicenseRegistry runtime is 21,773 B (margin 2,803 B). Future features (e.g. grant interval
  history for G1) may need a library, packing, or splitting; keep `forge build --sizes` in CI.

## Bottom line
S1–S3 (the blockers) are properly fixed with correct tests; S4–S10 are done; no new
security/correctness defect found in the new interval, owner-history, rental-history,
reentrancy or cap code. **Merge is okay.** Resolve G1 either by code (grant interval history)
or by correcting the documentation claim before or right after the merge.
