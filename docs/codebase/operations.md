# Operations, Deployment & Maintenance

This guide covers building, testing, deploying, verifying, operating and
upgrading/redeploying AILR. It mirrors the actual scripts, CI workflow and Rust
tools in the repository.

> **Explanation — testnet vs mainnet / live funds**
> A testnet is a separate EVM chain whose native tokens have no real monetary
> value (e.g., Base Sepolia, chain 84532); a local node like Anvil (chain 31337)
> runs on your machine. Mainnet chains (Base 8453, OP Mainnet 10, Arbitrum One
> 42161) use real-value assets and real gas costs. AILR's guided setup asks for
> extra typed confirmation on mainnet chains and treats unlisted chains as
> "live" (safer default). Do not use test keys or MockUSDC on any real chain.

> **Explanation — gas and RPC**
> Every state-changing transaction consumes **gas**, paid by the sender in the
> chain's native currency (e.g., ETH on Base). Read-only view calls (`eth_call`)
> and CLI/TUI inspection cost no gas. An RPC endpoint is the HTTP JSON-RPC gateway
> to a node/chain; AILR tools verify `eth_chainId` so an RPC pointing at the wrong
> chain cannot be used accidentally. Private keys are needed only for deployment
> and for any transactions you independently send; the provided CLI/TUI are
> read-only except for the guided setup wizard, which invokes Foundry.

---

## 1. Prerequisites and local toolchain

- **Foundry** (`forge`, `anvil`, `cast`) on `PATH`. In the current Windows/Git
  Bash workspace they are under `/c/Users/Dell/.foundry/bin`; prepend/append
  that directory to `PATH` before running commands, e.g.
  `export PATH="$PATH:/c/Users/Dell/.foundry/bin"`.
- **Rust** (stable toolchain with `rustfmt` and `clippy`); `cargo --version`.
- **Python 3** for `script/verify_sources.py` (stdlib only) and video build tools
  if rebuilding media.
- Git submodules initialized (`lib/forge-std`, `lib/openzeppelin-contracts`):
  `git submodule update --init --recursive` if missing.
- `foundry.toml`: solc `0.8.26`, EVM `cancun`, optimizer 200 runs, fuzz 256 runs,
  invariant runs 64/depth 32 (`fail_on_revert = false`), lint severity high/med/
  low with warnings denied on build. `fs_permissions` grants read-write only to
  `./deployments` (the deploy script writes descriptors there).
- Rust workspace `Cargo.toml` sets workspace version/edition/license; release
  profile optimizes/strips. `crates/cli` uses `alloy-*`, `clap`, `crossterm`,
  `ratatui`, `tokio`, `anyhow`, `serde`; `ailr-encoding` uses
  `alloy-primitives`, `serde`, `serde_json`, `thiserror`.

---

## 2. Build and local checks

```bash
# Solidity
forge fmt --check
forge build --sizes -D warnings
forge lint -D warnings
forge test -vv
forge test --match-test test_EndToEndDemo -vv
forge coverage --report summary
forge test --gas-report

# Rust
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace         # run forge build first so ABI-drift test has out/
cargo build --release          # builds target/release/registry-cli, registry-tui
```

`cargo test` ABI-drift test panics if `out/` is absent unless
`SKIP_ABI_DRIFT_CHECK=1` is set; CI builds contracts first. Use
`SKIP_ABI_DRIFT_CHECK=1 cargo test` only for quick local Rust-only runs.

Current verified baseline: 131 Foundry test cases + 55 Rust tests = 186 total
(see [`testing.md`](./testing.md)).

---

## 3. Environment variables

`.env.example` lists the variables; never commit a filled `.env`. Optional
variables are commented out in the template because leaving an optional key
present-but-empty can confuse Foundry's environment parsing; uncomment only the
values you need. Foundry scripts read environment variables directly (the guided
setup also reads them).

### Deploy script / guided setup

| Variable | Used by | Required / default | Description |
|---|---|---|---|
| `PRIVATE_KEY` | Deploy.s.sol, setup | required | Deployer signing key (hex, optional 0x). In setup interactive may be read from env or prompted hidden; noninteractive requires env |
| `ADMIN_ADDRESS` | Deploy.s.sol, setup | default deployer | Receives all roles; must be non-zero; handover vars require it equal deployer |
| `PAYMENT_TOKEN` | Deploy.s.sol, setup | default built-in USDC on chains 10/8453/42161/84532; required otherwise | ERC-20 address for offers/royalties; must have contract code |
| `ALLOW_MOCK_USDC` | Deploy.s.sol, setup | false | Explicit boolean opt-in to deploy test-only MockUSDC when no token configured on chain 31337 |
| `VERIFIER_ADDRESS` | Deploy.s.sol, setup | optional | Receives WorkRegistry `VERIFIER_ROLE`; must differ from deployer |
| `ARBITER_ADDRESS` | Deploy.s.sol, setup | optional | Receives `ARBITER_ROLE` in WorkRegistry and LicenseRegistry; must differ from deployer |
| `DISPUTER_ADDRESS` | Deploy.s.sol, setup | optional | Receives LicenseRegistry `DISPUTER_ROLE`; must differ from deployer |
| `AUDITOR_ADDRESS` | Deploy.s.sol, setup | optional | Receives ModelRegistry `AUDITOR_ROLE`; must differ from deployer |
| `RENOUNCE_ADMIN` | Deploy.s.sol, setup | false | After granting handover roles, deployer renounces all bootstrap roles; requires all four handover addresses and admin==deployer |
| `OVERWRITE_DEPLOYMENT` | Deploy.s.sol, setup | false | Allow replacing existing `deployments/<chainId>.json` |
| `RPC_URL` | CLI/env and setup noninteractive | optional in interactive; required noninteractive unless `--rpc-url` | JSON-RPC endpoint |
| `ETHERSCAN_API_KEY` | verify_sources.py / setup verification prompt | needed for real source verification | Explorer API key; never commit |
| `FORGE_BIN` / `PYTHON_BIN` | setup | `forge` / `python3` | Override child binaries |

Boolean parsing note: Foundry's `vm.envOr(..., bool)` and setup's `env_bool`
treat `true`/`TRUE`/`1` (setup exact matching) as true; use lowercase `true` for
env files/CI. Values like `false` are false.

### Foundry script configuration

`Deploy.s.sol` conditions:

- `ADMIN_ADDRESS` non-zero.
- If `PAYMENT_TOKEN == address(0)` (or unset): look up built-in token by chain ID;
  if none and `chainId == 31337` and `ALLOW_MOCK_USDC` true → deploy MockUSDC;
  otherwise require `PAYMENT_TOKEN`.
- If non-mock token: `require(paymentToken.code.length > 0)`.
- Handover addresses must all differ from deployer (zero ones are ignored in
  that check).
- Any handover or `RENOUNCE_ADMIN=true` requires `admin == deployer`.
- `RENOUNCE_ADMIN=true` requires all four handover addresses non-zero.
- Existing descriptor check before broadcast setup: if file exists and
  `OVERWRITE_DEPLOYMENT` false, revert with message.

Built-in USDC addresses in both `Deploy.s.sol` and `setup.rs`:

| Chain ID | Network | USDC address |
|---:|---|---|
| 10 | OP Mainnet | `0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85` |
| 8453 | Base | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` |
| 42161 | Arbitrum One | `0xaf88d065e77c8cC2239327C5EDb3A432268e5831` |
| 84532 | Base Sepolia | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` |
| 31337 | Local Anvil | none (requires `ALLOW_MOCK_USDC=true` or `PAYMENT_TOKEN`) |

These are hard-coded constants in two places; see `CONCERNS.md` for duplication
risk.

---

## 4. Deploying

### 4.1 Guided setup (recommended)

```bash
cargo build --release
./target/release/registry-cli setup
# or with explicit repo root:
./target/release/registry-cli setup --root . --rpc-url http://127.0.0.1:8545
```

Interactive steps and prompts are detailed in
[`offchain-rust.md`](./offchain-rust.md#4-guided-setup-wizard-registry-cli-setup).
Key safeguards:

- chain ID verified against only the chosen network before continuing;
- deployer key hidden input or env; balance shown, zero aborts by default;
- admin/roles choices validated against the deploy script rules (handover only
  when admin==deployer, handover addresses differ from deployer, renounce only
  with all four addresses);
- payment token must have code; MockUSDC only via explicit menu/opt-in on chain
  31337;
- full plan review, **simulation with no broadcast**, explicit confirmation
  (`y` default on test/local chains; typing exact `DEPLOY` on live chains);
- after broadcast: descriptor admin consistency, code present at all four
  contracts, 8 expected role checks (a `hasRole` RPC read error fails verification
  rather than warning and continuing), optional explorer verification;
- `DescriptorBackup` removes/restores any descriptor written by the simulation so
  dry runs and aborted runs leave no fake deployment file; restore failures are
  reported as errors instead of ignored.

Non-interactive mode (scripts/CI):

```bash
PRIVATE_KEY=0x... \
  RPC_URL=http://127.0.0.1:8545 \
  ALLOW_MOCK_USDC=true \
  ./target/release/registry-cli setup --non-interactive --dry-run --root .

PRIVATE_KEY=0x... \
  RPC_URL=http://127.0.0.1:8545 \
  ALLOW_MOCK_USDC=true \
  ./target/release/registry-cli setup --non-interactive --yes --root .
```

Non-interactive always simulates first; without `--yes` it simulates and exits
with a message; with `--yes` it broadcasts (warning on live chains). `--dry-run`
takes precedence over `--yes`. For live chains set `ADMIN_ADDRESS`,
`PAYMENT_TOKEN`, handover vars as needed; see §3. `--overwrite` or
`OVERWRITE_DEPLOYMENT=true` allows replacing a descriptor. Deployer zero native
balance aborts in noninteractive mode.

### 4.2 Manual `forge script`

```bash
# Local anvil (test only)
anvil --port 8545
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
  ALLOW_MOCK_USDC=true \
  forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast

# Example: Base Sepolia testnet
PRIVATE_KEY=$DEPLOYER_KEY \
  forge script script/Deploy.s.sol --rpc-url https://sepolia.base.org --broadcast

# Example: Base mainnet
PRIVATE_KEY=$DEPLOYER_KEY \
  forge script script/Deploy.s.sol --rpc-url https://mainnet.base.org --broadcast
```

What `Deploy.s.sol` does:

1. Reads `PRIVATE_KEY`, derives deployer, reads `block.chainid`, loads `Config`
   from env (`_loadConfig` with validation above).
2. Checks existing `deployments/<chainId>.json` and `OVERWRITE_DEPLOYMENT`.
3. Computes `startBlock = vm.getBlockNumber() + 1` (first broadcast tx block
   assuming next block) before deploying.
4. `vm.startBroadcast(pk)`; optionally deploys `MockUSDC`; deploys
   `WorkRegistry(admin)`, `LicenseRegistry(admin, workRegistry)`,
   `ModelRegistry(admin, licenseRegistry)`, `RoyaltyVault(paymentToken,
   licenseRegistry)`; grants handover roles; optionally renounces deployer
   bootstrap roles (Work: default admin/verifier/arbiter; License: default
   admin/disputer/arbiter; Model: default admin/auditor); `stopBroadcast`.
5. Writes flat JSON descriptor; logs deployment addresses, note that admin holds
   all roles, and verification hint.

> **Operational footgun — simulation writes the descriptor too**
> `_writeDeployment` runs unconditionally after `_deployAndConfigure`, so running
> `forge script` **without** `--broadcast` still writes a simulated
> `deployments/<chainId>.json` on disk (with simulated addresses and current
> simulation timestamp). The guided setup wraps this with `DescriptorBackup` to
> remove/restore it. If you run the script manually as a dry run, delete/restore
> the descriptor (or set `OVERWRITE_DEPLOYMENT=true` on the real run) before
> broadcasting; otherwise the next run reverts due to the existing-file guard.

### 4.3 Deployment descriptor schema

`deployments/<chainId>.json` is gitignored in the repository by default
(`.gitignore` contains `deployments/`), but must be published/shared for others
to use an instance (commit it or distribute it another way). Example fields
written by `_writeDeployment`:

```json
{
  "chainId": 8453,
  "deployer": "0x...",
  "admin": "0x...",
  "paymentToken": "0x...",
  "mockPaymentToken": false,
  "startBlock": 12345678,
  "deployedAt": 1797402791,
  "workRegistry": "0x...",
  "licenseRegistry": "0x...",
  "modelRegistry": "0x...",
  "royaltyVault": "0x..."
}
```

`startBlock` is an advisory estimate (`block.number + 1` captured before
broadcast; confirm the actual first deployment transaction block on-chain before
using it for an indexer); `deployedAt` is `vm.getBlockTimestamp()` at script
execution. The descriptor is the source for `registry-cli setup` post-checks
(`admin`, `royaltyVault`) and for CLI/TUI inspection (which parse `chainId`,
`paymentToken` [now optional], `workRegistry`, `licenseRegistry`,
`modelRegistry`).

### 4.4 Source verification

```bash
ETHERSCAN_API_KEY=... python3 script/verify_sources.py <chainId>
python3 script/verify_sources.py <chainId> --dry-run   # prints commands only
```

- Must run from repository root (script reads `deployments/<chainId>.json`
  relative to current directory).
- Validates the descriptor has the required fields (`admin`, `workRegistry`,
  `licenseRegistry`, `modelRegistry`, `royaltyVault`, `paymentToken`) and reports
  a clean error if missing/malformed instead of an uncaught `KeyError`.
- Reads each contract address; ABI-encodes constructor args with `cast
  abi-encode`: `WorkRegistry(address admin)`, `LicenseRegistry(address admin,
  address workRegistry)`, `ModelRegistry(address admin, address licenseRegistry)`,
  `RoyaltyVault(address paymentToken, address licenseRegistry)`.
- Runs `forge verify-contract <address> <source> --chain <id>
  --constructor-args <encoded>` per contract; stops at first non-zero exit.
- `ETHERSCAN_API_KEY` is passed to `forge` via child-process environment (forge's
  `--etherscan-api-key` env fallback), never printed in dry-run output and never
  placed in command-line arguments.
- Without `--dry-run`, requires `ETHERSCAN_API_KEY`. `--dry-run` still requires
  `cast`/`forge` on PATH because it ABI-encodes constructor args to print the
  commands.
- The guided setup's interactive post-deploy prompt can run this script for
  non-local chains using env or hidden-prompt key.

---

## 5. Post-deploy role model and operational handover

Deploy-time checklist (cross-reference `SECURITY.md`):

1. Deploy from a clean environment with a dedicated deployer key (never a test
   key). Fund it with enough native gas for 4–5 contract deployments + optional
   configuration transactions.
2. Prefer setting `ADMIN_ADDRESS` to a multisig (Safe, etc.). If `ADMIN_ADDRESS
   != deployer`, the deploy script cannot perform handover/renounce (handover
   requires admin==deployer); the admin itself must later grant/assign roles from
   its multisig. Alternatively set `ADMIN_ADDRESS` = deployer, provide all four
   handover addresses, and set `RENOUNCE_ADMIN=true` to leave the deployer with
   no roles.
3. If using handover, verify every role on-chain (the wizard does 8 `hasRole`
   checks; you can also use `cast call <contract> "hasRole(bytes32,address)(bool)"
   <roleHash> <account>`).
4. Publish the descriptor and the hashing conventions; tell clients which chain
   ID/descriptor to use.
5. Remember roles are powerful curation keys: verifier can suspend claims/roots
   and rotate attestations; disputer can suspend any Active license; arbiter can
   void/reinstate licenses and claims/roots; auditor can anchor/clear coverage;
   admin can reassign all roles. They cannot move vault funds, edit hashes or
   upgrade contracts. Assign accountable independent holders / multisig.

Permissions summary:

| Role | Contract | Grants access to |
|---|---|---|
| `DEFAULT_ADMIN_ROLE` | Work, License, Model | `grantRole`, `revokeRole`, `renounceRole` for all roles on that contract |
| `VERIFIER_ROLE` | Work | `verifyWork`, `verifyWorksRoot`, `updateWorkAttestation`, `updateWorksRootAttestation`, `disputeWork`, `disputeWorksRoot` |
| `ARBITER_ROLE` | Work | `adjudicate`, `adjudicateWorksRoot` |
| `ARBITER_ROLE` | License | `adjudicate`, `voidGrant` |
| `DISPUTER_ROLE` | License | `dispute` |
| `AUDITOR_ROLE` | Model | `attestCoverage`, `clearCoverage` |

---

## 6. Inspecting and using a deployment

Read-only tools:

```bash
# CLI (needs descriptor; default dir deployments, rpc default local for 31337)
./target/release/registry-cli --rpc-url <RPC> work <chainId> <workId>
./target/release/registry-cli --rpc-url <RPC> grant <chainId> <tokenId>
./target/release/registry-cli --rpc-url <RPC> offer <chainId> <offerId>
./target/release/registry-cli --rpc-url <RPC> manifest <chainId> <manifestId>

# TUI
./target/release/registry-tui <chainId> --rpc-url <RPC> --deployments-dir deployments

# Hashing examples
./target/release/registry-cli hash deed --file deed.txt
./target/release/registry-cli hash scope scope.json
./target/release/registry-cli hash manifest manifest.json
./target/release/registry-cli hash report report.json
./target/release/registry-cli hash merkle 7 9
```

CLI/TUI validate chain ID and contract code before reporting. They do not send
transactions; mutations (claiming, verifying, creating/accepting offers,
renting, paying, etc.) must be performed by wallets/scripts of the implementing
application (e.g., `cast send` or a dApp). The repository's `test/Demo.t.sol` is
a fully executable end-to-end mutation walkthrough in Foundry; the video's demo
scenes were captured from `cast`/CLI actions on local Anvil.

> **Explanation — event indexer / `startBlock`**
> Contracts emit events (`WorkClaimed`, `GrantIssued`, `OfferAccepted`,
> `UsagePaid`, etc.). An indexer is an off-chain service that reads logs from a
> starting block (`startBlock` in the descriptor) and builds a searchable
> database of current/historical state and a web API. AILR ships no indexer; the
> descriptor's `startBlock` is provided to seed one. Without an indexer, the CLI
> and TUI read current on-chain state directly and enumerate ids up to totals.

Monitoring suggestions (not built in):

- Watch `UsagePaid`, `Withdrawn`, `OfferAccepted` for payment accounting.
- Watch `GrantDisputed`/`GrantAdjudicated`, `WorkDisputed`/`WorkAdjudicated`,
  `CoverageCleared`/`CoverageAttested` for risk/compliance changes.
- Revalidate `isActive(grantId)`, `isAuthorizedUser(grantId, operator)`,
  `isCoverageValid(manifestId)` dynamically; stored coverageUid alone can be
  stale.
- Alert on role grants/revocations (`RoleGranted`/`RoleRevoked` from OZ
  AccessControl).
- Keep an eye on native gas balance for the accounts that operate roles.

---

## 7. CI pipeline (`.github/workflows/ci.yml`)

Two jobs triggered on every push and pull_request:

**`foundry`**
1. checkout with recursive submodules
2. Foundry toolchain
3. `forge fmt --check`
4. `forge build --sizes -D warnings`
5. `forge lint -D warnings`
6. `forge test -vv`
7. deploy smoke test: start `anvil --port 8545`, wait for `cast chain-id`, run
   `PRIVATE_KEY=<anvil default key> ALLOW_MOCK_USDC=true forge script
   script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast`, assert
   `deployments/31337.json` exists and contains MockUSDC address
   `0x5FbDB2315678afecb367f032d93F642f64180aa3`
8. `python3 script/verify_sources.py 31337 --dry-run`, assert 4 occurrences of
   `forge verify-contract`

**`rust`**
1. checkout with recursive submodules
2. Rust stable with rustfmt/clippy; Rust cache
3. Foundry toolchain; `forge build` (for ABI drift test)
4. `cargo fmt --all -- --check`
5. `cargo clippy --workspace --all-targets -- -D warnings`
6. `cargo test --workspace`

CI baseline: 131 Foundry tests and 55 Rust tests (18 CLI/setup + 21 CLI library/
TUI + 16 encoding). No CI job currently runs the guided setup wizard end-to-end
against Anvil or tests `verify_sources.py` beyond the dry-run count/secret-safe
output. See `testing.md`.

---

## 8. Upgrades, redeployments and incident notes

- **No in-place upgrade path.** Contracts are non-upgradeable, immutable and
  have no admin over funds. To ship a new version, deploy a fresh set of four
  contracts (new addresses) and publish a new descriptor; clients must point to
  the new descriptor/addresses. Existing grants and vault balances stay with the
  old deployment; there is no migration function on old contracts.
- **No pause / no emergency withdrawal.** `RoyaltyVault` has no admin rescue; a
  compromised role key cannot drain it. Tokens accidentally sent directly to the
  vault (not through `payLicense`) are stuck. A beneficiary that is a contract
  unable to call `withdraw`/`withdrawTo` cannot access its accrued balance.
- **Role key compromise:** Admin can reassign roles; verifier can dispute claims;
  disputer/arbiter can suspend/void grants; auditor can clear coverage. Rotate
  roles with `grantRole`/`revokeRole` from the admin; consider renouncing old
  accounts. **Important:** `RENOUNCE_ADMIN=true` does *not* assign
  `DEFAULT_ADMIN_ROLE` to anyone else; after it, no account can ever grant or
  revoke roles on WorkRegistry/LicenseRegistry/ModelRegistry. Use secure
  independent multisig/keys for all handover roles and only renounce once you
  accept permanent immutability (a lost/compromised handover key cannot be
  replaced).
- **Bug in dependent contracts:** `WorkRegistry`, `LicenseRegistry`,
  `ModelRegistry`, `RoyaltyVault` are wired by immutable constructor references;
  a bug in one cannot be patched without deploying new contracts (and new
  dependencies cannot be injected into existing ones).
- **Descriptor mismatch:** never point CLI/TUI at a descriptor for another
  chain; `eth_chainId` + code checks catch most mistakes, but verify addresses
  independently.

---

## 9. Common errors and troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `no deployment file at deployments/<id>.json` | Run deploy/setup first, pass `--deployments-dir`, or use correct chain ID/working directory |
| `deployment file reports chainId X but Y was requested` | Descriptor filename/contents mismatch; pass matching chain ID or fix descriptor |
| `RPC endpoint is on chain X, but chainId Y was requested` | Wrong RPC or wrong descriptor; use RPC matching the descriptor's chain |
| `no contract code at <name> address ...` | Wrong descriptor/address or RPC; check chain and deployment; contract not deployed at that address |
| `pass --rpc-url or set RPC_URL ...` | Non-31337 chain with no RPC provided |
| `set PAYMENT_TOKEN, or ALLOW_MOCK_USDC=true on chain 31337` | On unsupported chain, configure a payment token; on local chain opt in to MockUSDC |
| `PAYMENT_TOKEN has no code` | Wrong address or wrong chain; verify token contract exists on that chain |
| `deployment file exists; set OVERWRITE_DEPLOYMENT=true...` | Descriptor exists (possibly left by manual simulation run); confirm intended overwrite and set flag or remove/restore descriptor |
| `role handover requires ADMIN_ADDRESS == deployer` | Set handover/renounce only when admin is deployer, or assign roles later from admin |
| `handover address must differ from deployer` | Supply distinct addresses for each handover var |
| `RENOUNCE_ADMIN requires all four handover addresses` | Provide all four or disable renounce |
| `deployer ... has zero native balance` | Fund deployer address with native gas token before deploying |
| `forge script --broadcast failed ... Some transactions may already be mined` | Check chain state/explorer and descriptor; do not blindly rerun without checking, because re-deploying creates new addresses and existing descriptor may have been restored |
| `verify_sources.py` missing descriptor | Run from repo root or copy descriptor into `deployments/` at cwd |
| `verify_sources.py` `error: set ETHERSCAN_API_KEY` | Set key or use `--dry-run` |
| `out/ not found` in Rust tests | Run `forge build` before `cargo test`, or set `SKIP_ABI_DRIFT_CHECK=1` |
| `terminal too small` in TUI | Resize terminal to at least 48 columns × 10 rows |
| TUI shows `run registry-cli setup --root <repo>...` | Descriptor missing/malformed; deploy an instance or pass `--deployments-dir` |
| Rust build network/offline issue | Use vendored/cached crates or `cargo --offline`; this environment has limited network (pypi/huggingface blocked) but Cargo dependencies are in `Cargo.lock`/local cache |

---

## 10. Documentation and media artifacts

- Protocol/stakeholder docs: `README.md`, `docs/FEATURES.md`, `docs/infographic.html`,
  `docs/video/` (README there documents the reproducible video/audio pipeline and
  the preserved original/v2 videos).
- Audit trail: `AUDIT.md`, `AUDIT-FOLLOWUP.md`, `AUDIT-FOLLOWUP-2.md`,
  `AUDIT-FOLLOWUP-3.md`, `AUDIT-FOLLOWUP-4.md`, `SECURITY.md`.
- Complete codebase docs: this directory (`docs/codebase/`).
- Generated media/build directories `docs/video/.build/` and Foundry `out/`,
  `cache/`, `broadcast/`, `deployments/`, Rust `target/` are gitignored; do not
  commit secrets or local deployment descriptors unless intentionally publishing
  a deployment.
