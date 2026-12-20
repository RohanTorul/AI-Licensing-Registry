# Open AI Licensing Registry

Open-source, self-deployable registry for licensing creative works and voices to AI models.
**No company. No token. No protocol fee. No upgrade keys over issued licenses.**

> [!WARNING]
> **Experimental, unaudited software — do not deploy with real money, real artists'
> rights or production traffic yet.** The contracts have had five internal audit
> reports (initial audit + follow-ups 1–4) but **no independent external audit**.
> Read [`SECURITY.md`](SECURITY.md), [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md)
> and the audit trail before deploying, and treat residual design/trust risks as open
> until reviewed.

Artists claim their work, get it verified, and publish terms. Anyone — typically an AI lab — can pay to accept those terms and receive a license token that proves, on a public chain, what they are allowed to use, for how long, and under which deed. Labs then publish a model manifest declaring those licenses, and a third party (a guild, an auditor, anyone the community trusts) can attest coverage for that manifest.

Everything is content-hashed and public: anyone can verify terms and history without trusting any website or operator.

**Stack:** Solidity 0.8.26 + OpenZeppelin 5 · Foundry (Rust toolchain: `forge`, `anvil`, `cast`) · Rust workspace for the off-chain encoding library and read-only `registry-cli`. No JavaScript required.

---

## What this is, and what it is not

**Is**
- A public, append-only **evidence layer for licensing**: who holds which license, granted by whom, on what terms, and when.
- A permissionless **claim** and **standing-offer** system: anyone can claim; anyone can accept an open offer.
- A minimal, auditable Solidity codebase you can deploy on any EVM chain in minutes.

**Is not**
- A judge of what a model was really trained on. It certifies *declared* licenses and *attested* coverage, never proof of a negative.
- A marketplace with a built-in fee or an admin who can rewrite records. Roles exist for verification and dispute resolution; they are yours to hand to a multisig, a guild, or a DAO.
- Financial advice, and it is not audited. See [Security](#security).

---

## The flow in one picture

```
 artist                         verifier                 lab                       auditor
   │                              │                       │                          │
   │ 1. claimWork(contentHash)    │                       │                          │
   ├─────────────────────────────►│                       │                          │
   │                              │ 2. verifyWork(uid)    │                          │
   │                              ├──────────────────────►│                          │
   │ 3. createOffer(terms, price) │                       │                          │
   ├─────────────────────────────►│                       │                          │
   │                              │  4. acceptOffer() ────┼──── pays upfront ────►  │
   │◄────────────────── license token #1 (soulbound) ─────┤                          │
   │                              │                       │ 5. publish(manifest)     │
   │                              │                       ├─────────────────────────►│
   │                              │                       │ declareLicenses([#1])    │
   │                              │                       │ 6. attestCoverage(uid)   │
   │                              │                       │◄─────────────────────────┤
   │                              │                       │ 7. payLicense(units)     │
   │◄──────────────────── 100% royalty, off-chain or fiat ─┤                          │
```

Reproducible walk-through: `forge test --match-test test_EndToEndDemo -vv`.

---

## Documentation &amp; exploration

- **Documentation hub:** [`docs/README.md`](docs/README.md) — map of every document and upload/publishing notes.
- **Complete codebase documentation:** [`docs/codebase/README.md`](docs/codebase/README.md) — architecture, contract-by-contract API reference, Rust tooling/setup/TUI internals, operations, tests, review notes and residuals:
  - [`architecture.md`](docs/codebase/architecture.md) · [`contracts.md`](docs/codebase/contracts.md) · [`offchain-rust.md`](docs/codebase/offchain-rust.md) · [`operations.md`](docs/codebase/operations.md) · [`testing.md`](docs/codebase/testing.md) · [`glossary.md`](docs/codebase/glossary.md) (explains every technical term) · [`CONCERNS.md`](docs/codebase/CONCERNS.md) (current status of all findings).
- **Stakeholder guide:** [`docs/FEATURES.md`](docs/FEATURES.md) — plain-English feature summary by role and P0–P3 gap/roadmap analysis.
- **Interactive infographic:** [`docs/infographic.html`](docs/infographic.html) — the complete protocol on one page.
- **Narrated showcase with live setup & use demos (~6 min 17 s, 1080p, 92.6 MB):** [`docs/video/ailr-registry-showcase-1080p.mp4`](docs/video/ailr-registry-showcase-1080p.mp4) — new 16-scene cut narrated locally with **Qwen3-TTS 1.7B** (`Qwen3-TTS-12Hz-1.7B-CustomVoice`), covering build/prerequisites, guided six-step deployment, post-deploy code/role verification, live claim → offer → rental → transfer/revoke, manifest/coverage/royalty/governance demos and audit status; subtitles in [`docs/video/captions-v3.srt`](docs/video/captions-v3.srt); source/pipeline in [`docs/video/README.md`](docs/video/README.md).
- **Narrated overview video with live demos (~3 min 29 s, 1080p, 19.4 MB compact):** [`docs/video/ailr-registry-overview-v2-1080p-compact.mp4`](docs/video/ailr-registry-overview-v2-1080p-compact.mp4) — 14 scenes, including a guided setup run, a live local-chain license lifecycle with `registry-cli` / `registry-tui`, and coverage, royalty and governance demos; subtitles in [`docs/video/captions-v2.srt`](docs/video/captions-v2.srt); pipeline in [`docs/video/README.md`](docs/video/README.md). Full-quality v2 master ([`docs/video/ailr-registry-overview-v2-1080p.mp4`](docs/video/ailr-registry-overview-v2-1080p.mp4), 56 MB) is kept too.
- **Original overview video (~2 min 19 s, 1080p, 40 MB, kept):** [`docs/video/ailr-registry-overview-1080p.mp4`](docs/video/ailr-registry-overview-1080p.mp4) — the earlier cut without demo scenes.
- **Project governance:** [`CONTRIBUTING.md`](CONTRIBUTING.md) (setup, checks, style, secrets, media/LFS guidance) · [`CHANGELOG.md`](CHANGELOG.md) (current snapshot and fixes) · [`SECURITY.md`](SECURITY.md) (reporting, audit trail, deployment checklist).

> [!NOTE]
> **Repository size / media:** the three MP4s in `docs/video/` total ~116 MB (largest 56.5 MB, below GitHub's 100 MB per-file limit). If your host prefers LFS or release assets, follow [`CONTRIBUTING.md`](CONTRIBUTING.md); do not delete the originals. Build outputs, local deployments, `.env*` secrets and `docs/video/.build/` are covered by `.gitignore`; text is normalized to LF and media marked binary in `.gitattributes`.

---

## Repository layout

```
contracts/
  Types.sol              shared enums and structs
  WorkRegistry.sol       permissionless claims, verifier gate, disputes; soulbound work NFTs
  LicenseRegistry.sol    license grant NFTs: offers, issuance, rental, revocation, Merkle grants
  ModelRegistry.sol      model manifests + declared licenses + coverage attestation anchor
  RoyaltyVault.sol       metered usage payments, 100% to the grant beneficiary
  interfaces/            IERC4907 (rental), IERC5192 (soulbound)
  libraries/Time.sol     safe block.timestamp -> uint64 helper
  mocks/MockUSDC.sol     test-only ERC-20
test/                    Foundry tests: unit, fuzz, invariants, end-to-end demo, reentrancy/constructor guards
AUDIT.md                 initial audit report (C/H/M/L findings)
AUDIT-FOLLOWUP.md        follow-up review of the C/H/M/L fixes (R1–R17)
AUDIT-FOLLOWUP-2.md      merge review of the R fixes (S1–S10)
AUDIT-FOLLOWUP-3.md      final merge review of the S fixes (G1 + doc nits)
AUDIT-FOLLOWUP-4.md      full codebase audit (F-01..F-10 + revalidated concerns)
SECURITY.md              vulnerability reporting, audit trail, CI checks, deployment checklist
CONTRIBUTING.md          setup, required checks, style, testing, secrets, commits and media/LFS guidance
CHANGELOG.md             current snapshot, audit follow-up 4 fixes and residual risks
LICENSE                  MIT license
.env.example             deploy / RPC / verification environment template
.github/workflows/ci.yml Solidity + Rust CI (fmt, clippy, lint -D warnings, tests, deploy smoke)
script/
  Deploy.s.sol           deploy the four contracts to any EVM chain + write deployments/<chainId>.json
  verify_sources.py      forge verify-contract helper for a chain's deployment descriptor
crates/
  encoding/              Rust crate: canonical JSON, keccak hashes, Merkle tree + golden vector tests
  cli/                   shared client library + guided setup; registry-cli + registry-tui binaries
lib/                     forge-std + openzeppelin-contracts (git submodules)
foundry.toml             Foundry configuration (solc 0.8.26, cancun, optimizer 200)
Cargo.toml               Rust workspace
deployments/             generated by Deploy.s.sol (<chainId>.json), gitignored
docs/README.md           documentation hub (all docs, upload/publishing notes)
docs/codebase/           complete code-level guide: architecture, contracts, Rust, ops, tests, glossary, concerns
docs/FEATURES.md         stakeholder guide + roadmap
docs/infographic.html    interactive protocol infographic
docs/video/              narrated videos, posters, captions, storyboards and build pipeline
```

---

## Quickstart

Prerequisites:
- **Foundry** — install with `curl -L https://foundry.paradigm.xyz | bash && foundryup` (or a release binary from the Foundry releases page) so `forge`, `anvil`, `cast` are on your PATH.
- **Rust** (stable, cargo) — needs about 10–15 minutes the first time to build the CLI's Alloy dependencies.

```bash
# clone with the Foundry libs
git clone --recursive <your-repo-url>
cd <repo>
# already cloned without --recursive? run: git submodule update --init --recursive

forge build                          # compile contracts
forge test                           # full Foundry suite (unit, fuzz, invariants, demo)
forge test --match-test test_EndToEndDemo -vv   # annotated end-to-end demo
cargo test --workspace               # Rust encoding + CLI + TUI tests, incl. ABI-drift check (run forge build first)
cargo build --release                # builds target/release/registry-cli and registry-tui
./target/release/registry-cli setup  # guided interactive deployment (see below)
```

`test/Demo.t.sol` deploys everything in an in-process EVM and walks an artist claim → verification → offer → lab purchase → model manifest → coverage attestation → metered payment.

Copy [`.env.example`](.env.example) to `.env` (gitignored) for deploy/verify variables.

### CI, reports and source verification

`.github/workflows/ci.yml` runs on every push/PR: `forge fmt --check`, `forge build --sizes -D warnings`, `forge lint -D warnings`, `forge test -vv`, an `anvil` deploy-script smoke test plus a `verify_sources.py --dry-run` smoke test, and for Rust: `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace` (after `forge build` so the CLI ABI-drift test can check `out/`).

```bash
forge coverage --report summary     # coverage report
forge test --gas-report             # per-function gas report
forge build --sizes                 # contract sizes against the EIP-170 limit

# verify all four contracts on the explorer for a chain (see SECURITY.md)
ETHERSCAN_API_KEY=... python3 script/verify_sources.py <chainId>
python3 script/verify_sources.py <chainId> --dry-run   # print commands only
```

---

## Deploying it yourself

### Guided setup (recommended)

`registry-cli setup` is an interactive terminal wizard that configures, simulates, deploys and
checks an instance using the existing `script/Deploy.s.sol` (no key is ever written to disk):

- choose a built-in network (Base, Base Sepolia, OP Mainnet, Arbitrum One, Local Anvil) or a custom
  EVM chain, then verify the RPC's chain ID before continuing;
- unlock the deployer key without echo (or use `PRIVATE_KEY` from the environment), show its native
  balance and warn before a zero/low balance run;
- pick the admin address, optionally hand over the verifier / arbiter / disputer / auditor roles
  and renounce bootstrap roles;
- choose the payment token: built-in USDC on supported chains, a custom ERC-20 (checked for
  contract code), or explicit opt-in MockUSDC on chain 31337;
- show a full plan, run a **no-send simulation** first, then require explicit confirmation
  (`y` on test/local chains, typing `DEPLOY` on live networks) before broadcasting;
- read the deployment descriptor back, verify all four contracts hold code and every role is
  assigned as configured, then optionally run `script/verify_sources.py` for explorer verification;
- restore/remove any simulated `deployments/<chainId>.json` when a dry run or aborted run does not
  broadcast.

```bash
cargo build --release
./target/release/registry-cli setup
```

Non-interactive mode mirrors the deploy script's environment variables and reads the chain ID from
the RPC. It simulates first and only broadcasts when `--yes` is passed:

```bash
PRIVATE_KEY=0x... ALLOW_MOCK_USDC=true ./target/release/registry-cli setup \
  --non-interactive --dry-run --root . --rpc-url http://127.0.0.1:8545

PRIVATE_KEY=0x... ALLOW_MOCK_USDC=true ./target/release/registry-cli setup \
  --non-interactive --yes --root . --rpc-url http://127.0.0.1:8545
```

Setup flags: `--root <repo>` (default current dir), `--dry-run`, `--overwrite`, `--non-interactive`,
`--yes`. Non-interactive env vars are the same as the script: `PRIVATE_KEY`, `RPC_URL`/`--rpc-url`,
`ADMIN_ADDRESS`, `PAYMENT_TOKEN`, `ALLOW_MOCK_USDC`, `VERIFIER_ADDRESS`, `ARBITER_ADDRESS`,
`DISPUTER_ADDRESS`, `AUDITOR_ADDRESS`, `RENOUNCE_ADMIN`, `OVERWRITE_DEPLOYMENT`. `FORGE_BIN` and
`PYTHON_BIN` can override the tool binaries.

### Manual script

```bash
# local anvil (test only): chain 31337 requires explicit ALLOW_MOCK_USDC=true to deploy MockUSDC
anvil --port 8545
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
  ALLOW_MOCK_USDC=true \
  forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast

# Base Sepolia testnet (test USDC address is built in)
PRIVATE_KEY=$DEPLOYER_KEY \
  forge script script/Deploy.s.sol --rpc-url https://sepolia.base.org --broadcast

# Base mainnet (real USDC address is built in)
PRIVATE_KEY=$DEPLOYER_KEY \
  forge script script/Deploy.s.sol --rpc-url https://mainnet.base.org --broadcast
```

Environment variables:

| Variable | Purpose |
|---|---|
| `PRIVATE_KEY` | deployer signing key (required by the script) |
| `ADMIN_ADDRESS` | receives all roles; defaults to the deployer. Must be non-zero. Use a Safe multisig for anything real. |
| `PAYMENT_TOKEN` | ERC-20 for offers/royalties; must have code. Defaults to USDC on chains 10, 8453, 42161 and 84532. Required on any other chain. |
| `ALLOW_MOCK_USDC` | explicit opt-in (`true`) to deploy a test-only `MockUSDC` on chain 31337 when no `PAYMENT_TOKEN` is set |
| `VERIFIER_ADDRESS` | optional handover: receives `VERIFIER_ROLE` on WorkRegistry |
| `ARBITER_ADDRESS` | optional handover: receives `ARBITER_ROLE` on WorkRegistry and LicenseRegistry |
| `DISPUTER_ADDRESS` | optional handover: receives `DISPUTER_ROLE` on LicenseRegistry |
| `AUDITOR_ADDRESS` | optional handover: receives `AUDITOR_ROLE` on ModelRegistry |
| `RENOUNCE_ADMIN` | after granting all four handover roles, deployer renounces every bootstrap role (requires all four addresses) |
| `OVERWRITE_DEPLOYMENT` | allow replacing an existing `deployments/<chainId>.json` |

Role-handover variables require `ADMIN_ADDRESS == deployer` (the deployer must be able to call `grantRole`). The deploy script refuses to overwrite an existing deployment descriptor unless `OVERWRITE_DEPLOYMENT=true`.

Any EVM chain works with `forge script` + `--rpc-url`. The script writes a flat JSON descriptor to `deployments/<chainId>.json`:

```json
{
  "admin": "0x…", "chainId": 8453, "deployedAt": 1797402791, "deployer": "0x…",
  "licenseRegistry": "0x…", "mockPaymentToken": false, "modelRegistry": "0x…",
  "paymentToken": "0x…", "royaltyVault": "0x…", "startBlock": 0, "workRegistry": "0x…"
}
```

That file is gitignored by default; commit it (or publish it another way) when you want others to use your instance. `startBlock` is an advisory estimate (`block.number + 1` captured before broadcast; confirm the actual first transaction block on-chain before using it as an indexer start point).

### Verify sources

After broadcast, verify each contract on the chain's explorer, e.g. for Base:

```bash
ADMIN=0x...   # the ADMIN_ADDRESS used at deploy time
forge verify-contract <workRegistry>    contracts/WorkRegistry.sol:WorkRegistry \
  --chain <chainId> --constructor-args $(cast abi-encode "constructor(address)" $ADMIN)
forge verify-contract <licenseRegistry> contracts/LicenseRegistry.sol:LicenseRegistry \
  --chain <chainId> --constructor-args $(cast abi-encode "constructor(address,address)" $ADMIN <workRegistry>)
forge verify-contract <modelRegistry>   contracts/ModelRegistry.sol:ModelRegistry \
  --chain <chainId> --constructor-args $(cast abi-encode "constructor(address,address)" $ADMIN <licenseRegistry>)
forge verify-contract <royaltyVault>    contracts/RoyaltyVault.sol:RoyaltyVault \
  --chain <chainId> --constructor-args $(cast abi-encode "constructor(address,address)" <paymentToken> <licenseRegistry>)
```

### Roles and trust model

No role can move funds, alter a deed/scope hash, delete history, or upgrade the contracts. Roles gate curation and safety actions, and **some roles can suspend or void grants** — treat them as trusted keys and hand them to independent holders (e.g. a multisig with artist/guild representation) or renounce them after handover:

| Role | Held by (as deployed) | Can do | Cannot do |
|---|---|---|---|
| `VERIFIER_ROLE` (Work) | `ADMIN_ADDRESS` | verify `Claimed` claims; verify / dispute collective works roots | verify a `Disputed` claim; move tokens; edit terms |
| `DISPUTER_ROLE` (License) | `ADMIN_ADDRESS` | flag an `Active` grant as `Disputed` (suspends it; sets `revokedAt`) | issue or revoke grants; move funds |
| `ARBITER_ROLE` (Work & License) | `ADMIN_ADDRESS` | resolve disputes (reinstate only with an existing attestation, or void), `voidGrant` | delete history; alter a deed hash; reinstate an unverified claim |
| `AUDITOR_ROLE` (Model) | `ADMIN_ADDRESS` | anchor or clear a coverage attestation (manifest must be active with live declarations) | declare licenses for labs; move funds |
| `DEFAULT_ADMIN_ROLE` | `ADMIN_ADDRESS` | regrant / revoke the roles above | anything the specific roles cannot do |

`VERIFIER`, `ARBITER`, `DISPUTER`, `AUDITOR` roles are the only privileged actions. When an underlying work or collective root is disputed/voided, a grant's stored `status` remains `Active`, but it stops being live/usable: `isActive`, `isAuthorizedUser` and `isWorkCovered` return false dynamically. The contracts are non-upgradeable by design.

### Inspecting a deployment

`registry-cli` is a Rust binary that reads `deployments/<chainId>.json` and makes read-only calls; no website or indexer is required.

```bash
cargo run --release -p ailr-cli -- --rpc-url https://mainnet.base.org grant 8453 42
cargo run --release -p ailr-cli -- --rpc-url https://mainnet.base.org manifest 8453 1
```

Subcommands: `work`, `grant`, `offer`, `manifest`. `--rpc-url` defaults to `$RPC_URL`, or `http://127.0.0.1:8545` on chain 31337. When built, the binary is at `target/release/registry-cli`.

The CLI fails loudly: any RPC error is surfaced, the endpoint's `eth_chainId` must match the requested `chainId`, and every contract address is checked for code before a read is reported. Manifest output marks whether each declared license is live for the operator. A unit test compares the hand-written `sol!` structs against the compiled Solidity artefacts (`out/`) so they cannot drift silently.

#### Interactive TUI (registry-tui)

`registry-tui` is a read-only terminal UI over the same deployment descriptor, client
library and RPC checks. It never sends transactions; RPC work runs in a background async
worker while the UI stays responsive.

```bash
# local anvil (after deploying with ALLOW_MOCK_USDC=true as above)
cargo run --release -p ailr-cli --bin registry-tui -- 31337 --rpc-url http://127.0.0.1:8545

# any other chain: deployments/<chainId>.json is read from --deployments-dir (default: deployments)
cargo run --release -p ailr-cli --bin registry-tui -- 8453 --rpc-url https://mainnet.base.org
# or: CHAIN_ID=8453 RPC_URL=https://mainnet.base.org registry-tui
```

Tabs: **Works**, **Grants**, **Offers**, **Manifests** (counts loaded at connect). Selecting an
id lazily fetches and caches its detail (fields, status, live/liveness flags, timestamps in
UTC, and for manifests the declared licenses with holder and live-for-operator markers).

| Key | Action |
|---|---|
| `↑`/`k`, `↓`/`j` | Move selection in the active tab |
| `PgUp` / `PgDn` | Move selection by 10 ids |
| `Home`/`g`, `End`/`G` | First / last id |
| `Enter` | Reload the selected item |
| `[` / `]` | Scroll the detail pane up / down |
| `Tab` / `Shift-Tab` (or `l` / `h`) | Next / previous tab |
| `1`–`4` | Jump directly to a tab |
| `/` | Jump to an id prompt (digits only; validates against loaded totals) |
| `r` | Reconnect / refresh endpoint checks and totals |
| `?` | Help overlay |
| `q` / `Ctrl-C` | Quit |

On connect the TUI checks `eth_chainId` and that every registry address holds code; failures
are shown in the header/status bar (press `r` to retry) rather than reported as data.

Hashing helpers using the registry conventions:

```bash
registry-cli hash deed --file deed.txt      # preferred: keeps deed text out of shell history
registry-cli hash deed "VOICE LICENSE DEED v1 — full text …"   # visible in shell history
registry-cli hash scope scope.json          # canonical JSON hashed
registry-cli hash manifest manifest.json
registry-cli hash report report.json
registry-cli hash merkle 7 9                # prints root + sorted leaves/proofs as JSON
```

---

## Off-chain conventions

The chain stores commitments, not prose. Conventions are implemented once in the Rust crate [`crates/encoding`](crates/encoding/src/lib.rs) and pinned by golden-vector tests:

| Thing on-chain | How it is computed |
|---|---|
| `contentHash` | `keccak256` of the asset, or of a canonical set manifest |
| `deedHash` | `keccak256("ailr:v1:deed:" ++ deed text UTF-8)` — full legal text lives on IPFS/Arweave |
| `scopeHash` | `keccak256("ailr:v1:scope:" ++ canonicalJson(scopeObject))` — machine-readable terms (ODRL-style) |
| `manifestHash` | `keccak256("ailr:v1:manifest:" ++ canonicalJson(manifestObject))` — model manifest |
| `reportHash` | `keccak256("ailr:v1:report:" ++ canonicalJson(usageReport))` |
| Merkle leaf for work id | `keccak256(keccak256(abi.encode(workId)))` |

Each digest is **domain-separated** with a versioned prefix (`ailr:v1:<type>:`), so a payload hashed for one role cannot be reinterpreted as another. `canonicalJson` sorts object keys, removes whitespace, and rejects non-integer JSON numbers — use integers or strings for decimals (e.g. `"0.0004"`), never floats. Merkle trees sort work ids ascending and reject duplicates, making roots independent of input order. The contracts treat all these hashes as opaque `bytes32`, so the convention can be versioned without contract changes.

---

## Security

**This code has had five internal audit reports — the initial audit and four follow-ups (see [`AUDIT.md`](AUDIT.md), [`AUDIT-FOLLOWUP.md`](AUDIT-FOLLOWUP.md), [`AUDIT-FOLLOWUP-2.md`](AUDIT-FOLLOWUP-2.md), [`AUDIT-FOLLOWUP-3.md`](AUDIT-FOLLOWUP-3.md), [`AUDIT-FOLLOWUP-4.md`](AUDIT-FOLLOWUP-4.md)) — but has not been independently audited. Do not deploy it with real money or real artists' rights until an external review is done. Residual observations are tracked in [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md).**

Hardening already applied (one branch per finding in the git history; follow-up 4 fixes include zero-address auth rejection, exclusive `validTo`/offer-expiry boundaries, self-transfer no-op, O(log n) history lookups, manifest deactivation cleanup, and CLI/wizard hardening): collective grants require a registered, verifier-attested works root owned by the grantor; grant state is written before minting and all state-changing entry points share a reentrancy guard (including WorkRegistry); disputes/voids of a work or root suspend its grants; arbiters cannot reinstate unverified claims and verifiers cannot overturn disputes; work/root verification and grant activity are recorded as append-only interval histories, so `wasValidAt`/`wasVerifiedAt` answers for a past timestamp are stable across later disputes and reinstatements (a `Voided` adjudication still marks a grant as never valid by design) and pre-dispute arrears remain settleable after reinstatement; ownership and rental histories are append-only intervals so former owners/renters can settle their periods while new holders cannot settle pre-acquisition periods; the vault settles periods inside the grant window (including in arrears after expiry/revocation/dispute), requires the source verified and the grant continuously active for the whole period (revocation/supersede/dispute gaps rejected, even after reinstatement), with non-zero `units`/`reportHash` and no future periods, rejecting voided grants, and credits the amount actually received; offers/grants reject expired windows; manifest updates/unlinks clear declarations and coverage, coverage requires live declarations, and declarations are capped at 64; deploy script and CLI input/endpoint/error handling hardened.

Remaining limits, deliberately accepted for v0:

- **Verification is only as good as the verifier.** Anyone can file a claim; an imposter's claim stays `Claimed` and is never licensable. There is no on-chain duplicate-content detection; disputes/voids are still role-gated (verifier/arbiter keys). Hand roles to independent holders.
- **Roles can suspend or void grants.** `DISPUTER_ROLE` can suspend and `ARBITER_ROLE` can void any grant; `DEFAULT_ADMIN_ROLE` can regrant roles. None can move funds, alter hashes or delete history.
- **`wasValidAt` is lightweight.** Exact historical reconstruction (transfers, dispute windows) requires replaying events through an indexer.
- **Collective (Merkle-root) grants pay one `beneficiary`.** Splitting internal royalties among a collective is off-chain.
- **Scope terms are not enforced on-chain.** `uses`, `territory`, `sublicensing` live only in the hashed scope JSON; ERC-4907 rental is blocked for exclusive grants and holder-only, but other scope limits are an audit/off-chain matter.
- **Royalty payments are final and non-rescuable.** There is no admin or reversal path; ERC-20 tokens sent directly to the vault (not via `payLicense`) are unrecoverable. Beneficiaries need to be able to call `withdraw`/`withdrawTo`.
- **Model artefacts are not bound on-chain.** Use C2PA-style manifests attached to the model file and reference their hash in your manifest.
- **No privacy on a public chain.** Deed text, rate cards and usage data stay off-chain; only hashes and scope commitments are public.

---

## Roadmap (non-breaking, optional)

- [x] Security audit remediation (C1–C6, H1–H7, M1–M13, L1–L13 — see `AUDIT.md` and git history)
- [ ] Independent external audit
- [ ] EIP-712 signed claims/grants so artists can claim without holding gas (relayer-paid)
- [ ] Public read-only site / indexer reference implementation
- [ ] Staked optimistic challenges for disputes instead of role-gated `dispute`
- [ ] Usage-report schema + sample auditor workpaper format
- [ ] Member-chain scaffold (Besu QBFT docker-compose, 5 validators + full-node profile) + instance descriptor spec
- [ ] Role-handover and role-audit scripts
- [ ] Deploy to Base mainnet + verify sources

---

## License &amp; contributing

[MIT](LICENSE). Fork it, deploy it, improve it. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for development checks and [`CHANGELOG.md`](CHANGELOG.md) for changes.
