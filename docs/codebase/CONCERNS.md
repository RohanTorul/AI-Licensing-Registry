# Code Review Notes — Observations & Concerns

This file records issues noticed while reading the entire codebase for the
documentation task. **No contract, script, Rust source or test file was changed.**
Nothing here is fixed; it is a prioritized handoff list for maintainers and
implementers.

Severity labels are editorial:
- **High** — substantive product/security/compliance risk in real use.
- **Medium** — real defect/risk or meaningful trust/UX trap; should be resolved
  or explicitly accepted before production use.
- **Low** — minor correctness/robustness, maintenance or documentation drift.
- **Info** — deliberate design limitation or integration caveat worth knowing.

The four internal audits (`AUDIT*.md`) already document many historical findings
and deliberate limits; repeat items here are marked as known limitations only
where needed for orientation.

---

## Summary table

| ID | Severity | Area | Finding |
|---|---|---|---|
| C-01 | High | Payments / compliance | Metered payment amount & units are payer-declared; no on-chain rate/amount enforcement and no report verification |
| C-02 | High | Payments / compliance | Nothing forces a lab to report/pay usage; no enforcement, escrow, refunds or fiat rails in the repo |
| C-03 | Medium | ModelRegistry | `deactivate` leaves `coverageUid` and declarations stored and emits no `CoverageCleared`; raw getters/CLI/TUI can show stale coverage alongside `active=false` |
| C-04 | Medium | API semantics | `LicenseRegistry.wasActiveThroughout` ignores grant validity window/source; `wasLicensedAt/Throughout` ignore grant status/window — easy integrator traps (vault combines checks correctly) |
| C-05 | Medium | Operations script | `verify_sources.py --dry-run` includes `ETHERSCAN_API_KEY` in the printed command if the env var is set |
| C-06 | Medium | Documentation drift | `crates/encoding` module table and CLI help describe raw `keccak256(text/canonical JSON)` but implementation/tests include `ailr:v1:<type>:` prefixes |
| C-07 | Medium | Rust wizard | `post_deploy` treats a failed `hasRole` RPC call as a warning and still prints `[ok] ... roles ... verified` / returns Ok |
| C-08 | Low/Medium | Tooling | Rust CLI/TUI descriptor ignores `royaltyVault`/`admin`; TUI/CLI cannot inspect vault accrued/withdrawals or explicit `isCoverageValid` |
| C-09 | Low | Rust wizard | Module doc says unrelated inherited env vars are removed from `forge` child, but `plan_env` only overrides/removes 10 deployment variables; other env vars are inherited |
| C-10 | Low | Maintenance | Built-in USDC addresses duplicated in `Deploy.s.sol` and `setup.rs`; tests repeat constants without cross-checking the script |
| C-11 | Low | Operations | `Deploy.s.sol` writes a simulated deployment descriptor when run without `--broadcast`; manual dry runs can leave a fake descriptor that blocks the next run (wizard guards via `DescriptorBackup`) |
| C-12 | Low | Integrations | ERC-721 `tokenURI` is not implemented (empty); Work `metadataURI`/grant hashes must be read via contract getters; Work tokens are soulbound but not EIP-5192 |
| C-13 | Low | TUI | Detail pane scroll clamp uses logical line count, not wrapped display rows; small/narrow terminals may not reach bottom of long wrapped rows |
| C-14 | Low | ModelRegistry | `clearCoverage` allows inactive manifests and emits `CoverageCleared` even when coverage already 0 |
| C-15 | Low | Payments/ERC-20 | Deploy script/setup validate only `PAYMENT_TOKEN.code.length`, not ERC-20 compliance; a contract with code but no ERC-20 interface deploys and later fails |
| C-16 | Low | Eligibility nuance | Offer token (any ERC-20) and vault usage token (one immutable token) can differ; no on-chain link prevents mismatched settlements |
| C-17 | Low | Maintenance | Duplicate NatSpec `@notice` lines in `LicenseRegistry.supersede` and `isWorkCovered`; `Time.sol` comment references 2024 |
| C-18 | Low | Operations | `DescriptorBackup::restore` ignores I/O errors; failed write/remove could silently leave stale descriptor |
| C-19 | Info | Known limits | No external audit; no duplicate-content detection on-chain; no on-chain royalty splits; no resale royalty; no refunds; no scope-term enforcement; MockUSDC open mint; no automatic payment enforcement |
| C-20 | Low | Operational detail | `is_testnet_chain` list is partial (only 5 listed + custom 31337 etc.); an unlisted testnet is treated as live (safer, but requires typing `DEPLOY`), and `env_bool` is case-specific (`true`/`TRUE`/`1`) |
| C-21 | Low/Medium | Mock token | `MockUSDC` inherits ERC-20 default `decimals() == 18`, while real USDC uses 6 and tests/demo use `1e6`-scaled amounts and print `/1e6` as USDC |
| C-22 | Low/Medium | WorkRegistry roots | `registerWorksRoot` is permissionless and first-come-first-served; there is no reassign/delete, so a front-runner or mistaken registration permanently burns a given root (a voided root still has non-zero owner) |
| C-23 | Info / operational | Roles | `RENOUNCE_ADMIN=true` removes `DEFAULT_ADMIN_ROLE` from the deployer/admin with no replacement admin, making the role set permanently immutable; a lost handover key cannot be replaced |

---

## Detailed notes

### C-01 — High: Metered payment is caller-declared (no rate-card enforcement)

**Where:** `contracts/RoyaltyVault.sol::payLicense` (amount, units, reportHash
parameters), `contracts/Types.sol` / `DESIGN.md` scope `ratePerUnit`,
`docs/FEATURES.md` gap ("Enforceable rate cards & reporting integrity").

**Observed behavior:** `payLicense` requires `amount > 0`, `units > 0`,
`reportHash != 0`, validates time windows, continuous grant/source activity and
payer authorization, transfers `amount`, and credits the amount actually
received to the beneficiary. It **never** checks `amount` against `units`,
`scopeHash`, or any rate, and never checks `reportHash` against a report body.
Any positive `amount`/`units` combination within a valid period is accepted.

**Why it matters:** On-chain "payment" is therefore only enforced as an
accounting/transfer mechanism; a payer can underpay (or overpay) while still
generating a valid-looking on-chain `UsagePaid` receipt. The legal/economic
enforcement of the rate rests entirely off-chain. This is already identified as a
stakeholder gap, but it is the single largest discrepancy between what a
non-technical reader might assume the contract enforces and what it does.

**Recommendation (no code changed):** Decide and document whether the protocol
should (a) keep the ledger-only model and make the limitation explicit in
stakeholder materials/UI, or (b) add on-chain anchors for rate/period schema,
reporter bond/staking, or independent report verification. Until then, treat
`UsagePaid` as "payer reported and paid X for Y units" not "correct royalty per
rate card was proven."

---

### C-02 — High: No automatic usage enforcement / fiat / refund layer

**Where:** repository-wide; `contracts/RoyaltyVault.sol` intentionally has no
`payLicense` trigger besides a caller transaction; `docs/FEATURES.md` P0–P3.

**Observed behavior:** The contracts cannot observe off-chain AI training or
inference usage. A lab can hold a license and never call `payLicense`; nothing in
the repository detects this, forces payment, or handles fiat/cards/invoices/tax/
refunds. `acceptOffer` payments go directly buyer→beneficiary and are final;
revoking or voiding a license later does not refund the upfront price.

**Recommendation:** Implementers need off-chain contracts/audit rights, metering
pipelines, reporting/sampling, fiat payout rails and remedies if adoption is
intended for real artists; document the non-revocable/refund issue explicitly in
licenses or add new versioned contracts if required.

---

### C-03 — Medium: `ModelRegistry.deactivate` leaves stale coverage/declarations

**Where:** `contracts/ModelRegistry.sol::deactivate`, `getManifest`,
`isCoverageValid`, `clearCoverage`; Rust `registry-cli manifest`, TUI manifest
detail.

**Observed behavior:** `deactivate` only sets `active = false` and emits
`ManifestDeactivated`. It does not zero `coverageUid`, clear linked licenses, or
emit `CoverageCleared`. Dynamic views (`isCoverageValid`, `isDeclarationLive`)
return false while inactive and `attestCoverage` reverts `ManifestInactive`, so
the on-chain security behavior is conservative. However:
- Raw `getManifest` still returns a non-zero `coverageUid` and `linkedLicenses`
  still lists declarations;
- `registry-cli manifest` and `registry-tui` print `coverageUid` and linked
  licenses, with `active`/live flags but no explicit "coverage invalid" computed
  via `isCoverageValid`;
- an event-only indexer that saw `CoverageAttested` and does not separately
  check `ManifestDeactivated`/`isCoverageValid` could display stale coverage.

**Recommendation:** Make `deactivate` clear coverage/emit `CoverageCleared`
(and decide whether to clear declarations), or clearly document/query
`isCoverageValid` in tools/indexers. Consider whether permanent deactivation
without reactivation is intended.

---

### C-04 — Medium: Historical helper naming/semantics traps

**Where:** `contracts/LicenseRegistry.sol::wasActiveThroughout`,
`wasLicensedAt`, `wasLicensedThroughout`, `_coversHistory`; used correctly by
`RoyaltyVault.payLicense` which adds window/source checks.

**Observed behavior:**

1. `wasActiveThroughout(tokenId, s, e)` checks only the appended
   `_grantIntervals` for continuous grant-active status. `_grantIntervals` start
   at **mint time**, and the helper does **not** check `validFrom`, `validTo`,
   whether the grant exists/status, or that the work/root was verified. Example:
   a grant minted at `T=0` with `validFrom = T+1000` returns true for
   `wasActiveThroughout(token, 100, 200)` because the interval `[0, open)` covers
   it, even though the grant is not yet usable in that window. Similarly after
   `validTo`, the interval remains open until a status transition, so
   `wasActiveThroughout` can return true for periods past expiry (callers such as
   `payLicense` separately enforce `periodEnd <= validTo`).
2. `wasLicensedAt` / `wasLicensedThroughout` check only that the grant exists
   (status != None) and that the underlying work/root was verified; they do not
   check grant status, revocation, dispute gaps, or validity window. Their NatSpec
   is technically precise ("underlying work/root was Verified") but the names
   invite misuse as a license-validity oracle.

**Why it matters:** External integrators or future modules might rely on these
views alone and mis-handle future-dated/expired grants, dead periods or paused
revoked grants. Current internal use (`RoyaltyVault`) is safe because it combines
`wasActiveThroughout` with explicit window checks, status check and
`wasLicensedThroughout`; `wasValidAt` provides the combined point-in-time check.

**Recommendation:** Document the exact semantics prominently (done in
`architecture.md`/`contracts.md`), and consider bundling window checks into the
interval helpers or adding a `wasUsableThroughout` combined helper/new version.
Add dedicated tests for future-dated/expired `wasActiveThroughout`.

---

### C-05 — Medium: `verify_sources.py --dry-run` can print the API key

**Where:** `script/verify_sources.py` (around `if api_key: cmd +=
["--etherscan-api-key", api_key]` then `print(...)` then `if dry_run: continue`).

**Observed behavior:** If `ETHERSCAN_API_KEY` is set in the environment and the
user runs with `--dry-run`, the printed `forge verify-contract ...` command
includes `--etherscan-api-key <secret>` (and even in non-dry-run the key appears
in process arguments, typical for that CLI flag). CI runs dry-run without the key
so it does not trigger there, but developers/scripts piping output could leak
the key into logs.

**Recommendation:** For dry-run output, omit or mask the API key (or rely on
forge reading `ETHERSCAN_API_KEY` from env for real runs); never echo secrets in
logs.

---

### C-06 — Medium: Documentation drift in encoding docs/CLI help

**Where:** `crates/encoding/src/lib.rs` module-level table (top of file) lists
`deedHash = keccak256(deed text UTF-8 bytes)`, `scopeHash =
keccak256(canonical_json(...))`, etc. without prefixes; implementation
`hash_prefixed` prepends `ailr:v1:deed:` / `scope:` / `manifest:` / `report:`.
`crates/cli/src/main.rs` `HashCommand::Deed` help text says "keccak256 of the
exact deed text (UTF-8)" and `Scope/Manifest/Report` say "keccak256 of the
canonical JSON"; actual CLI prints the domain-prefixed hash. `DESIGN.md` correctly
lists the prefixes.

**Why it matters:** An external integrator implementing hashing from the Rust
doc table or `--help` output would compute a different digest than
`registry-cli hash deed/scope/...` and the chain expects, breaking verification.
Tests (`deed_hashes_match_golden`, etc.) use the prefixed values so the code is
consistent; the doc comment/help strings are the mismatch.

**Recommendation:** Update the doc table and CLI help to state the exact prefixed
formula. (No source changes made in this task.)

---

### C-07 — Medium: `post_deploy` role verification can succeed despite RPC read errors

**Where:** `crates/cli/src/setup.rs::post_deploy`, role loop over 8 checks.

**Observed behavior:** For each `hasRole` call:
- `Ok(actual)`: compares with expected; mismatch sets `roles_ok = false` and
  prints `[FAIL]`;
- `Err(e)`: prints `[warn] {contract} {role}: hasRole call failed: {e}` but
  **does not set `roles_ok = false`**.

After the loop, the script bails only `if !roles_ok`, otherwise prints `[ok]
Contract code and expected role assignments verified.` and returns Ok. If one or
all `hasRole` calls fail due to RPC issues, the wizard can still report success
for "expected role assignments verified" without having verified them (the later
`verify_sources_prompt`/`print_next_steps` still runs).

**Recommendation:** Track RPC failures as verification failures (or abort /
require retry) and only print the success line when all 8 checks returned an
actual boolean matching expectations.

---

### C-08 — Low/Medium: Read-only tooling does not cover RoyaltyVault or coverage validity

**Where:** `crates/cli/src/lib.rs` `Deployment` struct (only chainId,
paymentToken, workRegistry, licenseRegistry, modelRegistry; ignores
`royaltyVault`), `tui/worker.rs::connect` checks code only for those 3
registries; `registry-cli`/`registry-tui` tabs/commands cover works, grants,
offers, manifests only; manifest output prints `coverageUid` without calling
`isCoverageValid`.

**Why it matters:** Operators cannot inspect accrued/withdrawn balances, vault
solvency, paymentToken identity or explicit coverage validity with the shipped
read-only tools. A descriptor with wrong/missing `royaltyVault` still lets CLI/TUI
start (descriptor parser ignores it), and a manifest with revoked/expired
declarations shows `live-for-operator` notes only per-token (TUI) while CLI prints
`NOT live` suffix, but neither prints the aggregate `isCoverageValid` boolean.
Combined with C-03, stale coverage is less visible.

**Recommendation:** Add `royaltyVault`/`admin` fields to the Rust `Deployment`
model, a Vault view/read tab, and coverage-valid flag in manifest outputs; include
vault in endpoint code checks. Not a contract correctness bug.

---

### C-09 — Low: Wizard env isolation does not match module doc

**Where:** `crates/cli/src/setup.rs` module doc lines "removes unrelated
inherited environment variables from that child" vs `plan_env`/`apply_plan_env`.

**Observed behavior:** `apply_plan_env` only sets/removes the specific 10
deployment-related vars (`PRIVATE_KEY`, `ADMIN_ADDRESS`, `PAYMENT_TOKEN`, four
handover addresses, `ALLOW_MOCK_USDC`, `RENOUNCE_ADMIN`,
`OVERWRITE_DEPLOYMENT`). All other inherited env vars (e.g., `RPC_URL`,
`ETHERSCAN_API_KEY`, `FOUNDRY_*`, proxy variables) remain in the `forge` child
environment. `forge` is invoked with explicit `--rpc-url`, so `RPC_URL` should
not affect it, but the doc statement is inaccurate. Passing `PRIVATE_KEY` via
child env is also visible to processes that can inspect the child environment of
the same user (normal for CLI signing workflows); it is not written to disk.

**Recommendation:** Correct the module doc or explicitly clear unrelated env vars
if that was intended. Keep in mind Foundry may need some inherited variables
(e.g., RPC endpoints/proxies/config).

---

### C-10 — Low: Duplicated built-in USDC addresses with no cross-check

**Where:** `script/Deploy.s.sol::_knownPaymentToken`, `crates/cli/src/setup.rs::
known_payment_token`, tests in `setup.rs` (`known_tokens_match_deploy_script_defaults`).

**Observed behavior:** The same 4 addresses for chains 10/8453/42161/84532 are
repeated in Solidity and Rust; the Rust test hardcodes the same addresses rather
than reading `Deploy.s.sol`/compiling a shared fixture. The test name suggests it
checks against the deploy defaults, but it only checks the Rust helper's
constants. A future edit to one place can drift.

**Recommendation:** Single source of truth (generated constants, shared JSON, or
a test asserting both implementations match the fixture). Also note these are
external chain constants; verify before mainnet use.

---

### C-11 — Low: Manual `forge script` simulation writes a descriptor

**Where:** `script/Deploy.s.sol::run` → `_deployAndConfigure` → `_writeDeployment`
unconditionally; `setup.rs` `DescriptorBackup` comment confirms "forge writes it
even without --broadcast".

**Observed behavior:** Running `forge script script/Deploy.s.sol --rpc-url ...`
without `--broadcast` still writes `deployments/<chainId>.json` (with simulated
addresses/startBlock/timestamp). A subsequent real run will fail the
existing-descriptor guard unless `OVERWRITE_DEPLOYMENT=true` (and may overwrite
intentionally). Guided setup handles this with backup/restore; manual script users
may be surprised.

**Recommendation:** Either only write descriptor when broadcasting (checking a
`vm` broadcast indicator is environment-dependent) or document this prominently
(operations.md now warns) and include cleanup in manual dry-run guidance.

---

### C-12 — Low: ERC-721 metadata and EIP-5192 gaps on Work tokens

**Where:** `WorkRegistry` inherits ERC721 but does not override `tokenURI`;
`Types.Work.metadataURI` exists separately. `WorkRegistry` does not implement
IERC5192 (`locked`) even though `_update` makes tokens non-transferable. License
Registry has no `tokenURI` and grants have no URI field.

**Why it matters:** Wallets/marketplaces/explorers calling `tokenURI` get empty
string; off-chain services must read contract-specific fields. Tooling detecting
soulbound tokens via EIP-5192 interface/support will not detect Work tokens as
locked (they simply revert transfers). Not a bug for protocol integrity, but an
interoperability/documentation gap. Could be intentional minimalism.

---

### C-13 — Low: TUI wrapped-line scroll clamp

**Where:** `crates/cli/src/tui/ui.rs::draw_detail`.

**Observed behavior:** `max_scroll = lines.len().saturating_sub(inner.height as
usize)`, then `app.detail_scroll.min(max_scroll)` passed to
`Paragraph::new(...).wrap(Wrap{trim:false}).scroll((scroll,0))`. Because long
values wrap into extra visual rows, the actual display height needed can exceed
`lines.len()`; on narrow/small terminals the clamp can be too small, leaving the
bottom rows unreachable with `]`. On typical terminal sizes (~120×35) prompts/show
content fits or wraps little, so low impact.

**Recommendation:** Use the paragraph's line-count-after-wrap computation (e.g.,
`Paragraph::line_count(width)` or wrap-aware calculation) for max scroll.

---

### C-14 — Low: `clearCoverage` semantics on inactive/zero coverage

**Where:** `contracts/ModelRegistry.sol::clearCoverage`.

**Observed behavior:** Requires only that `_manifest(manifestId)` exists; allows
inactive manifests and emits `CoverageCleared` even when `coverageUid` is
already zero. This is harmless for state but can confuse event consumers
counting "cleared" events (a no-op produces an event). `attestCoverage` requires
active and non-empty live declarations, so clearing is permissive by comparison.

**Recommendation:** Decide whether clearing should require active or non-zero
coverage; if intentional, document for indexers.

---

### C-15 — Low: Payment token validation is code-presence only

**Where:** `script/Deploy.s.sol` `require(cfg.paymentToken.code.length > 0)`;
`crates/cli/src/setup.rs` `has_code` checks; `RoyaltyVault` constructor only
checks non-zero address.

**Observed behavior:** A deployed contract that doesn't implement ERC-20
(balanceOf/transfer/transferFrom) or a wrong contract at an address passes deploy
and setup checks; later `payLicense`/`acceptOffer`/`withdraw` calls fail at
runtime. USDC built-ins are assumed known; custom token selection only checks
code presence. Also offer tokens are validated only at transfer time.

**Recommendation:** Optionally probe ERC-20 calls (name/decimals/balanceOf) in
setup/script based on implementation needs; at minimum warn users to verify token
address/behaviour. Note fee-on-transfer offers will always revert on accept by
design; vault accepts with net credit.

---

### C-16 — Low: Offer token vs vault token mismatch is allowed

**Where:** `LicenseRegistry.OfferParams.token` (any ERC-20) vs
`RoyaltyVault.paymentToken` (immutable single token).

**Observed behavior:** An artist can publish an offer priced in token A (or
accept a direct grant with no payment) while the deployment's vault only accepts
token B for metered usage. There is no on-chain validation that
`Offer.token == RoyaltyVault.paymentToken`. This can be intentional (multiple
payment assets) but creates integration/accounting complexity; docs reflect it.
If intended single-token deployment, a setup/convention check or lint would help.
Not a contract bug.

---

### C-17 — Low: Documentation/comment nits

- `contracts/LicenseRegistry.sol::supersede` has two `@notice` lines
  ("...replaced by a new agreement." and "...replaced by a specific successor
  grant."); `isWorkCovered` has two `@notice` lines (old and new doc).
- `contracts/libraries/Time.sol` comment says "Unix timestamps (~1.7e9 in 2024)";
  harmless stale year.
- `contracts/interfaces/IERC4907.sol` comment lists interface id `0xad092b5c`;
  code computes via `type(IERC4907).interfaceId` (consistent in Solidity);
  `IERC5192` comment `0xb45a3c0e` similarly design/reference.
- `crates/cli/src/tui/model.rs` `fmt_ts` returns `(none)` for zero; worker uses
  `fmt_ts_or` for fields with different zero labels; okay.
- The video/storyboard artifacts (docs/video) hard-code explanatory display
  strings and captured local demo values; they are documentation, not executable
  protocol logic, and not re-validated at runtime.

---

### C-18 — Low: `DescriptorBackup::restore` ignores errors

**Where:** `crates/cli/src/setup.rs::DescriptorBackup::restore`.

**Observed behavior:** `std::fs::write`/`remove_file`/`remove_dir` results are
discarded (`let _ = ...`). If removal/write fails (permissions/disk), setup may
continue reporting nothing broadcast while a simulated descriptor remains (or
old descriptor not restored), potentially causing the anti-overwrite guard to
block a retry or leaving misleading data.

**Recommendation:** Return/log errors from restore; fail loudly if cleanup fails.

---

### C-19 — Info: Known deliberate limitations (not defects)

Already documented in `contracts/README.md`, `DESIGN.md`, `docs/FEATURES.md`,
`SECURITY.md` and README:

- **Not independently audited** (internal audits only); see audit reports.
- **No on-chain duplicate-content detection**: same asset can be claimed twice
  by different keys; verifier gate is the only defence.
- **Metering/reporting is not verifiable on-chain**; no forced payment (C-01/C-02).
- **No on-chain revenue splits**: one beneficiary per grant; collectives settle
  off-chain or use a treasury beneficiary.
- **No resale royalty** (EIP-2981 not implemented); transferable grants can be
  resold without further pay to grantor.
- **No refunds/escrow**; upfront payments final; revocation/void does not return
  funds.
- **No scope-term enforcement**: uses/territory/sublicensing/rate live in hashed
  off-chain JSON; only exclusive-not-rentable is enforced.
- **No fiat on/off-ramp**, KYC/AML/tax/invoicing/legal wrapper in repo.
- **No indexer/web UI/marketplace** in repo.
- **No verification of EAS/attestation contents**; UIDs are opaque; verifier/
  auditor role keys trusted.
- **MockUSDC has unrestricted mint** and is test-only; deploy guard allows only
  chain 31337 with explicit `ALLOW_MOCK_USDC=true`, so never set that on a real
  deployment chain (and understand private chains with id 31337 are still test
  environments).
- **Roles are trusted keys**; can suspend/void/verify/clear coverage/reassign
  roles; cannot move vault funds, edit deed/scope hashes, delete history, or
  upgrade contracts.
- **No admin rescue / pause / upgrade**; direct transfers to vault unrecoverable;
  beneficiary must be able to withdraw (if contract).
- **Unsupported/unlisted testnets**: setup's `is_testnet_chain` list covers only
  chain 31337, 84532, 11155111, 17000, 421614, 11155420; any other chain
  (including custom testnets) is treated as live and requires typing `DEPLOY`.
  That is fail-safe but may surprise custom-chain testers. `env_bool` only accepts
  exact `"true"`, `"TRUE"` or `"1"` (not `"True"`).

---

### C-20 — Low: Operational edge cases

- `setup.rs` `env_bool` is case-specific as noted; use lowercase `true`/`1`.
- `setup.rs` non-interactive mode `--yes` on a live chain broadcasts with a
  printed warning, no typed confirmation; intended for automation but operators
  should guard invocation.
- `Deploy.s.sol` `deployedAt` is the execution block timestamp at write time
  (post-stopBroadcast simulation), not necessarily the exact on-chain receipt
  timestamp of the first transaction; `startBlock = block.number + 1` is an
  estimate. Treat descriptor metadata as advisory; confirm on-chain block numbers
  via explorer/RPC.
- `registry-cli` inspection prints raw timestamps while TUI formats UTC; compare
  accordingly. `registry-cli grant` does not show `isActive` reason/rental
  details; use direct contract calls or TUI for more fields.
- `registry-cli manifest` and TUI do not call `isCoverageValid`; see C-03/C-08.

### C-21 — Low/Medium: MockUSDC decimals mismatch with real USDC

**Where:** `contracts/mocks/MockUSDC.sol` (inherits OpenZeppelin `ERC20` without
overriding `decimals()`), `test/*.sol` amounts such as `750e6`/`1000e6` and
`Demo.t.sol` logging `balanceOf(...) / 1e6`.

**Observed behavior:** OpenZeppelin `ERC20` default `decimals()` is **18**, but
real USDC uses **6** decimals. The tests and demo uses 6-decimal-style raw units
and labels them USDC (e.g., `750e6` shown as "750 USDC"). Protocol contracts
treat amounts as raw base units so internal accounting is consistent, but local
Anvil/UI/wallet displays for MockUSDC will show 18 decimals, and human-scale
interpretation differs from real USDC deployments. The demo video's "750 mUSDC"
and "850 mUSDC" are narrative labels of raw test units.

**Recommendation:** Override `decimals()` to return 6 in `MockUSDC` (matching
intended USDC semantics) or clearly document the 18-decimal discrepancy in test
and demo docs; either way, integrators should read token decimals before display.

---

### C-22 — Low/Medium: Works-root registration can be squatted or permanently burned

**Where:** `contracts/WorkRegistry.sol::registerWorksRoot`,
`disputeWorksRoot`, `adjudicateWorksRoot`; `_worksRoots[root].owner` is never
cleared or reassigned.

**Observed behavior:** `registerWorksRoot(root, metadataURI)` is permissionless
and only rejects an already-registered root (`owner != 0`). `root` is a
deterministic Merkle root over work ids (`leafFor(workId)` has no nonce/owner
salt), so a specific work set has a fixed root. An attacker (or an accidental
registration by someone else) can register the root first with themselves as
owner. The verifier can dispute it and the arbiter can void it, but the root's
`owner` remains the non-zero attacker/mistaken address forever; there is no
function to delete or transfer a root registration, and re-registering the same
root always reverts `WorksRootAlreadyRegistered`. The legitimate collective
cannot use that root and cannot compute a different root for the exact same work
id set (would need a different work set/id).

`stake`/fees are not required and no ownership proof is verified before setting
owner (only verifier attestation enables licensing), so squatting costs only gas;
the verifier gate prevents the squatter from licensing, but the DoS on the
legitimate root remains.

**Recommendation:** Consider a root registration/recovery path (e.g., voided
roots can be re-registered by a new owner after arbiter action, or include an
owner/nonce in root metadata/leaves, or require a verifier co-signature at
registration). At minimum document this griefing risk for collective users. Not
changed in this task.

### C-23 — Info / operational: `RENOUNCE_ADMIN=true` leaves no admin at all

**Where:** `script/Deploy.s.sol::_renounceAllBootstrapRoles`, `setup.rs`
handover/renounce flow and post-deploy notes; README deployment guidance.

**Observed behavior:** Constructors grant `DEFAULT_ADMIN_ROLE` only to
`ADMIN_ADDRESS` (which must equal the deployer for handover/renounce). Handover
vars grant only the specialized roles (`VERIFIER`, `ARBITER`, `DISPUTER`,
`AUDITOR`), **not** `DEFAULT_ADMIN_ROLE`. `RENOUNCE_ADMIN=true` then calls
`renounceRole(DEFAULT_ADMIN_ROLE, deployer)` on all three AccessControl
contracts together with the specialized roles. Afterward **no account holds
`DEFAULT_ADMIN_ROLE`** on WorkRegistry, LicenseRegistry or ModelRegistry, so no
role can ever be granted or revoked again. The specialized roles remain
functional forever on their assigned addresses; if a handover key is lost or
compromised, there is no replacement mechanism. `setup.rs` prints a note ("After
handover the deployer/admin will hold no roles") and post-deploy checks
`admin_expected = false`; docs mention renouncing, but the permanent
immutability/lost-key consequence is easy to miss.

**Recommendation:** Make this explicit in deployment runbooks/UI (strong
warning: roles become immutable; use secure multisigs/keys; consider keeping a
multisig as `ADMIN_ADDRESS` instead of or before renouncing). This appears to be
an intentional decentralization choice ("no admin keys"), not a code bug, but it
is operationally high-stakes.

---

## Verification method

- Read every file under `contracts/`, `script/`, `crates/`, `test/`,
  `.github/workflows/`, plus `foundry.toml`, `Cargo.toml`, `.env.example`,
  `.gitignore`, README/DESIGN/SECURITY/FEATURES/audit docs.
- Ran `forge test --summary` (122 passed) and `cargo test --workspace` (53
  passed) in the current environment to confirm baseline counts.
- Cross-checked findings against code locations rather than modifying anything.
- Documentation output lives in `docs/codebase/`; source files were left
  untouched.
