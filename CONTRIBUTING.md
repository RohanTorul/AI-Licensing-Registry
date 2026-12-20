# Contributing to AILR

Thanks for helping improve the Open AI Licensing Registry (AILR). This project
is an **experimental, self-deployable registry** for licensing creative works and
voices to AI models. Read [`SECURITY.md`](SECURITY.md) and
[`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md) before deploying or
changing anything related to funds, roles or rights.

## Ground rules

- **Do not deploy with real money, real artists' rights or production traffic**
  until an independent security audit has been completed. Internal audit reports
  live in `AUDIT*.md`; they are not an external audit.
- **Never commit secrets**: private keys, `ETHERSCAN_API_KEY`, `.env` files, RPC
  URLs with API keys, or funded deployment descriptors. `.env.example` is a blank
  template; `.gitignore` covers `.env*`, local `deployments/`, `docs/video/.build/`,
  build outputs and editor/temp files.
- Keep changes small, tested and reviewable. Audit findings and design gaps are
  tracked in [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md).
- Preserve the protocol's deliberate invariants:
  - no protocol fee, fee switch, token issuance, or admin rescue over issued
    licenses/vault funds;
  - no proxy/upgrades; contract wiring addresses are constructor `immutable`;
  - append-only histories (no deletions/rewrites; disputes and voids are events/
    status changes with documented historical semantics);
  - soulbound semantics for `transferable == false`, exclusive-grant conflicts,
    reentrancy guards and checks-effects-interactions;
  - `validFrom` inclusive / `validTo` exclusive and `offerExpiresAt` exclusive.

## Development setup

Prerequisites: Foundry (`forge`, `anvil`, `cast`), Rust stable (with `rustfmt` and
`clippy`), and Python 3 (for `script/verify_sources.py`; optional media tooling
needs the packages documented in `docs/video/README.md`).

```bash
git clone --recursive <your-repo-url>
cd <repo>
# already cloned without --recursive:
git submodule update --init --recursive

forge build
forge test
cargo test --workspace       # run after forge build for the ABI-drift check
```

### Checks to run before opening a PR

```bash
# Solidity
forge fmt --check
forge build --sizes -D warnings
forge lint -D warnings
forge test -vv

# Rust (build contract artifacts first so the ABI-drift test has out/)
forge build
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
```

CI (`.github/workflows/ci.yml`) runs those checks plus an Anvil deploy-script
smoke test and a `verify_sources.py --dry-run` command-count check. Baseline at
the current commit: **131 Foundry tests + 55 Rust tests = 186**, all passing.

## What to test

- Any contract behavior change needs Foundry unit/fuzz/invariant coverage in
  `test/` and, where relevant, a regression test for the specific audit ID.
- Any Rust tool change needs unit tests (TUI model/render, setup helpers, worker,
  encoding vectors) and must keep the ABI-drift test green after `forge build`.
- See [`docs/codebase/testing.md`](docs/codebase/testing.md) for the full test map
  and known gaps, and [`docs/codebase/operations.md`](docs/codebase/operations.md)
  for deployment, role handover and verification procedures.

## Style and documentation

- Solidity is formatted by `forge fmt` with `solc 0.8.26`, `cancun`, optimizer
  200 and warnings denied. Rust uses `cargo fmt` and `clippy -D warnings`.
- Text files use LF line endings (`.gitattributes` normalizes them).
- Update documentation together with behavior: [`docs/codebase/`](docs/codebase/)
  is the complete codebase guide; root [`README.md`](README.md), [`SECURITY.md`](SECURITY.md),
  [`contracts/README.md`](contracts/README.md), [`docs/FEATURES.md`](docs/FEATURES.md),
  [`docs/infographic.html`](docs/infographic.html) and `docs/video/README.md`
  include status/audit/test-count facts.
- Explain new technical terms the first time they appear in docs; collect new
  glossary entries in [`docs/codebase/glossary.md`](docs/codebase/glossary.md).
- Record new review observations or residual risks in
  [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md) rather than silently
  leaving them undocumented.
- Keep `AUDIT*.md` reports as historical snapshots; document post-audit fixes and
  current status in `docs/codebase/CONCERNS.md`/`SECURITY.md`/git history.

## Commits, branches and media

- Work on a branch, write focused commit messages (e.g., `fix(audit-4): ...`,
  `docs: ...`), and include tests for fixes.
- Main branch is `main`. Do not force-push shared branches or rewrite published
  history (including without coordinating media/LFS changes).
- Media: `docs/video/` contains three MP4s plus posters/fonts (~116 MB tracked).
  Each file is under 100 MB, so a normal Git push is technically valid, but some
  hosts warn above 50 MB. If your Git host requires LFS or release assets, move
  the videos with `git lfs migrate`/release upload rather than deleting the
  originals; document the change in `docs/video/README.md`. Keep all rendered
  originals (original cut, v2 master, v2 compact) and never regenerate/delete
  media into `.build` tracked files (`docs/video/.build/` is ignored).

## Security issues

Do **not** open a public issue with exploit details. Follow
[`SECURITY.md`](SECURITY.md): report privately to the repository maintainers with
the affected contract/function, a reproduction (Foundry test if possible), and
impact. Include whether the issue touches funds, role keys, historical validity or
payments.

## License

By contributing you agree that your contributions are licensed under the
repository's [MIT License](LICENSE).
