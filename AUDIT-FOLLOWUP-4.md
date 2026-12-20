# Full Codebase Audit — Follow-up 4

> **Post-audit status note:** This file is preserved as the audit snapshot taken
> before the fixes. Actionable findings F-01–F-08 and most C-items were then fixed
> in commit `ea92726` with regression tests (`test/AuditFollowup4.t.sol`); the
> current fixed/partial/residual status of every item is tracked in
> [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md), and baseline gates are
> now 131 Foundry + 55 Rust tests. Residual design/trust risks (C-01/C-02, F-07,
> C-12, C-15, C-22, C-23, etc.) remain open; this is not an independent audit.

**Scope:** every source file in the repository — Solidity contracts (`contracts/`), Foundry tests
(`test/`), deployment tooling (`script/`), the Rust workspace (`crates/encoding`, `crates/cli`,
including `setup.rs` and the TUI), CI/foundry/Cargo configuration, and the documentation set
(`README.md`, `DESIGN.md`, `SECURITY.md`, `contracts/README.md`, `docs/codebase/*.md`,
`docs/FEATURES.md`). Build artefacts, gitignored folders, and the generated video media were
inspected for hygiene only.

**Commit / tree state:** `HEAD = c47fa56` (`feat(tui): add read-only registry-tui inspector`)
**plus uncommitted working-tree changes** (`.gitignore`, `Cargo.lock`, `README.md`,
`crates/cli/Cargo.toml`, `crates/cli/src/main.rs`, `crates/cli/src/tui/mod.rs`) and untracked
files (`crates/cli/src/setup.rs`, `docs/`). The audit covers the working tree as it exists on
disk.

**Method:** full line-by-line read of every Solidity contract, Rust module, test, script and
config; static reasoning about every state transition, time boundary, access-control path,
reentrancy surface, ERC-20/ERC-721 callback surface, Merkle convention, and cross-language ABI
mirror; ran the full automated suites; wrote and ran four throw-away Foundry PoC tests to confirm
new findings (removed afterwards; tree left unchanged apart from this report).

**Gates actually executed in this audit (all green):**

| Gate | Result |
|---|---|
| `forge test` | **122 passed / 0 failed** (10 suites incl. fuzz, 5 invariants × 64 runs, demo) |
| `forge build --sizes -D warnings` | clean; `LicenseRegistry` **22,397 B** runtime (**2,179 B** margin under EIP-170), `WorkRegistry` 12,654 B, `ModelRegistry` 6,762 B, `RoyaltyVault` 4,022 B |
| `forge lint -D warnings` | clean (exit 0) |
| `forge fmt --check` | clean |
| `cargo test --workspace --offline` | **53 passed / 0 failed** (16 encoding + 20 CLI lib/tui-model + 17 CLI bin/setup; ABI-drift check ran against `out/` and passed) |
| `cargo clippy --workspace --all-targets -- -D warnings` | clean |
| `cargo fmt --all -- --check` | clean |

**Bottom line up front:** no **new Critical or High** exploitable defect was found in the current
contracts; the S1–S10/G1 interval-history and settlement fixes from `AUDIT-FOLLOWUP-3.md` are
present and behave as documented. However, this audit is **not** a clean bill of health: four
previously unreported code defects were confirmed by PoC (one zero-address authorization bug, one
`validTo`/settlement boundary contradiction, one ERC-721 self-transfer history corruption, one
offer-expiry boundary asymmetry), a new TUI recovery bug and an unbounded-history gas risk exist,
and the highest-impact remaining issues are design/trust gaps plus a long list of unfixed
medium/low items already logged in `docs/codebase/CONCERNS.md` that are still present in the
working tree. Do not deploy with real artists' rights or real money until the Medium items are
triaged and an external audit is done.

---

## 1. Findings summary

Severity scale used here: **Critical** = direct loss of funds/rights or forgery by an
unprivileged actor; **High** = protocol invariant broken or privilege escalation; **Medium** =
real correctness/availability/trust defect that should be fixed before production; **Low** =
minor correctness/robustness/maintenance defect; **Info** = deliberate design limitation.

| ID | Severity | Area | Finding | PoC |
|---|---|---|---|---|
| **F-01** | **Medium** | `LicenseRegistry` | `isAuthorizedUser(token, address(0))` returns **true** for any active grant without an active renter (zero address reported as authorized user) | ✅ |
| **F-02** | **Medium** | `RoyaltyVault` / `LicenseRegistry` | `validTo` is **inclusive** in liveness/history (`ts <= validTo`) but `payLicense` rejects `periodEnd > validTo` for half-open periods → the last valid instant can never be settled; semantics contradict `contracts/README` rule 11 | ✅ |
| **F-03** | **Low/Medium** | `LicenseRegistry` | ERC-721 **self-transfer** is not a no-op: splits the owner history interval (breaking `wasAuthorizedUserFor` for straddling periods), clears the active renter, emits `GrantTransferred(owner, owner)`, and lets any holder grow `_ownerIntervals` unbounded | ✅ |
| **F-04** | **Low** | `LicenseRegistry` | Offer expiry boundary asymmetry: `createOffer` rejects `offerExpiresAt <= now`, `acceptOffer` accepts at `now == offerExpiresAt` | ✅ |
| **F-05** | **Medium** | Rust TUI | Worker task exits permanently on initial descriptor / RPC-URL error; pressing `r` (`Connect`) sends into a dead channel and the UI sticks in “connecting” forever | code |
| **F-06** | **Low/Medium** | Solidity histories | Unbounded append-only interval arrays are scanned linearly by `wasValidAt`/`wasVerifiedAt`/`wasActiveThroughout`/`payLicense`; role-driven dispute↔reinstate cycles (or holder self-transfers/re-rents) grow them without bound → gas-growth DoS of settlement/history queries | code |
| **F-07** | **Low** | ERC-20 trust | Offer token is arbitrary and chosen by the grantor; a malicious token can fake `balanceOf` deltas so the `PriceTransferMismatch` check does **not** prove payment, and can grief acceptors by reverting | code |
| **C-01/C-02** | **High (design)** | Payments | Metered amount/units are payer-declared; no on-chain rate/scope/report verification, no obligation/mechanism forcing a licensee to pay at all | code |
| **C-03** | **Medium** | `ModelRegistry` | `deactivate` is irreversible and leaves stale `coverageUid`/declarations; no reactivation or cleanup path; raw getters/CLI/TUI can show stale coverage | code |
| **C-04** | **Medium** | `LicenseRegistry` views | `wasActiveThroughout` ignores window/source/status; `wasLicensedAt/Throughout` ignore grant status/window/revocation — public helpers are easy to misuse as validity oracles | code |
| **C-05** | **Medium** | `script/verify_sources.py` | `--dry-run` prints `--etherscan-api-key <secret>` into stdout when `ETHERSCAN_API_KEY` is set; key is also passed as argv (visible in process list) | code |
| **C-06** | **Medium** | Encoding docs / CLI help | Module doc table and `hash` subcommand help say raw `keccak256(text/canonical JSON)`; implementation is domain-prefixed `ailr:v1:<type>:` — an integrator following the docs computes wrong digests | code |
| **C-07** | **Medium** | `crates/cli/src/setup.rs` | `post_deploy` treats `hasRole` RPC errors as warnings and still prints `[ok] … roles … verified` / returns success | code |
| **C-08** | **Low/Medium** | Rust tooling | Deployment model ignores `royaltyVault`/`admin`; CLI/TUI cannot inspect vault accrued/withdrawals or explicitly query `isCoverageValid` | code |
| **C-09** | **Low** | `setup.rs` doc | Module doc claims unrelated inherited env vars are removed from the `forge` child; only 10 vars are overridden/removed | code |
| **C-10** | **Low** | Constants | Built-in USDC addresses duplicated in `Deploy.s.sol` and `setup.rs`; the “matches deploy script defaults” test only re-checks Rust constants | code |
| **C-11** | **Low** | `Deploy.s.sol` | A manual simulation (no `--broadcast`) still writes `deployments/<chainId>.json`, which then blocks the real run unless `OVERWRITE_DEPLOYMENT=true` | code |
| **C-12** | **Low** | ERC-721 interop | No `tokenURI` override (empty string); `WorkRegistry` does not implement EIP-5192 despite soulbound tokens | code |
| **C-13** | **Low** | TUI | Detail-pane scroll clamp uses logical row count, not wrapped display rows; bottom of long wrapped values may be unreachable | code |
| **C-14** | **Low** | `ModelRegistry` | `clearCoverage` works on inactive manifests and emits `CoverageCleared` even when already zero; empty `declareLicenses([])` clears coverage silently | code |
| **C-15** | **Low** | Deploy/setup | Payment token validated only by `code.length > 0`, not by ERC-20 behavior | code |
| **C-16** | **Low** | Accounting | Offer token (arbitrary ERC-20) and vault `paymentToken` (immutable) are not cross-checked; mismatched settlement currencies are possible | code |
| **C-17** | **Low** | Comments/docs | Duplicate NatSpec `@notice` in `LicenseRegistry.supersede` and `isWorkCovered`; stale “2024” comment in `Time.sol`; stage‑`bytecodeHash`/metadata not pinned | code |
| **C-18** | **Low** | `setup.rs` | `DescriptorBackup::restore` discards all I/O errors; failed cleanup can leave a simulated descriptor or stale state unreported | code |
| **C-19** | **Info** | Design limits | Not externally audited; no duplicate-content detection; no scope enforcement; no revenue splits/resale royalty; payments final/non-refundable; no fiat rails; no indexer/web UI | — |
| **C-20** | **Low** | `setup.rs` ops | `env_bool` accepts only exact `true`/`TRUE`/`1`; `is_testnet_chain` list is partial (unlisted chains treated as live, fail-safe); non-interactive `--yes` broadcasts on live chains with no typed confirmation | code |
| **C-21** | **Low/Medium** | `MockUSDC` | Inherits 18 decimals while real USDC uses 6; tests/demo use `1e6` units and print `/1e6` as “USDC” | code |
| **C-22** | **Low/Medium** | `WorkRegistry` roots | `registerWorksRoot` is permissionless, first-come-first-served, owner immutable and never cleared; a squatted/voided root permanently DoSes the legitimate collective for that deterministic work-id set | code |
| **C-23** | **Info (ops)** | Deploy | `RENOUNCE_ADMIN=true` leaves no `DEFAULT_ADMIN_ROLE` anywhere; roles become immutable with no recovery if a handover key is lost | code |
| **F-08** | **Low** | API consistency | `LicenseRegistry.grantOf(unknown)` returns a zero struct (no revert), unlike `WorkRegistry.getWork`, `offerOf`, `getManifest`; easy integrator trap despite per-contract docs | code |
| **F-09** | **Info/Low** | ERC-4907 conformance | `LicenseRegistry` advertises ERC-4907 (`supportsInterface`) but `setUser` is owner-only (stricter than spec, which allows approved operators); intentional (M3) but undocumented as a spec deviation for integrators | code |
| **F-10** | **Watch item** | Contract size | `LicenseRegistry` runtime 22,397 B; EIP-170 margin only **2,179 B** — any future feature likely needs a library/split | measured |

---

## 2. New findings — detail and evidence

### F-01 — Medium: `isAuthorizedUser(tokenId, address(0))` returns `true`

**Where:** `contracts/LicenseRegistry.sol:612-616` (`isAuthorizedUser`), `:522-527` (`userOf`).

```solidity
function isAuthorizedUser(uint256 tokenId, address who) external view returns (bool) {
    if (!_isActive(tokenId)) return false;
    if (_ownerOf(tokenId) == who) return true;
    return userOf(tokenId) == who;          // userOf returns address(0) when no active renter
}
```

`userOf()` returns `address(0)` whenever there is no active renter (no rental set, or the rental
expired), while `_isActive`’s `_ownerOf != 0` guard is true for every live grant. Therefore for
`who == address(0)` the final line returns `true` for every active grant that has no active renter.
This contradicts `wasAuthorizedUserFor`, which explicitly starts with `if (who == address(0)) return false;`
(`LicenseRegistry.sol:550`).

**Evidence:** throw-away PoC (ran with `forge test --match-contract AuditPoC`):
`test_isAuthorizedUser_zeroAddress` → `assertTrue(licenseRegistry.isAuthorizedUser(tokenId, address(0)))`
**passes** (gas 718,903).

**Impact:** Today’s in-protocol call sites (`ModelRegistry.declareLicenses` / `attestCoverage` /
`isDeclarationLive` / `isCoverageValid`) pass `msg.sender` or `m.operator`, never zero, so this is
not directly exploitable inside this repo. But `isAuthorizedUser` is the documented “may exercise
the license right now” oracle, read by the CLI/TUI and intended for external integrators;
returning `true` for the zero address is exactly the kind of sentinel bug that becomes an auth
bypass / checker bug when reused in another contract or backend. It is a real correctness defect
in a public authorization view and must be fixed.

**Recommendation:** add `if (who == address(0)) return false;` at the top (also consider rejecting
zero in `setUser`’s authorization checks consistently). Add a regression test.

---

### F-02 — Medium: `validTo` is inclusive in liveness/history but `payLicense` cannot settle the last valid instant

**Where:** `contracts/LicenseRegistry.sol:637-670` (`wasValidAt`, `ts > validTo` → false at
`ts == validTo`), `:709-723` (`_isActive`, `nowTs > validTo`), `:701-706` (`_isLive`), vs
`contracts/RoyaltyVault.sol:98`:

```solidity
if (periodStart < g.validFrom || (g.validTo != 0 && periodEnd > g.validTo)) {
    revert PeriodOutsideGrant(licenseTokenId);
}
```

The project consistently treats `validTo` as an **inclusive** point-in-time end (tests assert
`wasValidAt(token, validTo) == true`, `test/LicenseRegistry.t.sol:274-276`; `isActive` remains
true at `now == validTo`). Yet `payLicense` treats the settlement period as half-open
`[periodStart, periodEnd)` and rejects `periodEnd > validTo`. The maximum accepted `periodEnd`
is therefore `validTo`, which excludes the instant `validTo` itself: no period can include the
last second that `isActive`/`wasValidAt` says is valid.

**Evidence:** PoC `test_validToLastSecondCannotBeSettled`: grant with `validFrom=T0`,
`validTo=T0+100`; `wasValidAt(token, T0+100)` is `true`, but
`payLicense(token, 100, T0+100, T0+101, …)` reverts `PeriodOutsideGrant` (confirmed).

**Impact:** a licensee/owner cannot invoice usage for the final valid second; more importantly
the “validity window” has two incompatible definitions in the same codebase, and
`contracts/README.md:26` describes settling “periods inside the grant’s `[validFrom, validTo]`
window” which is not what the code accepts. `docs/codebase/architecture.md:305-307` records the
discrepancy as a note but does not resolve it.

**Recommendation:** pick one semantics and apply everywhere:
- *Inclusive `validTo` (matches current tests and docs):* allow `periodEnd <= validTo + 1`
  (with an overflow-safe comparison, e.g. `periodEnd > g.validTo + 1` when `validTo != 0`), or
- *Exclusive `validTo`:* change `isActive`/`wasValidAt`/`_isLive` to `ts < validTo`, update the
  tests and the README/contracts/rules text.
Also add boundary tests for `periodEnd == validTo` and `validTo + 1`.

---

### F-03 — Low/Medium: ERC-721 self-transfer is not a no-op and corrupts owner history / clears renter

**Where:** `contracts/LicenseRegistry.sol:679-698` (`_update`) — the override has no
`from == to` guard:

```solidity
} else if (from != address(0) && to != address(0)) {
    ...
    _closeOwnerInterval(tokenId, from, nowTs);
    _ownerIntervals[tokenId][to].push(Types.TimeInterval({start: nowTs, end: 0}));
    _clearUser(tokenId);
    emit GrantTransferred(tokenId, from, to);
}
```

OpenZeppelin ERC-721 v5.0.2 does not skip self-transfers, so `transferFrom(owner, owner, tokenId)`
on a transferable, active grant executes the whole branch.

**Effects (confirmed):**
1. `_ownerIntervals[token][owner]` is closed at `now` and a fresh interval is appended at `now`.
   `wasAuthorizedUserFor(token, owner, periodStraddlingNow)` returns **false** because no single
   recorded interval covers the period (`_coversHistory` requires one interval). PoC
   `test_selfTransferSplitsOwnerHistory` confirmed: owner can no longer settle usage for a period
   that spans their own self-transfer.
2. Any active ERC-4907 renter is silently cleared (`_clearUser`), with `UpdateUser(0)` emitted —
   a self-transfer is an undocumented way to evict a renter (holder can already call
   `setUser(token, 0, 0)`, so not a privilege escalation, but surprising).
3. A meaningless `GrantTransferred(token, owner, owner)` event is emitted, and a holder can
   append arbitrarily many intervals to `_ownerIntervals[token][self]` with cheap self-transfers,
   amplifying F-06.
4. It is also a no-op transfer in ERC-721 terms that still burns gas and changes history that an
   indexer reconstructing ownership may not expect.

**Recommendation:** early-return (or `if (from == to) return from;` after `super._update`) so a
self-transfer emits only the standard `Transfer(owner, owner, tokenId)` and changes no AIP
history. Add a test.

---

### F-04 — Low: offer-expiry boundary asymmetry (`createOffer` vs `acceptOffer`)

**Where:** `contracts/LicenseRegistry.sol:230` (`createOffer`):
`if (p.offerExpiresAt != 0 && p.offerExpiresAt <= nowTs) revert InvalidExpiry();`
vs `:287` (`acceptOffer`): `if (o.offerExpiresAt != 0 && Time.nowTs() > o.offerExpiresAt) revert OfferExpired(offerId);`

An offer cannot be published with `offerExpiresAt == now` (treated as already expired), but an
open offer **can be accepted at `block.timestamp == offerExpiresAt`** (`>` not `>=`). Both sides
should use the same half-open convention (e.g., accept when `now >= offerExpiresAt` is expired, or
document and test `==` explicitly). `docs/codebase/contracts.md:1054-1057` notes the accept-side
behaviour but the creation-side asymmetry is untested and inconsistent.

**Evidence:** PoC `test_offerExpiryBoundary` creates an offer with `offerExpiresAt = now + 100`,
warps to exactly `now + 100`, and `acceptOffer` succeeds (confirmed, 1 grant minted).

**Recommendation:** change `acceptOffer` to `Time.nowTs() >= o.offerExpiresAt` (or change
`createOffer` to `<`), document the chosen convention in `Types.Offer`/README, and add a
boundary test.

---

### F-05 — Medium: TUI worker exits permanently on startup error; `r` cannot recover

**Where:** `crates/cli/src/tui/worker.rs:78-110` — on `load_deployment` failure, `contracts()`
parse failure, or `rpc_url.parse()` failure the worker sends `Response::ConnectionFailed(...)` and
`return;`s, ending the tokio task. `crates/cli/src/tui/mod.rs:83` and `:91-94`/`:107-110` ignore
`req_tx.send(...).is_err()` (`break` out of the send loop), and `App::on_key('r')` resets the app
to `Connection::Connecting` and queues `Request::Connect`.

Consequence: if the worker died at startup (bad descriptor, bad RPC URL), pressing `r` resets
the UI to “Connecting…” but there is no receiver left to answer; the app is stuck in
`connecting` forever and every subsequent request is silently dropped. (When the worker is alive
but the RPC is down, `Connect` returns `ConnectionFailed` and `r` retries correctly, so the
recovery path is inconsistent.)

**Recommendation:** keep the worker loop alive after startup errors (store the config error and
return it in response to every `Connect` request, allowing a retry after the descriptor/URL is
fixed — or respawn the worker on `Connect`), and surface send failure in `App::status` instead of
swallowing it. Add a worker/model test for the failure-then-refresh path.

---

### F-06 — Low/Medium: unbounded interval histories make settlement/history queries gas-grow without bound

**Where:** `contracts/LicenseRegistry.sol:741-771` (`_grantActiveAt`, `_coversHistory`),
`:623-625` (`wasActiveThroughout`), `contracts/WorkRegistry.sol:363-382` (`_coversInstant`,
`_coversRange`), used by `RoyaltyVault.payLicense` (`RoyaltyVault.sol:104-110`).

Every `verifyWork`/`adjudicate` cycle appends to `_workIntervals[workId]`/`_rootIntervals[root]`;
every `dispute`→`adjudicate(false)` cycle appends to `_grantIntervals[tokenId]`; every
`setUser`/self-transfer/re-rent appends to the per-address rental/owner arrays. All readers scan
the full array backwards, and each scan is `O(n)` storage reads inside a transaction (`payLicense`
performs three such scans per call: `wasActiveThroughout`, `wasAuthorizedUserFor` twice,
`wasLicensedThroughout`).

**Impact:** a disputed grant/work with a long history makes `payLicense` (and `wasValidAt`,
`wasVerifiedAt`, `wasAuthorizedUserFor`) progressively more expensive and eventually
unsettleable (out-of-gas) once history is large enough. This requires a trusted role
(VERIFIER/DISPUTER/ARBITER) to cycle disputes/reinstatements, or a holder to self-transfer/re-rent
repeatedly; it is DoS of an individual token/work rather than theft. Combine with F-03 for a
cheap holder-side amplification of `_ownerIntervals`.

**Recommendation:** bound interval churn (e.g., cap intervals per item and fall back to a
compact representation, or merge zero-length/redundant intervals when appending, and reject
same-timestamp transitions that create zero-length intervals); alternatively expose binary-search
/ checkpointed history for the common case. At minimum document this as an operational limit and
note that `payLicense` gas is O(history).

---

### F-07 — Low: arbitrary offer ERC-20 can fake the received-amount check

**Where:** `contracts/LicenseRegistry.sol:274-283` (`acceptOffer` uses
`token.balanceOf(beneficiary)` before/after `safeTransferFrom` and reverts on
`received != o.price`); `:206-231` (`createOffer` accepts any `p.token` chosen by the grantor).

For a standard ERC-20 the delta check correctly rejects fee-on-transfer tokens (covered by
`test_feeOnTransferTokenIsRejected`). But because the token contract is **chosen by the offer
grantor**, a malicious token can:
- make `balanceOf(beneficiary)` return `before + price` after a transfer that moved nothing
  (or moved nothing real), satisfying the delta check and minting the grant with no real
  consideration transferred — a third-party beneficiary (e.g., a collective treasury) can be
  shown as “paid” while receiving nothing;
- revert selectively inside `transferFrom`/`balanceOf` to grief acceptors (tx reverts, acceptor
  only loses gas).

The protocol documents that any ERC-20 is accepted and that fee-on-transfer offers revert by
design, but the “received amount” check is weaker than it looks: it only works for honest
tokens. `Offer.token` is also not validated against `RoyaltyVault.paymentToken` (C-16).

**Recommendation:** document loudly that acceptors must verify `offer.token` is a trusted
ERC-20/USDC (the CLI/TUI show the token address, which helps); optionally restrict offers to a
deployment-trusted token allowlist or the vault’s `paymentToken`; do not describe the delta check
as payment proof for arbitrary tokens.

---

### F-08 — Low: inconsistent unknown-id behaviour across registries

`LicenseRegistry.grantOf(unknown)` returns the zero-valued struct (`status == None`) instead of
reverting, while `WorkRegistry.getWork`, `LicenseRegistry.offerOf`, `ModelRegistry.getManifest`
revert `Unknown*`. `LicenseRegistry.wasValidAt` / `isActive` / `exists` all handle `None`; the
CLI/TUI special-case `grantOf`. The getter convention must be remembered by every integrator
(and the ABI doc says so, but it is a trap). Recommend either reverting in `grantOf` (and
auditing callers that rely on zero-struct) or adding explicit `try*`/`grantStatusOf` helpers and
a single documented convention.

### F-09 — Info/Low: ERC-4907 advertised, but `setUser` is stricter than the standard

`LicenseRegistry.supportsInterface` returns `type(IERC4907).interfaceId`, but `setUser`
(`LicenseRegistry.sol:473-477`) only allows the token owner, whereas ERC-4907 says the owner or an
approved operator (`getApproved`/`isApprovedForAll`) may call `setUser`. This was a deliberate
security fix (M3) and `contracts/README.md` documents “only the current holder … not by ERC-721
approvals/operators”, but a marketplace/operator integrating against the ERC-4907 interface will
see `setUser` revert. Consider noting the deviation where the interface is advertised, or not
advertising ERC-4907 compatibility if strict conformance matters.

### F-10 — Watch item: `LicenseRegistry` size margin is now only 2,179 B

Measured: runtime **22,397 B** vs EIP-170 24,576 B. Every prior audit warned this margin is
shrinking; the interval-history and grant-history features consumed most of it. Any further
feature (e.g., fixing F-06 with checkpoints) will likely require an external library or splitting
storage/views. Keep `forge build --sizes -D warnings` in CI and treat >1.5 KB remaining as a
review flag.

---

## 3. Confirmed residual findings from `docs/codebase/CONCERNS.md` (still present)

These were previously logged in `CONCERNS.md` and were **re-verified against the working tree**;
they are not fixed. Included here for completeness because the task asks for all findings.

| ID | Severity | Verification / location |
|---|---|---|
| **C-01 / C-02** | High (design) | `RoyaltyVault.payLicense` still takes `amount`/`units`/`reportHash` from `msg.sender` with no rate/scope/report check; nothing in the repo forces a licensee to call `payLicense`. `docs/FEATURES.md` acknowledges the gap. Highest-impact assumption for anyone reading “royalty” claims. |
| **C-03** | Medium | `ModelRegistry.sol:105-114` `deactivate` only sets `active=false`, emits `ManifestDeactivated`; `coverageUid` and `_linkedLicenses` remain; no reactivation function exists; raw `getManifest`/`linkedLicenses` and `registry-cli manifest`/TUI can show stale coverage. |
| **C-04** | Medium | `LicenseRegistry.sol:623-625` `wasActiveThroughout` = `_coversHistory(_grantIntervals)` only (ignores `validFrom`, `validTo`, `None`, source); `:558-572` `wasLicensedAt/Throughout` = source-verified only (ignores grant status/window/revocation). `RoyaltyVault` combines them correctly, but external callers can easily read them as full validity. |
| **C-05** | Medium | `script/verify_sources.py:62, 82-83` adds `--etherscan-api-key <key>` to `cmd` before the `print(...)`, so `--dry-run` with the env var set echoes the secret; non-dry-run also exposes it in argv. |
| **C-06** | Medium | `crates/encoding/src/lib.rs:8-11` table says `keccak256(deed text UTF-8 bytes)` / `keccak256(canonical_json(...))` while `hash_prefixed` prepends `ailr:v1:deed:` etc.; `crates/cli/src/main.rs:65-66, 71-78` `hash` help says the same unprefixed wording. (Code and golden tests are correct; docs/help are wrong.) |
| **C-07** | Medium | `crates/cli/src/setup.rs:1268-1288`: on `hasRole` `Err(e)` it only prints `[warn]`; `roles_ok` stays `true` and the wizard prints `[ok] Contract code and expected role assignments verified.` and returns `Ok`. A deployment whose role verification could not be read is reported as verified. |
| **C-08** | Low/Med | `crates/cli/src/lib.rs:118-126` `Deployment` has no `royaltyVault`/`admin`; `check_endpoint` never checks vault code; CLI/TUI have no vault view and never call `isCoverageValid`. |
| **C-09** | Low | `crates/cli/src/setup.rs:8-10` module doc says unrelated inherited env vars are removed; `plan_env`/`apply_plan_env` only touch 10 deploy vars. |
| **C-10** | Low | `script/Deploy.s.sol:209-215` and `crates/cli/src/setup.rs:710-718` duplicate the four USDC addresses; `setup.rs` test `known_tokens_match_deploy_script_defaults` only re-asserts the Rust copy. |
| **C-11** | Low | `Deploy.s.sol:69-79` `_writeDeployment` runs unconditionally after simulation; manual dry runs leave `deployments/<chainId>.json` that blocks the next run (only the wizard’s `DescriptorBackup` cleans it). |
| **C-12** | Low | No `tokenURI()` override in either ERC-721 contract; `WorkRegistry` has no `locked()`/IERC5192; wallets/explorers get empty metadata and cannot detect soulbound Work tokens. |
| **C-13** | Low | `crates/cli/src/tui/ui.rs` `draw_detail` computes `max_scroll` from `lines.len()`, not wrapped rows (`Paragraph::line_count(width)`); bottom of long wrapped values can be unreachable on narrow terminals. |
| **C-14** | Low | `ModelRegistry.sol:207-211` `clearCoverage` has no `active`/non-zero guard and emits `CoverageCleared` even for already-zero coverage; `declareLicenses(id, [])` (`:116-152`) runs the coverage-clear block after an empty loop. |
| **C-15** | Low | Deploy/setup only check `code.length > 0` (`Deploy.s.sol:116`, `setup.rs::has_code`); a non-ERC-20 contract at `PAYMENT_TOKEN` deploys and later reverts at runtime. |
| **C-16** | Low | `Offer.token` (any ERC-20) vs `RoyaltyVault.paymentToken` (immutable) are not cross-checked; an offer can transact in token A while usage settlement uses token B. |
| **C-17** | Low | `LicenseRegistry.sol` duplicate `@notice` on `supersede` / `isWorkCovered`; `contracts/libraries/Time.sol:7` “2024” comment; metadata/source verification assumptions are not pinned in `foundry.toml`. |
| **C-18** | Low | `crates/cli/src/setup.rs:650-659` `DescriptorBackup::restore` ignores all `Result`s (`let _ = …`). A failed remove/write can silently leave a simulated descriptor that blocks a retry, or fail to reinstate the original. |
| **C-19** | Info | Accepted design limits (see §5). |
| **C-20** | Low | `setup.rs:1355` `env_bool` only matches `true`/`TRUE`/`1`; `:719` `is_testnet_chain` list partial; non-interactive `--yes` broadcasts on live chains with only a printed warning (no typed `DEPLOY`). |
| **C-21** | Low/Med | `contracts/mocks/MockUSDC.sol` inherits OpenZeppelin `ERC20` default `decimals() == 18`; tests (`750e6`, `800e6`) and `Demo.t.sol` print `/ 1e6` as “USDC”. Local wallet/explorer display will show 18-decimal units. |
| **C-22** | Low/Med | `WorkRegistry.sol:109-125` `registerWorksRoot`: permissionless, rejects only when `owner != 0`; `owner` is never cleared/reassigned; `leafFor` has no nonce/owner salt, so a front-runner/accidental registration permanently burns that root (`WorksRootAlreadyRegistered` forever even after void). Verifier still blocks licensing, but the legitimate collective cannot use that work-id set. |
| **C-23** | Info (ops) | `Deploy.s.sol::_renounceAllBootstrapRoles` renounces `DEFAULT_ADMIN_ROLE` and all bootstrap roles after handover; no account retains `DEFAULT_ADMIN_ROLE`, so lost/compromised handover keys can never be replaced. The wizard prints a note, but the post-renounce permanence is easy to miss in runbooks. |

---

## 4. New findings / observations on tests and invariant coverage

The suites are healthy (122 Foundry + 53 Rust, all green, lint/fmt/clippy clean), but the
following paths are **not** exercised and each of them hides a confirmed or plausible defect:

1. **No test for F-01** (`isAuthorizedUser(token, 0)`), **F-02** (`validTo` last-second /
   `periodEnd` boundary), **F-03** (self-transfer), **F-04** (`offerExpiresAt == now`).
2. **No test for a renter switching to a second renter** and then settling arrears (only
   extending the same renter and revoke/transfer/dispute/re-rent with the *same* renter address is
   tested). The `_closeActiveRental` path for a *different* new renter is untested.
3. **No test for shortening an active rental** as the same renter (only extension is tested);
   the history interval end is overwritten, which is the intended “shorten” behaviour but
   untested.
4. **No test for `voidGrant` on a `Disputed` grant** (Active → Disputed → Voided via `voidGrant`;
   only direct Active → Voided is tested).
5. **No test for `ModelRegistry.deactivate` stale state** (coverageUid/linkedLicenses remain;
   only the dynamic views are asserted) and no test that a deactivated manifest can never be
   reactivated (because no function exists).
6. **No test for `wasActiveThroughout`/`wasLicensedAt/Throughout` window/status traps** (C-04) —
   e.g., future-dated or expired grant returning true from `wasActiveThroughout`, or a revoked
   grant returning true from `wasLicensedAt`.
7. **No test for malicious-token `balanceOf` spoofing** (F-07) or for an offer token that
   reverts on transfer (only reentrancy + fee-on-transfer).
8. **No test for the 5-leaf Merkle tree proof on-chain** (the Rust test verifies `tree_5` with
   Rust `verify_proof`; Solidity tests cover 2-leaf and 3-leaf golden vectors only). The
   promotion rule for deeper odd trees is not cross-verified against `MerkleProof`.
9. **No test for `verify_sources.py` non-dry-run / missing descriptor fields** (CI only runs
   `--dry-run` with no API key, which is exactly the path that misses C-05).
10. **No test for the TUI worker dying** (F-05) or for the `SKIP_ABI_DRIFT_CHECK` skip path.
11. **Invariant handler gaps (`test/Invariants.t.sol`):** no `supersede` action at all; no renter
    switching (only sets `RENTER`); no invariant that interval arrays are ordered/non-overlapping
    or that `wasValidAt`/`wasVerifiedAt` history is monotonic/stable; no invariant linking
    `wasAuthorizedUserFor` coverage to owner/rental history; `_countsAsLiveExclusive` ignores
    `validFrom` and work liveness (deliberately stronger, fine) and only iterates all grant pairs
    O(n²); `invariant_vaultSolventForHandler` only checks the handler’s own `accrued`, not every
    beneficiary or `totalPaid`.
12. **`test/Demo.t.sol`** uses `MockUSDC` with `750e6`/`800e6` and prints `/1e6` as “USDC”
    (C-21), so the “demo” narrative overstates decimal fidelity.

---

## 5. Accepted design limitations (not bugs — document/communicate, do not misread as enforced)

- **Metered payment is a declared ledger, not verified billing** (C-01/C-02): `payLicense` never
  checks `amount` against `units`, `scopeHash` or any rate; `reportHash` is opaque; nothing forces
  a licensee to report or pay. Treat `UsagePaid` as “payer declared/paid X for period P”.
- **Trusted role keys**: `VERIFIER`, `DISPUTER`, `ARBITER`, `AUDITOR` can verify, suspend, void,
  reinstate, anchor/clear coverage; they cannot move vault funds, alter deed/scope hashes or delete
  events. `DEFAULT_ADMIN_ROLE` can regrant roles. No contract is upgradeable; no pause; no
  admin rescue for tokens sent directly to the vault.
- **No duplicate-content detection**: the same asset can be claimed twice under different keys;
  the verifier gate is the only defence (and squatted roots per C-22).
- **Scope terms are not enforced on-chain** (uses, territory, sublicensing, rate live in the
  hashed scope JSON; only “exclusive cannot be rented” is enforced).
- **No revenue splits, no resale royalty, no refunds/escrow, no fiat rails, no KYC/tax, no indexer/
  web UI/marketplace in the repo.** Upfront `acceptOffer` payments are final; revoking/voiding a
  grant does not refund.
- **No EAS/attestation content verification**: verifier/auditor attestation UIDs are opaque
  bytes32 values; the roles are trusted to have checked off-chain.
- **Not independently audited** (internal audits only: `AUDIT.md`, `AUDIT-FOLLOWUP*.md`, this file).

---

## 6. Verification of prior audit fixes (spot-checked while reading)

The following previously-blocking issues were re-checked in the working tree and are genuinely
fixed (and covered by passing tests):

- **C1 (collective forgery):** `WorkRegistry.registerWorksRoot` + verifier attestation + owner
  check in `_issue`/`createOffer`; unregistered/non-owner/unverified roots revert.
- **C2 (exclusive reentrancy):** `_exclusiveGrant` and all grant state written before
  `_safeMint`; every `LicenseRegistry` mutator is `nonReentrant` (`ExclusiveReentrancy.t.sol`,
  `AcceptOfferTokenSafety.t.sol` pass).
- **C3/C6 (liveness/history):** `_isActive` consults `WorkRegistry`; append-only
  `_workIntervals/_rootIntervals/_grantIntervals/_ownerIntervals/_rentalIntervals` with stable
  `wasValidAt`/`wasVerifiedAt` (S1/G1), including grant dispute gaps surviving reinstatement.
- **C4/C5:** `adjudicate(false)` rejects unverified claims/roots; `verifyWork` only from
  `Claimed`; attestation rotation via `updateWorkAttestation`/`updateWorksRootAttestation`.
- **H1/H2/R3/S2/S3:** `RoyaltyVault.payLicense` requires non-zero amount/units/reportHash,
  `periodEnd > periodStart`, `now >= periodEnd`, period inside the window, `wasActiveThroughout`,
  `wasAuthorizedUserFor` (historical owner/renter intervals), `wasLicensedThroughout`, rejects
  `Voided` grants, credits received delta; `withdraw`/`withdrawTo` work and are guarded.
- **H3/H4:** exclusive grants cannot be rented (`ExclusiveNotRentable`); future-dated exclusive
  blocks another (`_isLive` ignores `validFrom`); reinstating an exclusive conflicts with a newer
  live exclusive; `_clearExclusive` is identity-guarded.
- **H5/H6/H7/M1–M13:** expired windows rejected at creation/acceptance; manifest `update` clears
  declarations + coverage; `unlinkLicense`, `isDeclarationLive`, `isCoverageValid`,
  revalidation on `attestCoverage`; `dispute`/`voidGrant`/`adjudicate` lifecycle; `isWorkCovered`
  gated by `_isActive`; `userOf` uses `expires > now`; owner-only `setUser`; constructor zero
  checks; attestation rotation; `MerkleProof` coverage; declaration cap 64 with duplicate
  precedence; `CoverageCleared` distinct event.
- **L1–L13/R1–R17:** fee-on-transfer accounting, `acceptOffer` self-payment path, deploy-script
  hardening (zero admin, token code check, mock opt-in, no-overwrite guard, handover envs,
  `startBlock+1`), CLI failure-loudness/chain-id/code checks, ABI-drift test, encoding domain
  separation + duplicate rejection + float rejection, CI + `verify_sources.py --dry-run` smoke,
  `.env.example`.

---

## 7. Documentation drift / overstatements found in this pass

1. **`README.md:256`**: “a grant also stops being `Active` whenever its underlying work or
   collective root is disputed/voided.” The grant’s `status` field remains `Active`; only
   `isActive()`/`isAuthorizedUser()`/`isWorkCovered()` return false dynamically. Say “stops being
   live/usable (`isActive` false)” rather than “stops being Active”.
2. **`README.md:341` / `contracts/README.md:23`**: “`wasValidAt`/`wasVerifiedAt` answers for a
   past timestamp are stable across later disputes and reinstatements.” True for work/root and
   grant dispute gaps, **except** that adjudicating a grant `Voided` makes `wasValidAt` return
   `false` for *all* past timestamps (the carve-out is in parentheses, but the unqualified claim is
   stronger than the code). State the void exception up front.
3. **`contracts/README.md:26` rule 11**: “periods inside the grant’s `[validFrom, validTo]`
   window” conflicts with `payLicense`’s `periodEnd > validTo` reject (F-02).
4. **`README.md:220`/`:224`**: “`startBlock` is the block of the first deployment transaction”
   — it is `vm.getBlockNumber() + 1` captured before broadcast (advisory; can be off by more than
   one on a live chain if other txs land first; `deployedAt` is simulation timestamp).
5. **`crates/encoding/src/lib.rs:8-11` and `crates/cli/src/main.rs:65-78`** — C-06 (unprefixed
   hashing text vs domain-prefixed implementation); also canonical-JSON escaping/interop rules
   beyond “sorted keys, no whitespace, integers only” are `serde_json`-specific and not specified
   for non-Rust clients (recommend documenting the exact escaping/number rules or adding a
   cross-language vector in another language).
6. **`contracts/README.md:21` rule 5**: “`revokedAt` is set by revoke, supersede and dispute” —
   also set by `adjudicate(voided)` and `voidGrant` (minor).
7. **`script/verify_sources.py`**: no `--help`/`--check`; `--dry-run` still requires `cast`
   (runs `cast abi-encode`); a descriptor missing `admin`/`royaltyVault`/etc. raises an uncaught
   `KeyError` traceback rather than a clean error.
8. **`crates/cli/src/lib.rs:118-126`**: `payment_token` is a required non-optional serde field
   even though it is marked `#[allow(dead_code)]` and unused; a descriptor without `paymentToken`
   fails to parse for CLI/TUI even though neither needs it.
9. **`script/Deploy.s.sol` / `.env.example`**: `.env.example` ships empty `ADMIN_ADDRESS=` /
   `PAYMENT_TOKEN=` / handover vars. Copying it to `.env` (which Foundry auto-loads) may cause
   `vm.envOr` to see an empty string instead of an unset variable and fail address parsing — worth
   verifying and, if so, commenting those lines out / documenting “delete empty values”.
10. **`docs/codebase/CONCERNS.md`** is an existing hand-off list; it is accurate on the items
    re-checked above. It is not linked from `SECURITY.md`’s audit table (which lists only
    AUDIT.md..AUDIT-FOLLOWUP-3), so a reader may miss it.

---

## 8. Repository hygiene / CI observations

1. **Working tree is dirty / uncommitted**: `crates/cli/src/setup.rs` and the entire `docs/` tree
   (≈415 MB including mp4 videos/posters) are untracked; `.gitignore`, `Cargo.lock`, `README.md`,
   `crates/cli/Cargo.toml`, `crates/cli/src/main.rs`, `crates/cli/src/tui/mod.rs` are modified.
   CI only runs on committed content, so the setup wizard/TUI changes and their tests are not
   actually gated in this state. Commit or drop them deliberately before relying on CI.
   Consider Git LFS or excluding the generated media (large binary videos in a source repo).
2. **CI actions pinned by tag (`actions/checkout@v4`, `foundry-rs/foundry-toolchain@v1`,
   `Swatinem/rust-cache@v2`, `dtolnay/rust-toolchain@stable`) rather than commit SHA** — supply
   chain hygiene; minor.
3. **No coverage threshold or gas snapshot gate** in CI (`forge coverage` / `forge test --gas-report`
   exist in docs only). Given F-06 and the 2.1 KB `LicenseRegistry` margin, a gas/size regression
   check is worthwhile.
4. **`foundry.toml`** correctly denies warnings, sets `fs_permissions` read-write to
   `./deployments`, and lint severity high/med/low. `invariant.runs = 64`, `depth = 32`,
   `fail_on_revert = false` — reasonable but shallow given the state machine; bump later.
5. **`Cargo.lock` committed**, workspace resolver 2, release profile LTO/strip — good.
6. **`broadcast/`, `cache/`, `out/`, `target/`, `deployments/` gitignored**; the local
   `deployments/31337.json` is a MockUSDC test descriptor and correctly gitignored.
7. **`script/verify_sources.py` has no SPDX/license header** while Solidity files have one (minor).

---

## 9. Recommended fix order

1. **F-01** (`isAuthorizedUser(0)` → false) — one-line fix, test it.
2. **F-02** (resolve `validTo` boundary consistently, update `payLicense`, README/contracts docs
   and boundary tests).
3. **C-07** (make `post_deploy` role-check RPC errors fail verification), **F-05** (TUI worker
   recovery), **C-05** (never echo/mask `ETHERSCAN_API_KEY` in dry-run and prefer env for real
   runs), **C-06** (fix hashing docs/CLI help so integrators compute the right digests).
4. **F-03** (self-transfer no-op), **F-04** (offer expiry boundary), **C-03** (deactivate clears
   coverage/declarations or is documented as final with a reactivate path), **C-04** (rename or
   harden historical helpers, add combined `wasUsableThroughout`), **C-22** (root recovery/salt
   or explicit squatting warning).
5. **F-06** (bound/compact interval histories before production), **F-07** (offer-token trust
   guidance/allowlist), **C-18** (don’t swallow `DescriptorBackup` errors), **C-21** (MockUSDC
   `decimals() = 6` or document), **C-09/C-10/C-11/C-12/C-13/C-14/C-15/C-16/C-17/C-20** polish.
6. **Commit the working tree**; add the test gaps in §4 (especially the four new PoCs as
   regression tests); run an **independent external audit** before mainnet/real rights.

---

*This is a static/assisted review plus local test execution, not a formal verification or a
substitute for an independent security audit. Contract state was not modified by this audit; the
only repository change is this report.*
