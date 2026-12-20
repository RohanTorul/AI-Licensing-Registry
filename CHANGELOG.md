# Changelog

All notable changes to the AI Licensing Registry (AILR) are recorded here.
The format follows the spirit of Keep a Changelog; this project uses a `0.1.0`
working version and has not yet had an externally audited production release.

## [Unreleased] — 2026-12-20

### Added

- **Qwen3-TTS 1.7B showcase video** (`docs/video/ailr-registry-showcase-1080p.mp4`):
  16-scene, ~6:17, 1920×1080 / 30 fps motion-graphics showcase
  narrated locally with `Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice` (speaker `Aiden`,
  English, style instruction) via `docs/video/build_audio_qwen.py`, 66 narration
  parts, original synthesised soundtrack, captions (`captions-v3.srt`), poster
  (`poster-v3.jpg`), storyboard (`storyboard-v3.html`) and timeline (`timeline-v3.js`).
- Detailed start-to-finish setup scenes: build/prerequisites (clone, compile,
  131 Foundry + 55 Rust tests, Anvil), guided `registry-cli setup` six steps, and
  post-deploy verification of four contract bytecodes + eight `hasRole` checks
  from a fresh local Anvil chain 31337 run (handover + renounced admin).
- Live use demos refreshed against current code: claim/verify, 750 mUSDC offer,
  ERC-4907 rental, `ExclusiveNotRentable()`, transfer/revoke, manifest coverage
  (`coverageValid=true`), 100 mUSDC metered usage → 850 mUSDC withdrawn,
  dispute/reinstate/void, CLI/TUI inspection and five-report audit status.
- All previous videos preserved: original 2:19 cut, v2 3:29 master and compact
  v2 cuts remain in `docs/video/`; v1/v2 Kokoro pipeline untouched.

### Changed

- **Renamed the repository/folder to `AI-Licensing-Registry`** (setup walkthrough
  and setup scene now use `cd AI-Licensing-Registry`).
- **Renamed the project to AI Licensing Registry (AILR)** across documentation,
  CLI/TUI output and tests, package descriptions, license attribution, the
  infographic, narration/timeline metadata, storyboards, posters and all four
  rendered videos (sizes/timings unchanged; video audio tracks reused).
- `docs/video/README.md` documents v3 deliverables, the local Qwen3-TTS 1.7B
  environment (Python 3.12 / torch cu128 / qwen-tts 0.1.1 / model download) and
  build commands; README links the new showcase.

## [0.1.0] — current snapshot (2026-12-18)

### Added

- **Four Solidity registries:**
  - `WorkRegistry` — permissionless soulbound work claims, verifier attestations,
    works roots (collective Merkle roots), disputes/adjudication, append-only
    verified-interval history.
  - `LicenseRegistry` — ERC-721 license grants, standing offers, exclusive
    non-transferable grants, EIP-5192 `locked()`, ERC-4907 rentals (owner-only
    `setUser` security deviation), revoke/supersede/dispute/void/adjudicate
    lifecycle, collective Merkle-root grants, append-only owner/rental/grant
    histories, EIP-165 interface support.
  - `ModelRegistry` — operator manifests, bounded declaration of up to 64 held/
    rented licenses, auditor coverage anchors, dynamic `isDeclarationLive`/
    `isCoverageValid` checks, terminal deactivate cleanup.
  - `RoyaltyVault` — metered usage settlement in one immutable ERC-20, 100% to the
    grant beneficiary, no protocol fee/admin/rescue/upgrade; arrears settlement
    and fee-on-transfer-safe crediting.
- **Rust workspace (`crates/`):**
  - `ailr-encoding` — canonical JSON, domain-separated `ailr:v1:<type>` hashes,
    duplicate-rejecting sorted Merkle tree/proofs with golden vectors.
  - `ailr-cli` library + binaries:
    - `registry-cli` — read-only `work`/`grant`/`offer`/`manifest` inspection,
      hashing helpers, and guided `setup` deployment wizard (interactive and
      non-interactive modes, simulation/confirmation, descriptor backup,
      post-deploy code + role verification, optional source verification).
    - `registry-tui` — read-only terminal UI over Works/Grants/Offers/Manifests
      with async RPC worker, lazy detail cache, help/jump overlays, and retry
      after descriptor/RPC errors.
- **Deployment and verification tooling:**
  - `script/Deploy.s.sol` — deploys all four contracts, built-in USDC defaults on
    chains 10/8453/42161/84532, local MockUSDC opt-in, role handover/renounce,
    descriptor anti-overwrite guard and schema.
  - `script/verify_sources.py` — constructor ABI encoding + `forge verify-contract`
    for all four contracts; clean descriptor validation; API key passed via child
    environment, never printed/argv.
- **Tests and CI:**
  - 131 Foundry tests across 11 suites (unit, fuzz, 5 state-machine invariants,
    reentrancy/token-safety, end-to-end demo, `AuditFollowup4Test` regressions).
  - 55 Rust tests (encoding golden vectors, TUI model/render, worker retry,
    setup wizard helpers, ABI-drift check against `out/`).
  - CI workflow with fmt/lint/clippy warnings-as-errors, size gate, Anvil deploy
    smoke test, and `verify_sources.py --dry-run` count check.
- **Documentation and media:**
  - Complete `docs/codebase/` guide (architecture, contract reference, off-chain
    Rust tooling, operations, testing, glossary, concerns).
  - `docs/FEATURES.md` stakeholder feature guide and P0–P3 roadmap.
  - Self-contained `docs/infographic.html` interactive infographic.
  - Narrated videos under `docs/video/`: original 2:19 cut, v2 3:29 master, and
    19.4 MB compact v2 with live demos, subtitles, storyboards and reproducible
    build pipeline.
  - `AUDIT*.md` internal audit trail (initial audit + follow-ups 1–4),
    `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `docs/README.md`.

### Fixed — audit follow-up 4 (`ea92726`)

- `LicenseRegistry.isAuthorizedUser(token, address(0))` now returns false.
- `validTo` unified as an exclusive license-window boundary across liveness,
  historical helpers (`wasValidAt`/`wasLicensedAt`/`wasActiveThroughout`/
  `wasLicensedThroughout`) and vault settlement (`periodEnd <= validTo`).
- ERC-721 self-transfers are no-ops for AILR history/renter state and only emit
  the standard `Transfer(owner, owner, tokenId)`.
- Offer expiry is exclusive on acceptance (`now >= offerExpiresAt` rejected),
  matching creation (`offerExpiresAt <= now` rejected).
- TUI worker remains alive after descriptor/config/RPC errors and retries on
  `Connect`/`r`; channel send failures surface in status.
- Historical interval lookups use binary search (`_startedCount`), reducing
  query gas from O(n) to O(log n) (storage growth residual remains).
- `LicenseRegistry.grantOf` reverts `UnknownGrant` for unknown ids; vault, CLI
  and TUI handle existence cleanly.
- `ModelRegistry.deactivate` clears coverage + declarations with events;
  `declareLicenses([])` and zero-coverage `clearCoverage` are no-ops.
- `verify_sources.py` no longer prints/puts API key in argv; validates required
  descriptor fields with clean errors.
- `post_deploy` fails when any `hasRole` RPC call errors instead of falsely
  reporting role verification success.
- Encoding docs/CLI help state exact domain-prefixed hash formulas.
- TUI detail scrolling uses wrapped `Paragraph::line_count`; `DescriptorBackup`
  restore returns errors; `env_bool` is case-insensitive; Hoodi added to testnet
  list; `MockUSDC.decimals()` returns 6; duplicate NatSpec/stale Time comment
  fixed; CLI/TUI show `coverageValid` (`isCoverageValid`).
- Built-in USDC test now cross-checks `script/Deploy.s.sol`.

### Changed / documented

- `docs/codebase/CONCERNS.md` now tracks fixed vs partial vs accepted residual
  findings; `AUDIT-FOLLOWUP-4.md` preserved as the audit snapshot.
- README top-level status warning, documentation hub, upload/media/LFS notes,
  `.gitignore`/`.gitattributes` hardening for secrets, build artifacts, OS/editor
  files, binary media and language statistics.

### Known limitations / security status

This snapshot is **not independently audited**. Known residual risks include:
payer-declared metered payments with no on-chain rate/report enforcement and no
forced payment (C-01/C-02); arbitrary ERC-20 offer-token trust/spoofing
(F-07/C-16); no `tokenURI` / EIP-5192 on Work tokens (C-12); code-presence-only
payment-token validation (C-15); permissionless first-come-first-served root
registration/squatting (C-22); permanent role immutability when `RENOUNCE_ADMIN`
leaves no admin (C-23); no on-chain royalty splits/resale royalty/refunds/fiat
rails/duplicate-content detection/scope-term enforcement; trusted role keys and
verifier/auditor attestations. See `docs/codebase/CONCERNS.md` and `SECURITY.md`.

### Repository notes

- Line endings normalized to LF (`.gitattributes`), binary media kept out of text
  diffs and marked as documentation for language statistics.
- Large videos are tracked under `docs/video/` (~208 MB total across four cuts,
  max 92.6 MB < 100 MB host limit); Git LFS/release-asset conversion is documented
  in `CONTRIBUTING.md` and `docs/video/README.md` if a host requires it.
