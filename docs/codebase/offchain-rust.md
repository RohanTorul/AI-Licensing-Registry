# Off-Chain Rust Tooling

The Rust workspace contains two crates:

| Crate | Path | Outputs |
|---|---|---|
| `ailr-encoding` | `crates/encoding` | Canonical JSON + domain-separated hash helpers + Merkle tree/proof builder (library only) |
| `ailr-cli` | `crates/cli` | Shared client library + `registry-cli` binary (inspect/hash/setup) + `registry-tui` binary |

> **Explanation — Rust workspace / Cargo**
> A Cargo workspace is a collection of crates (Rust packages) that share one
> `Cargo.lock` and build directory. `Cargo.toml` at the repository root lists
> members `["crates/encoding", "crates/cli"]`, common package metadata
> (`version 0.1.0`, `edition 2021`, `license MIT`), and a release profile
> (`opt-level = 3`, thin LTO, strip symbols). Build/test commands (`cargo build`,
> `cargo test`) operate on all workspace members. `ailr-cli` uses
> `default-run = "registry-cli"` so `cargo run` runs the CLI rather than the TUI.

Dependencies (from `Cargo.toml` files): `alloy-primitives`, `alloy-provider`
(reqwest + rustls TLS), `alloy-contract`, `alloy-sol-types`,
`alloy-signer-local`, `anyhow`, `clap` (derive + env), `crossterm`, `ratatui`,
`serde`/`serde_json`, `tokio` (macros, rt-multi-thread), `thiserror`.

> **Explanation — JSON-RPC / provider / Alloy**
> An EVM node exposes JSON-RPC methods (e.g., `eth_chainId`, `eth_getCode`,
> `eth_call`, `eth_getBalance`). Alloy is a Rust Ethereum library: `Provider` is
> the HTTP client, `sol!` generates Rust types/ABI bindings from Solidity
> signatures, and `ProviderBuilder::new().connect_http(url)` creates a provider.
> A read-only `eth_call` executes a contract view without a transaction, account
> or gas payment; AILR's inspector tools only use such read calls.

---

## 1. `crates/encoding` — `ailr-encoding`

Source: `crates/encoding/src/lib.rs`.

### Errors

```rust
pub enum Error {
    EmptyTree,
    DuplicateWorkId(U256),
    NonIntegerNumber,
    Json(serde_json::Error),
}
```

`Result<T> = std::result::Result<T, Error>`.

### Constants and exact hash formulas

The implementation uses `keccak256` from `alloy_primitives` and four domain
prefixes:

| Constant | Value | Used by |
|---|---|---|
| `DOMAIN_DEED` | `"ailr:v1:deed:"` | `deed_hash` |
| `DOMAIN_SCOPE` | `"ailr:v1:scope:"` | `scope_hash` |
| `DOMAIN_MANIFEST` | `"ailr:v1:manifest:"` | `manifest_hash` |
| `DOMAIN_REPORT` | `"ailr:v1:report:"` | `report_hash` |

`hash_prefixed(domain, payload)` concatenates `domain.as_bytes()` then
`payload.as_bytes()` and returns `keccak256` of that buffer.

The module-level table in `crates/encoding/src/lib.rs` and the `registry-cli
hash` help text now document these exact domain-prefixed formulas. Always hash
via the library functions or `registry-cli hash` to avoid manually omitting the
prefixes.

### Public API

| Function | Behavior |
|---|---|
| `canonical_json<T: Serialize>(&T) -> Result<String>` | Serializes to `serde_json::Value`; recursively rejects JSON numbers that are not integer (`i64`/`u64`); returns sorted-key, whitespace-free JSON string |
| `hash_utf8(&str) -> B256` | Raw `keccak256(text.as_bytes())` (no domain prefix; used as a primitive/test) |
| `deed_hash(&str) -> B256` | Prefix `ailr:v1:deed:` + exact UTF-8 bytes of deed text |
| `scope_hash<T: Serialize>(&T) -> Result<B256>` | Prefix `ailr:v1:scope:` + canonical JSON of scope object |
| `manifest_hash<T: Serialize>(&T) -> Result<B256>` | Prefix `ailr:v1:manifest:` + canonical JSON of manifest object |
| `report_hash<T: Serialize>(&T) -> Result<B256>` | Prefix `ailr:v1:report:` + canonical JSON of usage report object |
| `work_leaf(U256) -> B256` | `keccak256(keccak256(work_id.to_be_bytes::<32>()))` — matches Solidity `leafFor`/`abi.encode(workId)` |
| `hash_pair(B256, B256) -> B256` | Concatenate the two 32-byte hashes in lexicographically sorted order (`a < b`), `keccak256(sorted bytes)` — matches OpenZeppelin sorted-pair Merkle hashing |
| `build_merkle_tree(&[U256]) -> Result<MerkleTree>` | Sort ids ascending, reject empty (`EmptyTree`), reject duplicates (`DuplicateWorkId`), build levels pairing nodes left-to-right, promote odd last node unchanged, record proofs per sorted leaf |
| `proof_root(B256, &[B256]) -> B256` | Fold `hash_pair` over proof siblings starting from leaf |
| `verify_proof(B256, &[B256], B256) -> bool` | `proof_root(...) == expected_root` |

Types: `MerkleLeaf { work_id: U256, leaf: B256, proof: Vec<B256> }`;
`MerkleTree { root: B256, leaves: Vec<MerkleLeaf> }`. `leaves` are in sorted
ascending `work_id` order, not input order.

### Canonical JSON rules

- Objects: keys sorted lexicographically by Rust `str` ordering (byte order);
  rendered as `"key":value` with no spaces.
- Arrays: element order preserved, comma-separated, no spaces.
- Strings: JSON-escaped via `serde_json::to_string`.
- Booleans/null: `true`/`false`/`null`.
- Numbers: only integers allowed by `validate_integers`; `serde_json::Value`
  deserialization of a float (e.g., `0.0004`) yields a non-integer Number and is
  rejected with `NonIntegerNumber`. Use strings (e.g., `"0.0004"`) or integers.
- Note that the input is first converted via `serde_json::to_value`, so duplicate
  keys in an externally parsed JSON object are already collapsed by serde_json's
  parser to the last value; the encoder itself receives a map.

### Golden-vector tests (16 tests)

The module tests include constants `G_DEED`, `G_DEED_SIMPLE`, `G_SCOPE`,
`G_SCOPE_SIMPLE`, `G_MANIFEST`, `G_REPORT`, leaves for 1/2/3/7/9, roots for
`[7,9]`, `[1,2,3]`, `[10,20,30,40,50]`, proof 3, etc. Tests cover deed/scope/
manifest/report hashes, canonical key sorting, work leaves, trees (2 leaves,
odd promotion 3 leaves, 5 leaves, single leaf, order independence), rejection of
empty/duplicate ids, wrong root/tampered proof, float rejection, and distinct
domain hashes for identical payloads.

---

## 2. `crates/cli` — shared library (`ailr_cli`)

Source: `crates/cli/src/lib.rs`; `crates/cli/src/main.rs` (`registry-cli`),
`crates/cli/src/bin/registry-tui.rs`, `crates/cli/src/tui/*`,
`crates/cli/src/setup.rs`.

### 2.1 Hand-written ABI mirrors (`sol!`)

`lib.rs` defines Rust structs with `sol!` matching contract return structs:

- `Work`: `claimant address`, `contentHash bytes32`, `metadataURI string`,
  `verificationUid bytes32`, `status uint8`, `claimedAt uint64`,
  `verifiedAt uint64`, `terminatedAt uint64`.
- `Grant`: `workId uint256`, `worksRoot bytes32`, `grantor address`,
  `beneficiary address`, `deedHash bytes32`, `scopeHash bytes32`,
  `validFrom uint64`, `validTo uint64`, `mintedAt uint64`, `revokedAt uint64`,
  `transferable bool`, `exclusive bool`, `status uint8`, `supersededBy uint256`.
- `Offer`: `grantor`, `beneficiary`, `token`, `workId`, `worksRoot`, `deedHash`,
  `scopeHash`, `licenseValidFrom`, `licenseValidTo`, `offerExpiresAt`, `price`,
  `transferable`, `exclusive`, `status`, `acceptedBy`, `acceptedGrantTokenId`.
- `Manifest`: `operator`, `manifestHash`, `manifestURI`, `coverageUid`,
  `publishedAt`, `active`.

Generated interfaces (`#[sol(rpc)]`) expose only read views:

- `IWorkRegistry`: `getWork(uint256)`, `totalClaims()`.
- `ILicenseRegistry`: `grantOf`, `isActive`, `exists`, `ownerOf`,
  `isAuthorizedUser`, `offerOf`, `totalGrants`, `totalOffers`.
- `IModelRegistry`: `getManifest`, `linkedLicenses`,
  `isCoverageValid`, `totalManifests`.

`sol_structs_match_compiled_artifacts` (in `main.rs` tests) reads compiled ABI JSON
from `out/<Contract>.sol/<Contract>.json`, extracts function output tuple
component types/names, and compares against the Rust `SolStruct::eip712_encode_type`
string for `Work` (`WorkRegistry.getWork`), `Grant`/`Offer`
(`LicenseRegistry.grantOf`/`offerOf`), and `Manifest`
(`ModelRegistry.getManifest`). If `out/` is absent it panics unless
`SKIP_ABI_DRIFT_CHECK` is set. CI runs `forge build` before `cargo test` so the
check executes.

> **Explanation — ABI / ABI drift**
> The Application Binary Interface (ABI) describes how function calls/events and
> struct return values are encoded in EVM calldata/return data. The Rust `sol!`
> types are hand-mirrored from Solidity; if someone changes a Solidity struct
> field order/type/name without updating Rust, decoding would break. The ABI
> drift test prevents that silent mismatch by comparing the compiled Solidity
> ABI (from `out/`) with Rust's generated struct signature.

### 2.2 Status arrays

`WORK_STATUS = ["None","Claimed","Verified","Disputed","Voided"]`,
`GRANT_STATUS = ["None","Active","Revoked","Disputed","Voided","Superseded"]`,
`OFFER_STATUS = ["None","Open","Accepted","Cancelled"]`.
`status_name(names, status)` returns the mapped name or `"Unknown"` if out of range.

### 2.3 Deployment descriptor loader

`Deployment` (serde camelCase) fields:

- `chain_id: u64` ← `chainId`
- `payment_token: String` ← `paymentToken` (`#[serde(default)]`,
  `#[allow(dead_code)]`; optional and not exposed in parsed contract helpers — a
  descriptor without `paymentToken` still parses for the read-only tools)
- `work_registry: String` ← `workRegistry`
- `license_registry: String` ← `licenseRegistry`
- `model_registry: String` ← `modelRegistry`

It ignores unknown JSON fields (including `royaltyVault`, `admin`, `deployer`,
`mockPaymentToken`, `startBlock`, `deployedAt`). See `CONCERNS.md` for the tooling
gap this implies.

`load_deployment(dir, chain_id)`:
- Reads `dir/<chainId>.json` (error includes path).
- Parses JSON (error includes path).
- Checks `dep.chain_id == chain_id`; mismatch is an error.
`Deployment::contracts()` parses the three addresses with contextual errors.

### 2.4 Endpoint helpers

- `resolve_rpc(rpc_url, chain_id)`: uses non-empty `rpc_url` if provided;
  otherwise defaults to `http://127.0.0.1:8545` for chain `31337`; otherwise
  errors asking for `--rpc-url`/`RPC_URL`.
- `check_endpoint(provider, chain_id, &[(name, address)])`: calls
  `eth_chainId` and verifies it equals requested `chain_id`; for each address
  calls `eth_getCode` and errors if empty code. This prevents reporting data from
  the wrong chain or an address with no contract.

---

## 3. `registry-cli`

Source: `crates/cli/src/main.rs` (and `setup.rs` module). Binary name
`registry-cli`; `default-run` of `ailr-cli`.

### 3.1 Global CLI options

| Option | Env | Default | Meaning |
|---|---|---|---|
| `--rpc-url <URL>` | `RPC_URL` | none (chain 31337 defaults to `http://127.0.0.1:8545`) | JSON-RPC endpoint; global option usable before/after subcommand in clap as global |
| `--deployments-dir <PATH>` | none | `deployments` | Directory containing `<chainId>.json` descriptors |

All errors go to stderr as `error: {err:#}` (anyhow chain) and exit code 1.
Success output is plain text lines (or a single hash / pretty JSON for hash
commands).

### 3.2 Inspection commands

Each command takes positional `chain_id` and `id` (parsed as decimal or `0x` hex
via `parse_u256`; char restrictions: clap takes String then runtime parse;
invalid integer errors).

| Command | Reads | Endpoint checks | Output fields |
|---|---|---|---|
| `registry-cli work <chainId> <workId>` | `WorkRegistry.getWork` | `workRegistry` code + chain ID | chain/work id, claimant, status `Name (n)`, contentHash, metadataURI, attestationUid, claimedAt, verifiedAt, terminatedAt (raw Unix values) |
| `registry-cli grant <chainId> <tokenId>` | `exists` (bails "grant #id does not exist" if false), then `grantOf`, `ownerOf`, `isActive` | `licenseRegistry` code + chain ID | chain/grant id, status `Name (n)`, holder or `(none)`, grantor, beneficiary, active bool, transferable, exclusive, workId, worksRoot, deedHash, scopeHash, validFrom, validTo (`(perpetual)` if 0), supersededBy (`(none)`), mintedAt, revokedAt (`(never)` if 0) |
| `registry-cli offer <chainId> <offerId>` | `offerOf` | `licenseRegistry` code + chain ID | chain/offer id, status, grantor, beneficiary, price + token, workId, worksRoot, deedHash, scopeHash, offerExpiresAt, acceptedBy, grantTokenId |
| `registry-cli manifest <chainId> <manifestId>` | `getManifest`, `linkedLicenses`, `isCoverageValid`; for each token `grantOf`, `isActive`, `exists`, `ownerOf` if exists, `isAuthorizedUser(token, operator)` | `modelRegistry` + `licenseRegistry` code + chain ID | chain/manifest id, operator, manifestHash, manifestURI, publishedAt, active, coverageUid or `(none)`, coverageValid bool, then `linked licenses (N):` each with `#token status (active) holder=... workId=... [live for operator | NOT live for operator]` |

Notes:
- `grant` prints `(none)` holder if `exists` false; because there is no burn,
  exists is normally true for existing grants. It does not print `locked()` or
  `exclusiveGrant` marker; CLI does not inspect ERC-4907 rental info or vault.
- `manifest` shows `active`, `coverageUid`, explicit `coverageValid`
  (`isCoverageValid`) and per-token live flags. `grantOf` now reverts for unknown
  ids; the CLI checks `exists` first for a clean error.
- Raw timestamps are printed as integers (TUI formats UTC).

### 3.3 Hash commands

`registry-cli hash <subcommand>`:

| Subcommand | Input | Output |
|---|---|---|
| `hash deed <TEXT>` or `hash deed --file <PATH>` | Deed text UTF-8; exactly one of text/`--file` (both or neither errors) | One line: `deed_hash = keccak256("ailr:v1:deed:" || UTF-8 deed text)` |
| `hash scope <FILE>` | JSON file parsed into `serde_json::Value`; canonicalized | One line: `scope_hash = keccak256("ailr:v1:scope:" || canonical_json)` |
| `hash manifest <FILE>` | JSON file | One line: `manifest_hash = keccak256("ailr:v1:manifest:" || canonical_json)` |
| `hash report <FILE>` | JSON file | One line: `report_hash = keccak256("ailr:v1:report:" || canonical_json)` |
| `hash merkle <ID...>` | Zero or more work IDs (decimal/hex parsed to U256); empty/duplicate error from encoding | Pretty JSON `{ "root": "0x...", "leaves": [ { "workId": "<decimal string>", "leaf": "0x...", "proof": ["0x..."] } ] }` |

`hash deed` warns in code comments/help to prefer `--file` so the text is not
in shell history/process list. Passing deed text as an argument is visible in
shell history.

---

## 4. Guided setup wizard (`registry-cli setup`)

Source: `crates/cli/src/setup.rs`. Invoked from `main.rs` as
`Command::Setup(setup::SetupArgs)` with `cli.rpc_url` passed in.

> **Explanation — TTY / raw mode / hidden input**
> When stdin is a terminal, the wizard temporarily switches the terminal to raw
> mode with `crossterm` (`terminal::enable_raw_mode()`), reads key events
> directly (echoing `*` per character) and restores raw mode afterward. That is
> how the private key prompt hides input. When stdin is not a terminal (piped
> input/tests), it falls back to reading a line from stdin. The private key is
> kept in memory and passed to the `forge` child via its process environment; it
> is never written to disk by the wizard.

### 4.1 Flags (`SetupArgs`)

| Flag | Default | Meaning |
|---|---|---|
| `--root <PATH>` | `.` | Repository root containing `script/Deploy.s.sol` and `foundry.toml`; canonicalized; errors if `script/Deploy.s.sol` missing |
| `--non-interactive` | false | Read config from env vars (same as Deploy.s.sol) instead of prompts |
| `--yes` | false | In non-interactive mode, allow broadcast (without it, only simulation runs then exits) |
| `--dry-run` | false | Simulation only; never broadcast; restore descriptor backup |
| `--overwrite` | false | Allow overwriting existing `deployments/<chainId>.json` (sets `OVERWRITE_DEPLOYMENT`) |

Extra binary/env overrides: `--rpc-url`/`RPC_URL` global; `FORGE_BIN` (default
`forge`); `PYTHON_BIN` (default `python3`). It runs `forge --version` first and
fails with install instructions if unavailable.

### 4.2 Interactive walkthrough (6 steps)

The banner describes steps; output starts with project root + Foundry version.

**Step 1 — Network & RPC**
Menu:
1. Base (chain 8453, mainnet, built-in USDC, default RPC `https://mainnet.base.org`)
2. Base Sepolia (84532, testnet, built-in USDC, `https://sepolia.base.org`)
3. OP Mainnet (10, mainnet, `https://mainnet.optimism.io`)
4. Arbitrum One (42161, mainnet, `https://arb1.arbitrum.io/rpc`)
5. Local Anvil (31337, testnet/local, `http://127.0.0.1:8545`)
6. Custom EVM chain (asks positive chain ID; default RPC only if known id)
Menu default is `2` (Base Sepolia). RPC prompt defaults to `--rpc-url` global if
non-empty, else the network default; custom chain with no known default requires
an RPC URL. It probes `eth_chainId` and compares with expected chain ID; prints
`[ok] Connected to chain ... block ...` on success; on failure prints fail, hints
`anvil --port 8545` for local chain, and offers to try another RPC (default yes);
declining cancels.
Failure exits before reading key.

**Step 2 — Deployer key & balance**
- Reads `PRIVATE_KEY` env if present: parses as secp256k1 private key, prints
  derived address, asks "Use this key?" default yes; invalid env warns and falls
  through to hidden prompt.
- Hidden prompt via raw mode (or stdin line if piped): validates 64 hex chars
  (optional 0x), non-zero, valid secp256k1; loops on error.
- Reads native balance via `eth_getBalance`; prints address and
  `format_native_balance` with 4 fractional digits + wei. Zero balance warns and
  asks "Continue anyway?" default false (cancels if no); balance below 0.001
  native (`1_000_000_000_000_000 wei`) prints `[note] Balance is very low`.
- Never stores key in `Plan`; key string kept separately for env passing.

**Step 3 — Admin & custodian roles**
- Admin address prompt default deployer; validates non-zero address.
- Only when `admin == deployer`: asks (default no) whether to hand over custodian
  roles during deployment.
  - If yes, asks for VERIFIER, ARBITER, DISPUTER, AUDITOR addresses; blank means
    leave with admin; nonzero address must differ from deployer (Deploy.s.sol
    rule). Invalid loops.
  - If all four set, asks whether to renounce deployer admin + bootstrap roles
    (default no; notes irreversible).
  - Partial handover: unset roles stay with admin; renounce skipped/not allowed.
  - If no handover chosen: says roles stay with admin (deployer), can hand over
    later.
- If `admin != deployer`: all roles go to that admin (deploy script only hands
  over when admin==deployer); no handover prompts.

**Step 4 — Payment token**
`prompt_payment_token(provider, chain_id)`:
- Chain 31337:
  - If `PAYMENT_TOKEN` env is set, valid, and has code on chain, asks whether to
    use it instead of MockUSDC (default yes). Invalid/no-code warns and ignores.
  - Otherwise menu: `[M]` Deploy MockUSDC (default) or `[C]` Use an existing
    ERC-20 address (`prompt_existing_token`, validates non-zero and `eth_getCode`
    non-empty, loops on failure).
- Other chains:
  - Default is `PAYMENT_TOKEN` env if valid address, otherwise built-in USDC for
    chains 10/8453/42161/84532; if env token has no code, warns and falls back to
    built-in; if no built-in and no env token, requires prompt input.
  - `prompt_existing_token` shows default/note hint, validates non-zero address
    and contract code.
- Returns `(Option<Address>, bool mock_token)`: `None` + true means deploy
  MockUSDC; `Some(addr)` + false means existing ERC-20.

**Step 5 — Review, simulate, confirm, broadcast**
- Determines descriptor path `root/deployments/<chainId>.json`; if exists and
  `--overwrite`/`OVERWRITE_DEPLOYMENT` not set, asks to overwrite (default no;
  declining cancels keeping existing descriptor).
- Builds `Plan` (all chosen values + balance) and prints it via `print_plan`
  (root, network/test or LIVE marker, RPC, deployer+balance, admin, payment
  token, handover addresses or "(admin keeps)", renounce, overwrite, descriptor
  path, warnings for LIVE, admin==deployer no handover, MockUSDC test-only).
- Captures `DescriptorBackup` of descriptor path before simulation.
- Runs `forge script script/Deploy.s.sol --rpc-url <rpc>` **without**
  `--broadcast`, with env from `plan_env`; on error restores backup and exits.
- Prints `[ok] Simulation succeeded.`
- If `--dry-run`: restores backup, prints dry-run complete, exits 0.
- Confirmation:
  - test/local chain (`is_testnet_chain`: 31337, 84532, 11155111, 17000,
    421614, 11155420): asks "Broadcast deployment now?" default **yes**;
  - live chain: prints `[warn] LIVE NETWORK`, requires typing exactly `DEPLOY`
    (anything else aborts).
  - If not confirmed: restores backup, prints aborted, exits 0.
- Restores backup (removes simulated descriptor) then runs forge with
  `--broadcast`; if error restores backup and returns error (message warns some
  txs may already be mined if broadcast failed).
- On success prints `[ok] Deployment broadcast.` then calls `post_deploy`.

**Step 6 — Verify deployment (`post_deploy`)**
- Loads descriptor via `load_deployment` (three registry addresses) plus raw
  JSON to read `royaltyVault` and `admin`.
- If descriptor admin present and != plan.admin, errors. If absent, warns.
- Prints descriptor path; for each of `WorkRegistry`, `LicenseRegistry`,
  `ModelRegistry`, `RoyaltyVault`: `eth_getCode`, prints `[ok] name address
  (N bytes)` or `[fail] ... no code`; aborts if any fail.
- Performs 8 `hasRole` checks via generated `IAccessControl` interface:
  - Work: `DEFAULT_ADMIN_ROLE` expected `!renounce_admin` for `plan.admin`;
    `VERIFIER_ROLE` expected true for verifier address or admin if unset;
    `ARBITER_ROLE` expected true for arbiter address or admin if unset.
  - License: `DEFAULT_ADMIN_ROLE` expected `!renounce_admin` for admin;
    `DISPUTER_ROLE` expected true for disputer or admin; `ARBITER_ROLE` expected
    true for arbiter or admin.
  - Model: `DEFAULT_ADMIN_ROLE` expected `!renounce_admin` for admin;
    `AUDITOR_ROLE` expected true for auditor or admin.
  - Each prints `[ok]/[FAIL] Contract Role holder=... expected=... actual=...`.
    `roles_ok` becomes false on a mismatch **or** on a `hasRole` RPC error
    (printed as `[FAIL]`); the wizard aborts and does not print the success line.
- `[ok] Contract code and expected role assignments verified.`
- Interactive: `verify_sources_prompt`:
  - local chain 31337 skips with message;
  - asks "Verify contract sources on the block explorer now?" default no;
  - if yes, uses `ETHERSCAN_API_KEY` env or asks hidden blank-to-skip; if absent
    skip; checks `script/verify_sources.py` exists under root; runs
    `python3 script/verify_sources.py <chainId>` in root with env key; prints
    success/warn.
- Non-interactive: prints instruction to run verify_sources.py manually.
- `print_next_steps`: publish descriptor, sample registry-cli/tui commands,
  verify sources command, role/admin reminder, MockUSDC warning, unaudited
  warning, docs links.

### 4.3 Non-interactive mode

- RPC URL required: `--rpc-url` or `RPC_URL` env.
- Reads chain ID from RPC (`eth_chainId`), labels network, determines test/live
  via same `is_testnet_chain` list.
- `PRIVATE_KEY` required env; parsed; deployer derived.
- `ADMIN_ADDRESS` optional (non-zero address) defaults to deployer.
- `VERIFIER_ADDRESS`, `ARBITER_ADDRESS`, `DISPUTER_ADDRESS`, `AUDITOR_ADDRESS`
  optional non-zero addresses; all must differ from deployer (validated for each
  if present).
- `RENOUNCE_ADMIN` boolean via `env_bool`, which accepts `true` case-insensitively
  (`true`, `TRUE`, `True`) or `1`; everything else is false.
- If any handover env or renounce set and `admin != deployer`, errors.
- If renounce true, all four handover addresses required.
- Payment token selection:
  - `PAYMENT_TOKEN` if set and non-zero must have code (else error);
  - else built-in USDC address for chain if known and has code (else error);
  - else chain 31337 and `ALLOW_MOCK_USDC` truthy → mock_token true;
  - else error.
- Existing descriptor without `--overwrite`/`OVERWRITE_DEPLOYMENT` errors.
- Deployer native balance zero errors (unlike interactive which asks); no
  low-balance note in noninteractive? (balance is only printed in plan; zero
  check aborts; low balance is not separately warned).
- Prints plan; captures descriptor backup; simulates (no broadcast). On failure
  restores and errors.
- `--dry-run`: restore, print complete, exit 0.
- Without `--yes`: restore, print "does not broadcast without --yes", exit 0.
- With `--yes`: if live prints warning; restore backup; broadcasts; post_deploy
  (non-interactive, no source verification prompt) then next steps.
- Note `--yes` and `--dry-run` both: dry-run runs before broadcast check, so no
  broadcast.

### 4.4 Environment isolation (`plan_env` / `apply_plan_env`)

`plan_env(plan, key_hex)` returns a list of `(VAR, Option<String>)`; `Some(v)`
sets env on the forge child, `None` removes it from inherited env:

- `PRIVATE_KEY` = key (0x-lowercase hex)
- `ADMIN_ADDRESS` = plan.admin
- `PAYMENT_TOKEN` = plan.payment_token address if Some, else removed
- `VERIFIER_ADDRESS`, `ARBITER_ADDRESS`, `DISPUTER_ADDRESS`, `AUDITOR_ADDRESS` =
  address or removed
- `ALLOW_MOCK_USDC` = "true" if mock_token else removed
- `RENOUNCE_ADMIN` = "true" if renounce_admin else removed
- `OVERWRITE_DEPLOYMENT` = "true" if overwrite else removed

Other inherited environment variables are **not** cleared (including `RPC_URL`,
`ETHERSCAN_API_KEY`, `FOUNDRY_*`, etc.); the module-level doc now documents this
accurately.

### 4.5 `DescriptorBackup`

`capture(path)` reads existing file bytes (or records None). `restore() ->
Result<()>` writes old bytes back if existed, or removes the file (and attempts
to remove an empty parent `deployments` directory) if it did not exist, returning
an error if the write/remove fails. Callers propagate restore failures or attach
them as context to a forge failure (`restore_after_error`). Purpose: `forge
script` writes the descriptor even during simulation (no `--broadcast`), so dry
runs/aborted runs must not leave a simulated `deployments/<chainId>.json` behind
(which would also trigger the deploy script's anti-overwrite guard on the real
broadcast run).

### 4.6 Setup unit tests (12 tests)

`parses_private_key_and_derives_address`, `rejects_bad_private_keys`,
`parses_addresses_and_rejects_zero`, `formats_native_balance`,
`known_tokens_match_deploy_script_defaults` (now reads `script/Deploy.s.sol` and
asserts each built-in address appears), `network_helpers_cover_known_and_custom_chains`,
`plan_env_sets_mock_and_removes_inherited_vars`,
`plan_env_encodes_token_handover_and_renounce`,
`descriptor_backup_restores_absent_and_existing_files`,
`display_path_strips_windows_verbatim_prefix_only`,
`role_hash_matches_access_control_names`,
`env_bool_is_case_insensitive_for_true_and_one`. There are no unit tests for
prompt loops, RPC interactions, `post_deploy`, or the live `forge` invocation;
those were validated manually against local Anvil according to repo history.
`is_testnet_chain` now also includes Hoodi (560048) alongside 31337/84532/
11155111/17000/421614/11155420; other chains default to live confirmation
(`DEPLOY`).

---

## 5. `registry-tui`

Source: `crates/cli/src/tui/mod.rs` (entry/event loop), `model.rs` (pure state),
`worker.rs` (async RPC), `ui.rs` (ratatui render), binary
`crates/cli/src/bin/registry-tui.rs` (calls `ailr_cli::tui::run()`).

> **Explanation — TUI / ratatui / crossterm**
> A terminal user interface (TUI) draws full-screen text layouts in a terminal.
> `ratatui` supplies widgets/layout/rendering to a `Frame`; `crossterm` supplies
> cross-platform terminal events (key presses, resize, raw mode). `TestBackend`
> in unit tests renders a `Frame` into an in-memory cell buffer so layout/text can
> be asserted without a real terminal. AILR's TUI is read-only: it never signs or
> sends transactions.

### 5.1 CLI args and startup

- Positional `CHAIN_ID` optional (env `CHAIN_ID`, default `31337`).
- `--rpc-url` optional (env `RPC_URL`; default `http://127.0.0.1:8545` for 31337,
  otherwise required via `resolve_rpc`).
- `--deployments-dir` default `deployments`.
- Startup preflight before entering raw/alternate terminal:
  - `load_deployment` and `contracts()` parse descriptor; error hints to run
    `registry-cli setup --root <repo>`;
  - `resolve_rpc`; then spawns worker; `App::new`; `ratatui::init()`; event loop;
    `ratatui::restore()`.
- If setup errors during terminal init, outcome returned after restore.

### 5.2 Async worker model

`worker::spawn(WorkerConfig { chain_id, deployments_dir, rpc_url })` creates two
tokio `mpsc` channels and spawns one background task (`worker`). The worker stays
alive after configuration/descriptor/RPC errors: each `Connect`/`Fetch` request
re-reads `deployments/<chainId>.json` and parses the RPC URL (`connect_from_config`
/ `fetch_from_config`), returning `ConnectionFailed`/`Item{Err}` on failure, so
pressing `r` after fixing the descriptor or RPC URL recovers instead of hanging.
The UI/event loop is synchronous (blocking event poll 50 ms), exchanging:

- Requests (channel cap 64):
  - `Connect` — re-read descriptor, validate endpoint (chainId + code at
    work/license/model registry addresses), fetch totals.
  - `Fetch { tab, id }` — fetch one item detail for tab.
- Responses (channel cap 256):
  - `ConnectionFailed(String)`
  - `Counts { works, grants, offers, manifests }` (each `u64`, converted from
    U256 via saturating conversion)
  - `Item { tab, id, result: Result<Detail, String> }`

`Detail { title, summary, rows: Vec<(String,String)>, notes: Vec<String> }`.
Worker processing is sequential per request; requests are sent from UI without
awaiting responses (channel). The event loop drains available responses at the
top of each loop iteration, asks `app.ensure_selected_loaded` for missing cache
entries, draws, then waits up to 50 ms for a key event; key handler may produce
new requests (e.g., after moving selection/refresh) which are sent immediately.

Fetch functions:
- Work: `getWork`; rows claimant, status, contentHash, metadataURI,
  attestationUid, claimedAt (formatted), verifiedAt, terminatedAt (formatted).
- Grant: `exists` first (if false returns error "grant #id does not exist"),
  then `grantOf`, `ownerOf`, `isActive`; rows status, active, holder, grantor,
  beneficiary, transferable, exclusive, workId, worksRoot, deedHash, scopeHash,
  validFrom, validTo, mintedAt, revokedAt, supersededBy.
- Offer: `offerOf`; status 0 error; rows status, grantor, beneficiary, price +
  token, workId, worksRoot, deedHash, scopeHash, transferable, exclusive,
  licenseValidFrom/To, offerExpiresAt, acceptedBy, grantTokenId.
- Manifest: `getManifest`, `linkedLicenses`, `isCoverageValid`; rows operator,
  manifestHash, manifestURI, publishedAt, active, coverageUid, coverageValid;
  notes per linked token: status, active, holder (short hex), workId,
  live-for-operator.
- It does **not** fetch RoyaltyVault data; only registries listed in `Contracts`
  (work/license/model) are endpoint-checked (the deployment model still ignores
  `royaltyVault`/`admin`; a Vault tab remains future work).

### 5.3 Pure state model (`App`)

Fields: `chain_id`, `rpc_url`, `tab` (Works default), `tabs: [TabState; 4]`,
`connection` (Connecting/Online/Failed), `status` string, `overlay`
(None/Help/Jump{input,error}), `detail_scroll`, `should_quit`.

`TabState`: `total: Option<u64>`, `selected: u64`, `cache:
HashMap<u64, Cached>` where `Cached` is Loading/Loaded(Detail)/Failed(String).
`summary(id)`: `…` if not cached, `loading…`, detail summary, or `error — press
Enter to retry`.

Behavior:
- Response `Counts`: updates totals; if selected is 0 or > total, sets to 1
  (if total 0, selected 0); connection Online; status "Connected — N works · N
  grants · N offers · N manifests".
- `ConnectionFailed`: connection Failed, status "Connection failed: ...".
- Response Item: inserts Loaded/Failed in that tab cache; if failure is for the
  currently active tab+selected id, updates status message.
- `ensure_selected_loaded`: if total known > 0, selected valid, and cache has no
  entry for selected id, inserts `Loading` and pushes `Fetch`. Does not refetch
  Loaded/Failed automatically (Enter retries explicitly).
- Selection clamp on Counts/navigation; `switch_tab` resets `detail_scroll` when
  tab changes; `move_selection` clamps to 1..=total (delta ±1 or ±10), resets
  scroll on change; `select(id)` clamps/ignores invalid; `retry_selected` removes
  cache entry and sets scroll 0/status; `reset_for_refresh` clears all tab states,
  connection Connecting, scroll 0, status Refreshing, returns `Connect`.
- Jump validation: numeric only (typed digits, max 20 chars), non-zero, must be
  ≤ tab total and connected; errors shown in overlay.
- Help/Jump overlays intercept keys; Esc cancels jump (overlay replace leaves
  None); help closes on Esc/`?`/`q`/Enter; `q` inside help closes help not app.

### 5.4 Key bindings (normal mode)

| Key | Action |
|---|---|
| `↑`/`k`, `↓`/`j` | Move selection -1/+1 |
| `PageUp`/`PageDown` | Move selection -10/+10 |
| `Home`/`g`, `End`/`G` | Select id 1 / last id |
| `Tab` or `l` / `BackTab` or `h` | Next / previous tab |
| `1` `2` `3` `4` | Works / Grants / Offers / Manifests |
| `Enter` | Reload selected item (remove cache, refetch) |
| `[` / `]` | Scroll detail pane up (`[` decrements) / down (`]` increments) |
| `r` | Reset all tab state and reconnect (sends `Connect`) |
| `/` | Open jump-to-id overlay (digits, Enter select, Esc cancel) |
| `?` | Toggle help overlay |
| `q` | Quit |
| `Ctrl-C` | Quit |

### 5.5 Rendering and layout

`ui::draw` is a pure function of `&App`:
- If terminal width < 48 or height < 10: shows `Terminal too small — resize to
  at least 48x10.` and returns.
- Vertical layout: header length 4, body min 0, footer length 2.
- Header: bordered title ` AILR · Open AI Licensing Registry `; line 1 has
  connection badge (`● connecting` yellow / `● online` green bold / `● failed:
  ...` red trunc 32), `chain <id>`, `RPC <truncated 48>`; line 2 tabs each with
  ` 1 Works (n) ` etc. (no count until totals load), active tab reversed+bold,
  inactive gray.
- Body horizontal: list 34%, detail 66%.
- List: bordered title ` Works (selected/total) ` or ` Works `; None state shows
  Connecting…/Loading…/Not connected: ...; total 0 shows `No works yet.`;
  otherwise visible window keeps selected in view, each row `"%5d  summary"`
  truncated to inner width-8; selected reversed+bold.
- Detail: bordered title ` Detail — <Tab> #id ` or loaded detail.title (when
  loaded; loaded title shown even if selected? comes from cache of selected);
  waiting/loading/empty/error states; loaded shows 16-char padded cyan labels
  then value; notes appended under blank line + `Declared licenses (n)` bold
  heading and gray lines; wraps text; `Paragraph::scroll((scroll,0))` with
  `max_scroll` computed from `Paragraph::line_count(inner.width)` (using the
  `unstable-rendered-line-info` ratatui feature) minus `inner.height`, so the
  clamp accounts for wrapped display rows and the bottom of long values is
  reachable on narrow terminals.
- Footer: status line truncated width; hints line:
  `↑↓/jk move · PgUp/PgDn ±10 · g/G ends · Tab/1-4 tab · Enter reload · [/] scroll · r refresh · / jump · ? help · q quit`.
- Help popup: 74% width, 84% height, centered; list of navigation/general keys
  plus read-only note; closes with Esc, ?, q, Enter.
- Jump popup: width clamp(area-4,24..58), height 5 or 6 with error; shows
  `Jump to <Tab> #`, input + cursor reversed, error line if any, hint
  `Enter jump · Esc cancel · digits only`.
- Helpers: `fmt_ts(ts)` returns `(none)` for 0 else `YYYY-MM-DD HH:MM:SS UTC
  (unix)` using integer civil-date algorithm; `fmt_ts_or(ts, zero)` custom zero;
  `short_hex` keeps first 8 and last 6 chars when len > 14 (prepends `…`);
  `truncate_chars` character-safe truncation with ellipsis; `visible_window(total,
  selected, height)` centers selection with clamping.

### 5.6 TUI tests

Model tests (in `model.rs`, 13): timestamp formatting; short_hex/truncate;
visible_window; counts populate tabs/selection; navigation clamp and lazy
requests; response cache/summaries; tab switching/number keys; jump overlay
validation; help overlay and quit; refresh resets; connection failure; detail
scroll clamp; page keys ±10. UI tests (in `ui.rs`, 7): header/tabs/list/detail
render; loading/empty states; connection failure/detail error; manifest notes and
grants; help overlay and close; jump overlay and error; tiny terminal fallback.
Worker test (1): `worker_stays_alive_after_config_error_and_retries` verifies a
second `Connect` is answered after a startup descriptor/config error and a
following `Fetch` returns an item error. Lib tests total 21 (model+ui+worker).
There are still no live/mock-provider tests for successful RPC fetches.

---

## 6. Build and test quick reference

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace          # require forge build first for ABI drift test
cargo build --release           # target/release/registry-cli, registry-tui
```

See [`testing.md`](./testing.md) for all test names and coverage details and
[`operations.md`](./operations.md) for deployment usage.
