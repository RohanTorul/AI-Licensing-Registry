# Merge Review — Fixes for Follow-up Audit (R1–R17), branch `audit-fix-2026-12-16`

**Question:** are the R1–R17 fixes ready to merge to `master`?
**Answer:** **Not yet.** All 17 items have been addressed and every automated gate is green,
but the R2 fix introduced a historical-correctness / arrears-settlement regression, and the
R3/R3-renter changes leave two settlement holes. Fix the four items below (S1–S4) and the
branch is ready.

**Verified locally (HEAD `283dfdd`):**
- 109/109 Foundry tests pass (10 suites, 5 invariants × 64 runs).
- `forge fmt --check`, `forge build --sizes -D warnings`, `forge lint -D warnings` clean.
- `cargo fmt`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace` (5+16) pass.
- `verify_sources.py 31337 --dry-run` prints 4 valid `forge verify-contract` commands (exit 0).
- Sizes: LicenseRegistry 20,020 B runtime (4,556 B margin); others comfortable.
- `foundry.toml deny = "warnings"` is effective (verified via `forge config` and `-D warnings` flag).

---

## R1–R17: all addressed

| Item | Fix | Verdict |
|---|---|---|
| R1 self-beneficiary accept | `acceptOffer` skips transfer when `msg.sender == o.beneficiary` | OK (minor: `OfferAccepted` still logs `price` for a no-op) |
| R2 `wasValidAt` work lifecycle | `verifiedAt`/`terminatedAt` on work/root + `wasVerifiedAt`/`wasWorksRootVerifiedAt` | **BROKEN — see S1** |
| R3 vault arrears | period-in-window + revokedAt/periodStart + `wasLicensedAt(periodStart)` + `wasAuthorizedUserFor` | Partially — **see S2, S3** |
| R4 attestation rotation | `updateWorkAttestation` / `updateWorksRootAttestation` (VERIFIER, Verified only, non-zero, event) | OK |
| R5 EIP-5192 permanence | `locked() = !transferable`, no dynamic toggling; docs updated | OK (defensible reading of 5192) |
| R6 supersede successor | requires live, same grantor, same work/root | OK |
| R7 `isDeclarationLive` | rejects inactive manifest | OK |
| R8 event order | `_safeMint` then `Locked`/`GrantIssued`; `claimWork` mints then `WorkClaimed` | OK (see S5) |
| R9 docs | recovery path documented | OK |
| R10 declaration cap | `MAX_DECLARED_LICENSES = 64` checked before loop | OK (minor error precedence S6) |
| R11 solc warnings | cleaned; `deny = "warnings"` + CI `-D warnings` | OK |
| R12 domain separation test | byte-identical payloads across domains | OK |
| R13 invariants | roots/offers/rentals/vault/manifests + 3 new invariants, idempotent `verifyAll` | OK |
| R14 handover != deployer | `require` in `_loadConfig` | OK |
| R15 ABI drift test | panics when `out/` absent unless `SKIP_ABI_DRIFT_CHECK` | OK |
| R16 `canonical_value` | now private, only validating path is public | OK |
| R17 verify_sources CI | `--dry-run` smoke test in CI, verified locally | OK |

---

## Merge-blocking findings

### S1 — High: reinstatement erases the previously valid historical period (R2) and blocks arrears settlement
`contracts/WorkRegistry.sol` `wasVerifiedAt` / `adjudicate(...false)`:
`adjudicate` resets `verifiedAt = Time.nowTs()` and `terminatedAt = 0`. `wasVerifiedAt(ts)`
only models **one** interval `[verifiedAt, terminatedAt)`. So for a work verified at `T0`,
disputed at `T1`, reinstated at `T2`:

- `wasVerifiedAt(T0+5)` → **false** after reinstatement, although it returned true before.
- `LicenseRegistry.wasValidAt(grant, T0+5)` → **false** (a past timestamp's answer changed
  because of a later event — history is rewritten).
- `RoyaltyVault.payLicense(grant, period=[T0+1, T0+5])` after reinstatement → reverts
  `SourceNotVerifiedAtPeriod`, so legitimate pre-dispute usage can no longer be settled.

The new test `test_wasValidAtRespectsWorkDisputeAndVoid` asserts this wrong behaviour
(`assertFalse(wasValidAt(tokenId, verifiedAt + 5))` after reinstatement), so the suite locks
it in. Reproduced with a throw-away test (all three effects).
**Why it blocks:** the protocol's core promise is append-only historical evidence
(`wasValidAt`) and metered arrears settlement; a later reinstatement must not make a genuinely
verified period unprovable/unpayable.
**Fix:** preserve prior verified intervals (e.g., mapping/array of `(verifiedAt, terminatedAt)`
pairs, or at minimum a `firstVerifiedAt` + gap list; check `ts` against the intervals).
Simplest robust option: store per-work/root intervals `Interval[]` (push on verify/reinstate,
set end on dispute/void) and make `wasVerifiedAt(ts)` scan them (bounded by dispute count,
or keep `firstVerifiedAt`/`lastVerifiedAt` + intervals). Add tests: `wasValidAt(T0+5)` and
in-arrears `payLicense([T0+1,T0+5])` must succeed **after** a dispute+reinstatement, while
timestamps in `[T1, T2)` must be false. `payLicense` should check the source was verified
over the **whole** period, not just `periodStart`.

### S2 — Medium: a period straddling revocation / void is still accepted (R3)
`contracts/RoyaltyVault.sol:98-112`. The checks are `revokedAt <= periodStart` and
`wasLicensedAt(tokenId, periodStart)`. A period `[T1, T2]` with
`periodStart < revokedAt < periodEnd` (or `< work/root terminatedAt`) is **accepted**, so a
licensee can include post-revocation / post-void usage in one report and settle it. Reproduced
for both grant revocation and work void.
**Fix:** require the whole period to be licensed/authorized:
- `g.revokedAt == 0 || periodEnd <= g.revokedAt` (or `<` depending on inclusive validTo; the
  contract treats `periodEnd` as exclusive end);
- `wasLicensedAt` must hold across `[periodStart, periodEnd)` — at minimum check both
  `periodStart` and `periodEnd - 1` with the interval-aware `wasVerifiedAt` from S1;
- same for rental: `wasAuthorizedUserFor` already requires `periodStart >= since &&
  periodEnd <= expires` (good).
Add tests for straddling periods (revoked, disputed, superseded, work-voided, root-voided).

### S3 — Medium: renters lose arrears rights when the grant is revoked/disputed or re-rented
`_clearUser` deletes `_users`/`_userSince`/`_userExpires` on `revoke`, `dispute`, `void`,
`supersede`, `transfer`; `setUser` overwrites the single record on a new rental. So a renter
who actually used the license during the rental cannot use `payLicense` in arrears after the
grant is revoked/disputed/voided (or after a subsequent renter is set). Reproduced:
`NotAuthorizedPayer` after revoke, even for a period fully inside the rental.
**Why it matters:** the entire point of R3 was arrears settlement after termination; renters
are the typical licensee for ERC-4907 and the current fix only works if the rental simply
expires without termination. Owner side works (current holder can always settle), renter
side silently breaks.
**Fix:** keep the last rental record for arrears purposes even when clearing active rental
rights (e.g., separate `_lastRental[tokenId] = {user, since, expires}` that `_clearUser`
does not touch, or store rental history), and authorize `wasAuthorizedUserFor` from that
record. If multi-renter history is needed, a small array capped/recorded per token. Add
tests: renter settles pre-revocation period after `revoke`/`dispute`/`voidGrant`.

---

## Minor / non-blocking

- **S4 (doc):** README / `contracts/README.md` still say "97 Foundry tests"; actual is **109**.
- **S5 (low):** `WorkRegistry.claimWork` is not `nonReentrant` and now emits `WorkClaimed`
  *after* the `_safeMint` callback (lint suppressed). A reentrant claimant yields log order
  `Transfer(outer), Transfer(inner), WorkClaimed(inner), WorkClaimed(outer)`. No state
  corruption; consider a simple guard or keeping the event before the callback for `claimWork`
  (receiver hook can only add claims).
- **S6 (low):** `ModelRegistry.declareLicenses` checks the cap on
  `existing + input.length` *before* duplicate detection, so at the cap a duplicate declaration
  reverts `TooManyDeclaredLicenses` instead of `AlreadyDeclared`. Check cap after dedupe or
  reorder.
- **S7 (low):** `LicenseRegistry.setUser` resets `_userSince = now` when extending the same
  renter, shortening the renters arrears window to the extension time.
- **S8 (low):** `wasAuthorizedUserFor` treats the **current holder** as authorized for any
  period in the grant window (including periods before they acquired the token); a former
  holder/renter after transfer cannot settle. Document or store ownership history if
  historical payer attribution matters.
- **S9 (low):** `OfferAccepted` emits `price` even when acceptor == beneficiary and no token
  moved (R1 self-payment path). Indexers may misread; consider noting or emitting 0? (keep
  price for terms, but document).
- **S10 (doc):** `SECURITY.md` lists only the original C/H/M/L audit; it doesn't reference
  this R1–R17 follow-up (`AUDIT-FOLLOWUP.md` exists on the branch but README/SECURITY don't
  link it; `AUDIT-FOLLOWUP.md` itself still says "tree clean" historically — fine as a record).

## Bottom line

Gates and 34 of the 38 fix points are clean. **Do not merge until S1–S3 are fixed** (S1 is
the important one: it turns `wasValidAt` into an unstable oracle and blocks legitimate
in-arrears payments after any dispute/reinstatement; it also has a test asserting the wrong
answer). S2 and S3 are straightforward boundary/retention fixes. Everything else is polish.
