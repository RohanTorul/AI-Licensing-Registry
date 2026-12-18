# Code Review Notes — Status After Audit Follow-up 4 Fixes

This file began as a hand-off list from the documentation review. After
[`AUDIT-FOLLOWUP-4.md`](../../AUDIT-FOLLOWUP-4.md), the actionable findings were
fixed in code with regression tests, and this file is updated to show the current
status of every item.

**Current baseline (verified after the fixes):**
- `forge test --summary`: **131 passed / 0 failed** across 11 suites (including the
  new 9-test `AuditFollowup4Test` suite; fuzz/invariants unchanged config).
- `forge build --sizes -D warnings`: clean. `LicenseRegistry` runtime = 22,702 B
  (margin **1,874 B** under EIP-170); `WorkRegistry` 12,742 B; `ModelRegistry`
  6,835 B; `RoyaltyVault` 4,189 B; `MockUSDC` 1,861 B.
- `forge lint -D warnings`, `forge fmt --check`: clean.
- `cargo test --workspace --offline`: **55 passed** (encoding 16, CLI library/TUI
  21, CLI binary/setup 18).
- `cargo clippy --workspace --all-targets -- -D warnings`, `cargo fmt -- --check`:
  clean.
- Source state: all fixes are committed; residual design/trust risks below are
  explicit and not silently changed.

---

## Status summary

| ID | Severity | Status | Current state |
|---|---|---|---|
| F-01 | Medium | **Fixed** | `isAuthorizedUser(token, address(0))` returns false (zero guard) |
| F-02 | Medium | **Fixed** | `validTo` is exclusive everywhere: `isActive`/wasValidAt require `t < validTo`; settlement accepts periodEnd `<= validTo`; tests/docs updated |
| F-03 | Low/Med | **Fixed** | ERC-721 self-transfer is a no-op for AILR history/renter state (only standard Transfer log) |
| F-04 | Low | **Fixed** | Offer expiry exclusive: create rejects `<= now`, accept rejects `>= offerExpiresAt` |
| F-05 | Medium | **Fixed** | TUI worker stays alive across config/descriptor/RPC errors, reloads config per request; retry test added |
| F-06 | Low/Med | **Mitigated** | Interval lookups now binary search O(log n) (`_startedCount`); storage growth via repeated role/holder actions remains O(n) storage but query gas logarithmic |
| F-07 | Low | **Residual (trust)** | Arbitrary offer ERC-20 can spoof `balanceOf`; not fixable for untrusted tokens without allowlist; docs/CLI guidance updated |
| F-08 | Low | **Fixed** | `grantOf` reverts `UnknownGrant` for 0/unknown ids; vault prechecks `exists`; CLI/TUI check `exists` first |
| F-09 | Info/Low | **Documented** | ERC-4907 advertised but owner-only `setUser` is intentional deviation (M3); comments/docs now state it explicitly |
| F-10 | Watch | **Watch** | `LicenseRegistry` size margin 1,874 B after fixes; keep size gate and plan library/split for new features |
| C-01 / C-02 | High (design) | **Accepted / unresolved design** | Payer-declared metered amount/units; no rate/report verification; nothing forces payment. Documented as ledger-only limitation |
| C-03 | Medium | **Fixed** | `ModelRegistry.deactivate` clears coverage + declarations (emits `CoverageCleared`/`LicensesCleared`/`ManifestDeactivated`); test added |
| C-04 | Medium | **Fixed** | Historical helpers enforce status/window/source as applicable; `wasLicensedAt == wasValidAt`; `wasLicensedThroughout` full period check; tests added |
| C-05 | Medium | **Fixed** | `verify_sources.py` passes API key only via child env `ETHERSCAN_API_KEY`; never printed/argv; clean missing-field errors |
| C-06 | Medium | **Fixed** | Encoding module table and CLI `hash` help now show exact `ailr:v1:<type>:` prefixed formulas |
| C-07 | Medium | **Fixed** | `post_deploy` sets `roles_ok=false` and fails on `hasRole` RPC errors (no false success) |
| C-08 | Low/Med | **Partial** | CLI/TUI now report `coverageValid` (`isCoverageValid`); vault inspection and descriptor `royaltyVault`/`admin` still absent |
| C-09 | Low | **Fixed** | Setup module doc now accurately says only managed deployment vars are overridden/removed |
| C-10 | Low | **Partial** | Test now cross-checks built-in USDC addresses against `script/Deploy.s.sol`; addresses still duplicated in Rust/Solidity |
| C-11 | Low | **Residual (ops)** | Manual `forge script` simulation still writes descriptor; wizard `DescriptorBackup` protects; docs warn |
| C-12 | Low | **Residual** | No ERC-721 `tokenURI` override; Work tokens soulbound but not EIP-5192 |
| C-13 | Low | **Fixed** | TUI scroll clamp uses `Paragraph::line_count(width)` (ratatui `unstable-rendered-line-info` feature); no dedicated wrap UI test |
| C-14 | Low | **Fixed** | Empty `declareLicenses([])` no-op; `clearCoverage` no-op if zero; deactivate clears both; test added |
| C-15 | Low | **Residual** | Payment token validated by `code.length > 0` only; not ERC-20 probed |
| C-16 | Low | **Residual (documented)** | Offer token and vault `paymentToken` can differ; docs warn to check both/trust offer token |
| C-17 | Low | **Partial/Fixed** | Duplicate `@notice` and stale Time comment fixed; build-stage metadata bytecodeHash not pinned |
| C-18 | Low | **Fixed** | `DescriptorBackup::restore` returns `Result`, errors propagated/attached to forge errors; tests updated |
| C-19 | Info | **Accepted** | Known design limits (no external audit, no duplicate detection, no splits/resale/refunds/fiat/indexer, etc.) |
| C-20 | Low | **Fixed / partial** | `env_bool` case-insensitive (`parse_bool_value`) + test; Hoodi added to testnet list; noninteractive `--yes` live warning remains intentional automation |
| C-21 | Low/Med | **Fixed** | `MockUSDC.decimals()` returns 6 (matches USDC); test added |
| C-22 | Low/Med | **Residual (documented)** | Root registration remains permissionless/immutable; root-squatting warning added to README/contracts docs |
| C-23 | Info/ops | **Accepted (documented)** | Renouncing admin leaves no DEFAULT_ADMIN_ROLE anywhere; warned in README/operations/setup messages |

---

## Fixed findings (evidence)

### F-01 — Zero address is never an authorized user
`LicenseRegistry.isAuthorizedUser` now begins `if (who == address(0)) return
false;`. Regression: `AuditFollowup4Test.testF01_isAuthorizedUserRejectsZeroAddress`.

### F-02 — Exclusive `validTo` semantics consistent everywhere
`_isLive`, `_isActive` and `wasValidAt`/`_wasValidAt` require `now/ts < validTo`
when `validTo != 0`; grant/offer creation still rejects `validTo <= now` and zero
windows; `RoyaltyVault.payLicense` keeps half-open period bounds (`periodStart >=
validFrom`, `periodEnd <= validTo`), which is now the same `[validFrom, validTo)`
convention. Existing tests updated (`test_wasValidAtAnswersHistoricalQuestions`,
fuzz `testFuzz_wasValidAtMatchesWindowForActiveGrant`) and
`testF02_validToIsExclusiveAndSettleable` added.

### F-03 — ERC-721 self-transfer is a no-op
`LicenseRegistry._update` returns after `super._update` when `from != 0 && from ==
to`, emitting only the standard `Transfer(from, to, tokenId)` and preserving
owner/rental history and events. Regression: `testF03_selfTransferIsNoOp`.

### F-04 — Offer expiry boundary symmetric (exclusive)
`acceptOffer` now rejects when `now >= offerExpiresAt`; `createOffer` already
rejected `<= now`. Regression: `testF04_offerExpiryBoundaryIsExclusive`.

### F-05 — TUI worker survives config errors and retries
`worker.rs` no longer returns from the task on `load_deployment` /
`contracts()` / RPC-URL errors. Every `Connect`/`Fetch` goes through
`connect_from_config`/`fetch_from_config`, which re-read descriptors and parses
the URL; failures become `ConnectionFailed`/`Item{Err}`. `event_loop` surfaces
send failures in status. Test:
`worker::tests::worker_stays_alive_after_config_error_and_retries`.

### F-06 — O(log n) interval history lookups (residual storage growth)
Both `WorkRegistry` and `LicenseRegistry` now maintain sorted interval arrays and
use `_startedCount` binary search in `_coversInstant`, `_coversRange`,
`_grantActiveAt`, `_coversHistory`. Query gas is O(log n) instead of O(n).
Storage still grows linearly with dispute/reinstate or re-rent cycles by trusted
roles/holders (bounded only by gas of the action itself); that residual is
documented. Test: `testF06_historyQueriesWithManyIntervals` (12 cycles).

### F-08 — `grantOf` unknown-id consistency
`grantOf` reverts `UnknownGrant(tokenId)` for `tokenId == 0 || > _nextId`.
`RoyaltyVault.payLicense` prechecks `licenseRegistry.exists` to preserve its
`UnknownLicense` error; `registry-cli`/TUI check `exists` before `grantOf`.
Regression: `testF08_grantOfRevertsForUnknownIds`.

### C-03 / C-14 — Manifest deactivate/declare/clear semantics
`ModelRegistry.deactivate` now clears coverage (emit `CoverageCleared` if set),
clears declarations (`_clearLicenses`, emits `LicensesCleared` if non-empty), then
emits `ManifestDeactivated`. `declareLicenses` with empty array returns after
operator/active checks without touching coverage. `clearCoverage` returns without
event if coverage is already zero. Tests:
`testC03_deactivateClearsStaleCoverageAndDeclarations` plus existing ModelRegistry
tests.

### C-04 — Historical helpers hardened
- `wasActiveThroughout` rejects `e <= s`, status `None`/`Voided`, `s < validFrom`,
  `e > validTo`; requires active interval coverage.
- `wasValidAt` and `wasLicensedAt` share `_wasValidAt` (status/window/active
  interval/source verification; `validTo` exclusive).
- `wasLicensedThroughout` checks status/window/active interval/source throughout.
Tests: `testC04_historicalHelpersEnforceWindowAndStatus`,
`testF02_validToIsExclusiveAndSettleable`, `testF06_historyQueriesWithManyIntervals`.

### C-05 — `verify_sources.py` secret handling
API key is passed only through `env["ETHERSCAN_API_KEY"]` for the `forge` child;
never added to argv or printed. Descriptor read validates required fields and
reports clean errors. Manually verified with `ETHERSCAN_API_KEY=SUPERSECRET123
--dry-run`: output had 4 commands and did not contain the secret. No Python unit
tests yet (residual testing gap).

### C-06 — Hash documentation/help corrected
`crates/encoding/src/lib.rs` module table and `registry-cli` hash help now state
the exact domain-prefixed formulas (`ailr:v1:deed:` etc.). No runtime hash change
(golden tests still pass).

### C-07 — `post_deploy` fails on `hasRole` RPC errors
Any `Err` in the 8 role `hasRole` calls sets `roles_ok = false` and prints
`[FAIL]`; the wizard aborts before the success line / next steps. Unit test with
mock provider still absent (manual/CI gap).

### C-08 — Partial: coverage validity exposed; vault inspection remains
`IModelRegistry` mirror includes `isCoverageValid`; `registry-cli manifest` and
the TUI manifest detail now print `coverageValid`. Deployment descriptor model
still ignores `royaltyVault`/`admin`, and no vault view/command exists; noted as
remaining tooling gap.

### C-09 / C-10 / C-13 / C-18 / C-20 / C-21
- `setup.rs` module doc aligned with `plan_env` behavior.
- `known_tokens_match_deploy_script_defaults` now reads `script/Deploy.s.sol` and
  checks each address string (duplication remains).
- TUI detail scroll uses `Paragraph::line_count(inner.width)`; `ratatui` feature
  `unstable-rendered-line-info` enabled in `crates/cli/Cargo.toml`.
- `DescriptorBackup::restore` returns `Result<()>`; restore failures are
  propagated/attached to errors; unit test updated.
- `env_bool` uses `parse_bool_value` (case-insensitive true / "1"); test added;
  `is_testnet_chain` includes Hoodi 560048 too.
- `MockUSDC.decimals()` returns 6; test `testC21_mockUsdcHasSixDecimals`.

---

## Residual / accepted items (not silently fixed)

### C-01 / C-02 — High design: metered payments are declared, not verified
`RoyaltyVault.payLicense` accepts caller-supplied `amount`, `units` and
`reportHash` with validation of time/active/source/payer but no rate or report
verification; nothing forces a licensee to call `payLicense`; no escrow/refunds/
fiat rails. Treat `UsagePaid` as "payer declared/paid X for Y units for period P".
These are core design choices requiring product/legal/off-chain enforcement or a
new protocol version if on-chain enforcement is desired.

### F-07 / C-16 — Offer token trust and token mismatch
Offer grantors choose any ERC-20; a malicious token can spoof `balanceOf` deltas
and grief acceptors. The delta check only protects against honest fee-on-transfer
tokens. Offers can also use a different token than `RoyaltyVault.paymentToken`.
Acceptors must verify token addresses/trust; docs and README/contracts explain
this. No token allowlist was added (would change deployment/trust model).

### C-11 — Manual simulation writes descriptor
`Deploy.s.sol` still writes `deployments/<chainId>.json` during simulation; the
guided setup's `DescriptorBackup` cleans/restores it, but direct manual `forge
script` dry runs leave a simulated file that blocks the next run unless
`OVERWRITE_DEPLOYMENT=true`. Documented as operational footgun.

### C-12 / C-15 / C-17 residual
- No ERC-721 `tokenURI` override; Work tokens are soulbound via custom `_update`
  revert and do not implement EIP-5192 `locked()`.
- `PAYMENT_TOKEN` validation is code-presence only (no ERC-20 behavior probe).
- `foundry.toml` does not pin metadata/bytecodeHash stage settings (C-17
  residual); duplicate NatSpec and stale Time year comment were fixed.

### C-22 — Root squatting
`registerWorksRoot` remains permissionless first-come-first-served with immutable
owner; a squatted/voided root cannot be re-registered for the same deterministic
work-id set. Verifier gate blocks licensing by the squatter, but legitimate
collective recovery is not possible without a protocol change (e.g., root
re-registration for voided roots, owner salt, or verifier co-signature). Warning
added to contracts/README and this file.

### C-23 — `RENOUNCE_ADMIN=true` leaves no admin
`Deploy.s.sol` renounces `DEFAULT_ADMIN_ROLE` and all bootstrap roles from the
deployer after handover; handover addresses receive only specialized roles. No
account can grant/revoke roles afterward; a lost handover key cannot be replaced.
Documented in README/operations/setup output; use secure multisig/keys and renounce
only if permanent immutability is intended.

### F-09 — ERC-4907 owner-only `setUser`
Intentional (M3 security fix): interface advertised but approved operators cannot
rent. Documented in code comment and docs; strict ERC-4907 integrators may
expect otherwise.

### C-19 — Accepted known limitations
No external audit; no duplicate-content detection on-chain; no on-chain royalty
splits; no resale royalty; no refunds/escrow; no scope-term enforcement; no
fiat/KYC/tax; no indexer/web UI/marketplace; MockUSDC has open mint and is
test-only; roles trusted; no admin rescue/pause/upgrade.

---

## Verification method

- Read all contracts, scripts, Rust modules, tests and configs; compared every
  AUDIT-FOLLOWUP-4 finding against the working tree.
- Added `test/AuditFollowup4.t.sol` (9 regression tests) and Rust
  worker/`parse_bool_value` tests; updated semantics tests.
- Ran full gates after fixes: `forge fmt --check`, `forge build --sizes -D
  warnings`, `forge lint -D warnings`, `forge test --summary` (131), `cargo fmt --
  --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test
  --workspace --offline` (55), and manual `verify_sources.py --dry-run` secret
  check.
- No external audit or formal verification has been performed.
