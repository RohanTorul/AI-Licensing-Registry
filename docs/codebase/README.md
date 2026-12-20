# AILR Codebase Documentation

This directory is a complete, code-level guide to the Open AI Licensing Registry
(AILR) repository. It explains what each contract, script and Rust module does,
how the pieces fit together, what the security and trust assumptions are, and
where to look when changing or deploying the system.

> **Important status note (applies to every document here)**
>
> The smart contracts have been through **five internal audit reports** (the
> initial audit and four follow-ups: `AUDIT.md`, `AUDIT-FOLLOWUP.md`,
> `AUDIT-FOLLOWUP-2.md`, `AUDIT-FOLLOWUP-3.md`, `AUDIT-FOLLOWUP-4.md`). They have
> **not** been independently audited. Do not deploy them with real money, real
> artists' rights or production traffic until an independent audit has been
> completed.
>
> Originally these documents were written without touching source; the follow-up
> 4 findings were then fixed in a separate commit with regression tests, and the
> docs below were updated to match. Open/residual observations are tracked in
> [`CONCERNS.md`](./CONCERNS.md).

---

## Documentation map

| Document | What it covers | Best for |
|---|---|---|
| [`README.md`](./README.md) | This index, repository map, quick orientation, reading paths | Everyone |
| [`architecture.md`](./architecture.md) | System architecture, actors, data model, state machines, flows, time/history model, commitments, payments, trust boundaries | Architects, auditors, senior developers |
| [`contracts.md`](./contracts.md) | Contract-by-contract API reference: storage, structs, events, errors, every function, modifiers, revert conditions, edge cases | Solidity developers, integrators, auditors |
| [`offchain-rust.md`](./offchain-rust.md) | Rust workspace: encoding library, shared CLI library, `registry-cli`, guided setup wizard, `registry-tui` | Rust developers, tooling users |
| [`operations.md`](./operations.md) | Build/test commands, deployment, role handover, source verification, CI, environment variables, troubleshooting, monitoring | Deployers, DevOps, operators |
| [`testing.md`](./testing.md) | Every Foundry and Rust test suite, fuzz/invariant coverage, test gaps, how to run subsets | Contributors, reviewers |
| [`glossary.md`](./glossary.md) | 12-section explanation-block glossary covering every technical term used in the codebase and docs (EVM/Solidity, ERC standards, testing, Rust/RPC, legal/compliance, media pipeline, Git/publishing) | Newcomers, non-specialist stakeholders |
| [`CONCERNS.md`](./CONCERNS.md) | Findings and observations from the documentation review (no code changes made) | Maintainers, implementers, auditors |

### Explanation blocks used in these docs

Technical terms are explained in indented blockquote "explanation blocks" the first
time they appear, for example:

> **Explanation — ERC-721**
> ERC-721 is the Ethereum standard for a non-fungible token (NFT): each token has a
> unique numeric `tokenId` and an owner. In AILR, every work claim and every license
> grant is an ERC-721 token; the token's on-chain owner is not necessarily the same as
> the license's payee (`beneficiary`) or renter (`user`).

All of those terms are also collected in [`glossary.md`](./glossary.md).

---

## The repository in one screen

```
contracts/
  Types.sol                 Shared enums and structs (Work, Grant, Offer, Manifest payloads)
  WorkRegistry.sol          Soulbound ERC-721 work claims, verifier gate, collective works roots
  LicenseRegistry.sol       License grant ERC-721s, standing offers, ERC-4907 rentals, EIP-5192 locks
  ModelRegistry.sol         Model manifests, declared license tokens, auditor coverage anchors
  RoyaltyVault.sol          Metered usage settlement in one ERC-20, 100% to grant beneficiary
  interfaces/
    IERC4907.sol            ERC-4907 rental interface (userOf / userExpires / setUser)
    IERC5192.sol            EIP-5192 soulbound interface (locked)
  libraries/Time.sol        Safe block.timestamp -> uint64 conversion
  mocks/MockUSDC.sol        Test-only 6-decimal mintable ERC-20 (local chain only, explicit opt-in)

script/
  Deploy.s.sol              Foundry deployment script for all four contracts + descriptor
  verify_sources.py         Explorer source-verification helper using cast + forge

crates/
  encoding/                 Off-chain canonical JSON, domain-separated hashes, Merkle tree
  cli/                      Shared client library, registry-cli, guided setup, registry-tui

test/                       Foundry test suites (unit, fuzz, invariants, reentrancy, demo)
.github/workflows/ci.yml    Solidity + Rust CI pipeline
foundry.toml                Foundry compiler / fuzz / invariant / lint configuration
Cargo.toml                  Rust workspace definition

docs/
  codebase/                 This documentation set
  FEATURES.md               Stakeholder feature summary and gap/roadmap analysis
  infographic.html          Self-contained interactive protocol infographic
  video/                    Narrated overview videos, storyboards and media build pipeline

AUDIT.md                    Initial audit findings C1–C6, H1–H7, M1–M13, L1–L13
AUDIT-FOLLOWUP.md           Follow-up review R1–R17
AUDIT-FOLLOWUP-2.md         Merge review S1–S10
AUDIT-FOLLOWUP-3.md         Final review, G1 + doc nits
AUDIT-FOLLOWUP-4.md         Full codebase audit F-01..F-10 + revalidated C-items
SECURITY.md                 Audit status, CI checks, deployment checklist
DESIGN.md                   Original product/protocol design memo
README.md                   Top-level quickstart, deployment guide, role table
```

### Runtime relationships (contract wiring)

```
                     ┌──────────────────────────┐
                     │        WorkRegistry      │
                     │  claims / verification   │
                     │  works roots / disputes  │
                     └────────────┬─────────────┘
                                  │ workRegistry (immutable)
                                  ▼
┌──────────────┐      ┌──────────────────────────┐      ┌──────────────────────────┐
│ RoyaltyVault │◄─────│     LicenseRegistry      │─────►│      ModelRegistry       │
│ paymentToken │ lic. │ grants / offers / rentals│      │ manifests / declarations │
│ (immutable)  │      │ disputes / history       │      │ coverage attestations    │
└──────────────┘      └──────────────────────────┘      └──────────────────────────┘
       ▲                        ▲                                    ▲
       │ payLicense             │ grant / acceptOffer                 │ publish / declare /
       │ withdraw / withdrawTo  │ setUser / revoke / dispute ...      │ attestCoverage
       │                        │                                    │
     lab / renter             artist / lab / arbiter                 operator / auditor
```

`RoyaltyVault` holds a reference to `LicenseRegistry`; `LicenseRegistry` holds a
reference to `WorkRegistry`; `ModelRegistry` holds a reference to `LicenseRegistry`.
All four references are `immutable` constructor arguments — there are no proxy
contracts, upgrade functions or admin-settable addresses.

---

## Core protocol in one paragraph

An artist claims a creative work in `WorkRegistry` (soulbound claim NFT, initially
`Claimed`). A key with `VERIFIER_ROLE` verifies it (`Verified`), making it licensable.
The artist creates a grant directly or publishes a standing offer in
`LicenseRegistry`; accepting an offer with a price pays the offer's beneficiary
directly in an ERC-20 token and mints a license token. A license records a `grantor`,
a `beneficiary` (royalty payee), a `deedHash` (legal text commitment), a
`scopeHash` (machine-readable terms commitment), a validity window, transferability
and exclusivity. Licenses can be soulbound (EIP-5192), transferred (if allowed),
time-rented (ERC-4907), revoked, superseded, disputed or voided; all state changes
append history and events rather than deleting records. The license holder (or an
authorized renter) can settle metered usage in `RoyaltyVault`, which credits the
grant's beneficiary 100% in one fixed ERC-20 with no protocol fee or admin rescue.
Operators publish model manifests in `ModelRegistry`, declare which license tokens
they hold, and an auditor anchors a coverage attestation UID.

---

## Quick commands

```bash
# Solidity
forge build
forge test
forge test --match-test test_EndToEndDemo -vv

# Rust
cargo test --workspace
cargo build --release

# Guided deployment wizard (interactive)
./target/release/registry-cli setup

# Read-only inspection
./target/release/registry-cli --rpc-url http://127.0.0.1:8545 work 31337 1
./target/release/registry-tui 31337 --rpc-url http://127.0.0.1:8545

# Off-chain hashing helpers
./target/release/registry-cli hash scope scope.json
./target/release/registry-cli hash merkle 7 9
```

On Windows/Git Bash in this workspace, `forge`/`anvil`/`cast` live in
`/c/Users/Dell/.foundry/bin`; add that directory to `PATH` before running Foundry
commands. See [`operations.md`](./operations.md) for the full command reference.

Current verified baseline (after the audit follow-up 4 fixes):

- Foundry test suite: **131 test cases passed** across 11 suites (including one
  invariant suite that executes five state-machine invariants; fuzz runs = 256,
  invariant runs = 64, depth = 32). The new `AuditFollowup4Test` suite contains 9
  regression tests.
- Rust workspace: **55 tests passed** (`ailr-encoding`: 16, `ailr-cli` library:
  21, `registry-cli` binary + setup: 18); one of those is an ABI-drift test that
  compares the hand-written `sol!` Rust structs against compiled Foundry ABI
  artifacts in `out/`.

---

## Reading paths

| If you are... | Read in this order |
|---|---|
| A new developer | `README.md` → `glossary.md` → `architecture.md` → `contracts.md` → `offchain-rust.md` |
| An auditor / security reviewer | `architecture.md` → `contracts.md` → `testing.md` → `CONCERNS.md` → `AUDIT*.md` |
| A deployer / operator | `operations.md` → `offchain-rust.md` (setup wizard) → `contracts.md` (roles/trust) → `SECURITY.md` |
| An AI lab / integrator | `glossary.md` → `architecture.md` (flows, payments, history) → `contracts.md` (API) → `offchain-rust.md` (hashing + CLI) |
| An artist / stakeholder | `glossary.md` → `../FEATURES.md` → `architecture.md` (flows and trust model) |
| A Rust contributor | `offchain-rust.md` → `architecture.md` → `testing.md` |

---

## Conventions in this documentation

- **`file::symbol`** notation refers to a Solidity function, Rust function, struct
  or field, e.g. `RoyaltyVault::payLicense` or `Types.Grant`.
- Numeric enum values are listed because they are part of the ABI and are returned
  as `uint8` by public getters (`getWork`, `grantOf`, `offerOf`, `getManifest`).
- Times are Unix seconds stored as `uint64`; `0` is used as a sentinel in several
  fields. Each field's zero semantics are documented explicitly where relevant.
- "Half-open interval" means `[start, end)` — `start` is included, `end` is not.
  This matters for dispute, revocation and royalty-period boundary tests.
- "Revert" means the transaction/eth_call fails with a custom Solidity error or an
  OpenZeppelin `AccessControlUnauthorizedAccount` / ERC-721 error.
- Addresses shown in examples are local Anvil/test addresses or documented built-in
  USDC addresses; never reuse test keys with real funds.

---

## Related existing documents

- [`../../docs/README.md`](../README.md) — documentation hub, upload/publishing notes and map of every document.
- [`../../CONTRIBUTING.md`](../../CONTRIBUTING.md) — development setup, required checks, secrets, commits and media/LFS guidance.
- [`../../CHANGELOG.md`](../../CHANGELOG.md) — current snapshot, audit-follow-up-4 fixes and residual risks.
- [`../FEATURES.md`](../FEATURES.md) — plain-English feature summary by stakeholder
  and P0–P3 gap/roadmap analysis.
- [`../infographic.html`](../infographic.html) — interactive single-page protocol
  infographic.
- [`../video/README.md`](../video/README.md) — narrated video sources, rebuilt media,
  captions and build pipeline.
- [`../../DESIGN.md`](../../DESIGN.md) — original design memo; note the repo-status
  note at the top says the shipped code is the standalone, fee-free registry.
- [`../../SECURITY.md`](../../SECURITY.md) — audit status, CI checks, deployment
  checklist.
- [`../../AUDIT.md`](../../AUDIT.md) and follow-ups — full audit finding history.
