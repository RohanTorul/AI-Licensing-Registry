# AILR Documentation Hub

Start here for the AI Licensing Registry (AILR). This page collects every
document in the repository and explains how they fit together.

> [!WARNING]
> **Experimental, unaudited software — do not deploy with real money or real
> artists' rights.** The contracts have had internal audit reports only (initial
> audit + follow-ups 1–4); they have **not** been independently audited. See
> [`../SECURITY.md`](../SECURITY.md) and
> [`codebase/CONCERNS.md`](codebase/CONCERNS.md).

## New reader path

1. [`../README.md`](../README.md) — project overview, flow diagram, quickstart,
   deployment guide and trust summary.
2. [`codebase/glossary.md`](codebase/glossary.md) — explanation blocks for every
   technical term (EVM, ERC standards, hashing, roles, testing, Rust tooling,
   media pipeline, Git/publishing and legal/compliance terms).
3. [`codebase/architecture.md`](codebase/architecture.md) — how the contracts,
   state machines, histories, commitments and payments fit together.
4. [`../contracts/README.md`](../contracts/README.md) — contract rules and known
   limits at a glance.
5. [`codebase/contracts.md`](codebase/contracts.md) — complete contract-by-contract
   API reference (storage, structs, events, errors, every function and edge case).

## Complete codebase documentation (`docs/codebase/`)

| Document | Description |
|---|---|
| [`codebase/README.md`](codebase/README.md) | Codebase guide index, repository map, reading paths, verified baseline |
| [`codebase/architecture.md`](codebase/architecture.md) | Architecture, actors/trust model, data model, state machines, end-to-end flows, historical interval model, hashing, payments, security model, limitations |
| [`codebase/contracts.md`](codebase/contracts.md) | Every contract, struct/enum, error, event and external/public function with revert conditions and integration gotchas |
| [`codebase/offchain-rust.md`](codebase/offchain-rust.md) | `ailr-encoding`, shared `ailr-cli` library, `registry-cli`, guided setup wizard, `registry-tui` (worker/model/UI/keybindings), ABI-drift check |
| [`codebase/operations.md`](codebase/operations.md) | Build/test commands, environment variables, deployment/guided setup, descriptor schema, source verification, CI, role handover, troubleshooting, monitoring |
| [`codebase/testing.md`](codebase/testing.md) | All Foundry/Rust tests, fuzz/invariant explanation, test counts, coverage gaps |
| [`codebase/glossary.md`](codebase/glossary.md) | Standalone explanation blocks for all technical terms used across the docs |
| [`codebase/CONCERNS.md`](codebase/CONCERNS.md) | Current status of every review/audit finding: fixed, partial, residual, accepted; verification evidence |

## Stakeholder, visual and media docs

| Document | Description |
|---|---|
| [`FEATURES.md`](FEATURES.md) | Stakeholder plain-English dictionary, feature summary by role, P0–P3 roadmap of needed features |
| [`infographic.html`](infographic.html) | Self-contained interactive protocol infographic (open in a browser) |
| [`video/README.md`](video/README.md) | Narrated videos: **v3 showcase** (`ailr-registry-showcase-1080p.mp4`, ~6:17, Qwen3-TTS 1.7B, detailed setup/use demo), still-kept v2 3:29 master + 19.4 MB compact, and original 2:19 cut; captions, storyboards, fonts and reproducible audio/video pipelines (Kokoro + Qwen3-TTS) |

## Security, audits and project governance

| Document | Description |
|---|---|
| [`../SECURITY.md`](../SECURITY.md) | Vulnerability reporting, audit status/trail, CI checks, deployment checklist |
| [`../AUDIT.md`](../AUDIT.md) | Initial internal audit: C1–C6, H1–H7, M1–M13, L1–L13 |
| [`../AUDIT-FOLLOWUP.md`](../AUDIT-FOLLOWUP.md) | Follow-up of C/H/M/L fixes: R1–R17 |
| [`../AUDIT-FOLLOWUP-2.md`](../AUDIT-FOLLOWUP-2.md) | Merge review of R fixes: S1–S10 |
| [`../AUDIT-FOLLOWUP-3.md`](../AUDIT-FOLLOWUP-3.md) | Final merge review: G1 + doc nits |
| [`../AUDIT-FOLLOWUP-4.md`](../AUDIT-FOLLOWUP-4.md) | Full codebase audit snapshot: F-01..F-10 + revalidated C-items (see `codebase/CONCERNS.md` for post-fix status) |
| [`../CONTRIBUTING.md`](../CONTRIBUTING.md) | Development setup, required checks, style, testing, secrets, commits and media/LFS guidance |
| [`../CHANGELOG.md`](../CHANGELOG.md) | Current snapshot changes, audit follow-up 4 fixes and residual risks |
| [`../DESIGN.md`](../DESIGN.md) | Original design memo (historical context; repo note at top clarifies shipped scope) |
| [`../LICENSE`](../LICENSE) | MIT license |

## Publishing / upload notes

- **No secrets in git:** `.env*` (except `.env.example`), private keys, local
  `deployments/`, build outputs (`out/`, `cache/`, `broadcast/`, `target/`),
  Python caches and `docs/video/.build/` are ignored by `.gitignore`. Never commit
  real keys or API keys; use `.env` locally.
- **Line endings / binary assets:** `.gitattributes` normalizes text to LF, marks
  MP4/images/fonts as binary, and marks docs/media for GitHub language stats.
- **Large media:** `docs/video/*.mp4` are intentionally tracked (original 40 MB,
  v2 master 56.4 MB, compact 19.4 MB, v3 showcase 92.6 MB; all under 100 MB per-file limits). If a
  host requires LFS or release assets, follow `CONTRIBUTING.md` (`git lfs
  migrate` or upload videos as release assets) — do not delete the originals.
- **Branch:** `main` is the release branch; `audit-fix-2026-12-16` is an older
  historical branch. Configure your remote and ensure CI runs on `main`.
- **Independent audit:** still pending. Do not present this repository as
  production-ready or independently audited.
