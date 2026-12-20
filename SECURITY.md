# Security policy

> [!WARNING]
> **Experimental, not independently audited.** The contracts have internal audit
> reports only (initial audit + follow-ups 1–4). Do not deploy with real money,
> real artists' rights or production traffic until an independent external audit is
> complete. Current fixed/residual finding status is tracked in
> [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md).

## Reporting a vulnerability

Please report suspected vulnerabilities privately to the repository maintainers (do not open a public issue with exploit details). Include the affected contract/function, a reproduction (Foundry test if possible) and impact.

## Audit status

Audit trail (all in this repo):

| Report | Scope |
|---|---|
| [`AUDIT.md`](AUDIT.md) | initial critical audit: C1–C6, H1–H7, M1–M13, L1–L13 |
| [`AUDIT-FOLLOWUP.md`](AUDIT-FOLLOWUP.md) | follow-up review of the C/H/M/L fixes: R1–R17 |
| [`AUDIT-FOLLOWUP-2.md`](AUDIT-FOLLOWUP-2.md) | merge review of the R fixes: S1–S10 (merge-blocking S1–S3 + polish) |
| [`AUDIT-FOLLOWUP-3.md`](AUDIT-FOLLOWUP-3.md) | final merge review of the S fixes: mergeable; G1 (grant dispute-gap history) + doc nits |
| [`AUDIT-FOLLOWUP-4.md`](AUDIT-FOLLOWUP-4.md) | full codebase audit of contracts, Rust tools, tests, scripts and docs: F-01..F-10 new findings + revalidated C-01..C-23; fixes tracked in git and residuals in [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md) |

- Every finding from the first three reviews (C/H/M/L, R1–R17, S1–S10, G1) was remediated on its own `audit/<id>-*` branch and merged with tests into `audit-fix-2026-12-16`; `git log --merges` shows the per-finding merges.
- Follow-up 4 findings F-01–F-08 and most actionable C-items were fixed with regression tests; accepted/residual items (design-level payment/reporting gaps, root-squatting, token-trust assumptions, etc.) are listed in [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md).
- **The code has still not been independently audited.** Do not deploy with real money or real artists' rights before an external review.

## Checks enforced in CI

`.github/workflows/ci.yml` runs, on every push/PR:

Solidity (Foundry):
- `forge fmt --check`
- `forge build --sizes -D warnings`
- `forge lint -D warnings`
- `forge test -vv` (unit, fuzz, invariants, reentrancy/constructor guards, end-to-end demo)
- deploy script smoke test on `anvil` (with `ALLOW_MOCK_USDC=true`)
- `verify_sources.py 31337 --dry-run` smoke test (checks the four `forge verify-contract` commands)

Rust:
- `forge build` (so the CLI ABI-drift test has artefacts)
- `cargo fmt --all -- --check`
- `cargo clippy --workspace --all-targets -- -D warnings`
- `cargo test --workspace`

Local equivalents:

```bash
forge fmt --check && forge build --sizes -D warnings && forge lint -D warnings && forge test -vv
cargo fmt --all -- --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace
forge coverage --report summary
forge test --gas-report
```

## Deployment checklist

1. Deploy from a clean environment with a dedicated `PRIVATE_KEY` (never a test key); set `ADMIN_ADDRESS` to a multisig if possible.
2. Use the handover env vars (`VERIFIER_ADDRESS`, `ARBITER_ADDRESS`, `DISPUTER_ADDRESS`, `AUDITOR_ADDRESS`) and `RENOUNCE_ADMIN=true`, or run a follow-up role handover as the admin.
3. Verify contract sources with `python3 script/verify_sources.py <chainId>` (needs `ETHERSCAN_API_KEY`).
4. Publish `deployments/<chainId>.json` and the hashing conventions (`crates/encoding`) used for deeds/scopes/manifests/reports.
5. Remember that `DISPUTER_ROLE` can suspend and `ARBITER_ROLE` can void any grant (they cannot move funds or alter hashes); assign them to independent, accountable holders.
