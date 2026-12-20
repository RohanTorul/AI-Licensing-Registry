# AILR — Stakeholder Feature Guide & What's Needed

> **Status:** experimental / internally audited only — see [`../SECURITY.md`](../SECURITY.md), [`../AUDIT-FOLLOWUP-4.md`](../AUDIT-FOLLOWUP-4.md) and current finding status in [`codebase/CONCERNS.md`](codebase/CONCERNS.md). Full document map: [`README.md`](README.md).

**In one sentence:** AILR is a public, open-source **license record office** for AI training data and
voice rights: artists register work, a trusted reviewer confirms it, they publish terms as fingerprints,
AI labs buy a license certificate, model "recipe cards" declare which licenses were used, auditors
stamp coverage, and metered payments flow **100% to the artist** — with no company, token, protocol fee,
or admin key that can change issued licenses or move the money.

---

## 1. The plain-English dictionary

| Technical name | Call it this | What it means in plain words |
|---|---|---|
| WorkRegistry / Work NFT | **Work Passport** | A permanent, non-transferable receipt saying "this key registered this work." |
| Claim / Claimed | **Register a work** | Anyone can list a work with its digital fingerprint; it is not licensable yet. |
| Verifier attestation / `Verified` | **Authorship review stamp** | A trusted reviewer confirms the claimant's evidence. Only stamped (verified) work can be licensed. |
| Works root | **Bundle Passport** | One pass covering a whole set of works (a collective catalogue) using one shared fingerprint. |
| `deedHash` / `scopeHash` | **Terms fingerprint** | Two digital fingerprints: one for the full legal text (kept off-chain), one for the machine-readable rules (uses, territory, rate). |
| Grant / AIL token | **License Certificate** | A unique, ownable certificate recording exactly what was licensed, by whom, to whom, for how long and under which terms fingerprint. |
| Soulbound / `locked()` | **Sealed certificate** | A certificate permanently tied to one holder; it can never be sold or transferred. |
| Exclusive | **Exclusive deal** | A sealed certificate that also cannot be rented out; only one live exclusive can exist per work. |
| Transferable | **Resale-capable certificate** | Can move to another holder only while the license is active, in date, and its underlying work is still verified. |
| ERC-4907 rental / `setUser` | **Temporary lending pass** | The holder can lend the *use* of a license to a named renter until an expiry date; never allowed on exclusives. |
| Merkle collective grant | **Multi-work Bundle License** | One certificate covers many works; a short proof shows any one work is inside the bundle. |
| Standing Offer / `createOffer` | **Public price tag** | The artist's open terms and price; any lab can accept without the artist being online. |
| `acceptOffer` | **Buy now** | Lab pays the price and receives the License Certificate immediately. |
| Model manifest | **Model Recipe Card** | A fingerprint + link describing a model and the licenses its operator says it uses. |
| `declareLicenses` | **Attach certificates** | Operator lists up to 64 live licenses it currently holds (or rents) on its recipe card. |
| Coverage attestation | **Audit stamp** | An auditor's seal, anchored on the recipe card, saying they reviewed coverage. It can go stale automatically. |
| Usage report / `reportHash` | **Usage bill** | A signed statement of how much a license was used in a period, plus its fingerprint. |
| RoyaltyVault / `payLicense` | **Royalty meter** | Accepts the usage payment, checks the period and payer, and credits the artist. |
| Beneficiary | **Payee** | The artist or chosen collective/treasury that receives the upfront price and all usage money. |
| Withdraw / withdrawTo | **Cash out** | The payee pulls their royalty balance to their own wallet or another address. |
| `wasValidAt` / intervals | **Truth timeline** | The tamper-evident history answers: was this valid at that moment? Dispute/revocation gaps never disappear. |
| Roles (`VERIFIER`, `ARBITER`, `DISPUTER`, `AUDITOR`, `ADMIN`) | **Custodian badges** | Limited, explicit powers: review, pause, resolve, audit, manage roles. None can touch funds or rewrite records. |
| Hashing / canonical JSON | **Fingerprint kit** | The one shared recipe so any language can recompute the same fingerprint for deeds, rules, manifests and bills. |
| CLI / TUI | **Read-only Dashboards** | Command-line and terminal tools that check the chain and show exactly what is recorded. |
| Deployment descriptor | **Installation sheet** | A small JSON file listing the four contract addresses for a chain, written by the deploy script. |

---

## 2. Feature summary by stakeholder

### A. Artists, voice actors & rightsholders

- **Register a work** — permissionless, soulbound Work Passport carrying a content fingerprint, a metadata link and a claimed date.
- **Get independently verified** — once reviewed, the work becomes licensable. Metadata is frozen after the review; later re-verification is controlled by an arbiter.
- **Keep legal text private, prove it exists** — the full deed and rate/scope terms stay off-chain (IPFS/Arweave); only their fingerprints are public.
- **Publish open terms** — set price (or free), payment token, time window, offer expiry, transferable/sealed, exclusive/standard and payee (artist, collective or treasury).
- **Sell without being online** — labs can accept the open offer at any time; upfront money goes directly to the payee, never through a platform account.
- **Get 100% of usage money** — no protocol fee; payments are credited to the payee's royalty account and cashed out with `withdraw` or `withdrawTo`.
- **Settle in arrears** — usage inside the license period can still be paid after the license/rental expires, or after a later revocation/supersede, for periods before that end.
- **Block resale where wanted** — sealed (soulbound) certificates are permanent; exclusive certificates cannot be transferred or rented.
- **Rent rights temporarily** — holder-only ERC-4907 rental for non-exclusive licenses, with expiry; rental history is kept so renters can settle what they accrued.
- **Protect history during disputes** — disputed work/root suspends every certificate resting on it; past valid periods stay provable and never flip; gaps never become payable.
- **Audit your own record** — CLI/TUI and open events let anyone inspect the complete trail without trusting a website.

### B. Collectives, guilds, agencies & labels

- **One Bundle Passport for many works** — register a works root, get it verified, and issue one license for a whole catalogue with per-work Merkle proofs.
- **One payee for the bundle** — upfront and usage money go to a designated beneficiary (e.g. a collective treasury). **Internal revenue splits are not on-chain yet.**
- **Explicit limits** — bundles cannot be exclusive and do not carry internal split logic; they still get verified-only gating and the same settlement rules.

### C. AI labs & model operators

- **Buy a license instantly** — accept any open offer; the upfront price is paid directly to the payee and a License Certificate is minted atomically. Expired windows/voided works revert; fee-on-transfer tokens are rejected.
- **Hold and use certificate rights** — transferable certificates can be reassigned while live; any certificate can be sealed to one holder; exclusives exist for single works.
- **Rent from holders** — receive a temporary use right from the holder, with a recorded start and expiry.
- **Publish a Model Recipe Card** — publish a manifest fingerprint + link for a model; update it (which clears old declarations and stale audit stamp), deactivate it one-way.
- **Attach held licenses** — declare up to 64 license certificates currently held or actively rented; invalid ones are rejected at declaration time.
- **Pay metered usage** — submit `amount`, units, period and report fingerprint. The meter checks: inside the license window, continuously active certificate, verified source for the whole period, authorized payer for the whole period, no future periods, non-zero fields.
- **Know exactly what was paid** — the Royalty Meter credits the amount actually received (fee-on-transfer safe) and emits a permanent `UsagePaid` receipt with period, units and report fingerprint.
- **Audit before committing** — read-only inspectors verify chain ID and contract code, decode every record and highlight what is live for the operator.

### D. Verifiers, arbiters & disputers (custodial roles)

- **Reviewers (Verifier):** stamp Claimed works/bundles as Verified; flag works/bundles as Disputed; rotate a review-stamp ID without changing status or history. Cannot verify a disputed claim or overturn a dispute.
- **Dispute flagger (Disputer):** pause an Active license certificate (status Disputed; end timestamp recorded; active rental cleared). Cannot issue, revoke or move money.
- **Referee (Arbiter):** resolve a dispute by reinstating (only if a real review stamp already exists) or voiding permanently; `voidGrant` lets the referee void an Active or Disputed certificate outright. Voided means "never valid".
- **No back doors for anyone:** no badge can move vault funds, alter a terms fingerprint, delete history, or upgrade the contracts. `DEFAULT_ADMIN` can only hand out/withdraw badges, so it should be a multisig or be renounced after handover.
- **Dispute safeguards:** reinstating an exclusive license is checked against newer live exclusives; a work/bundle dispute suspends all resting licenses automatically; history is append-only.

### E. Auditors, enterprise buyers & insurers

- **Anchor an audit opinion** — Auditor role attaches an off-chain `LicenseCoverage` stamp ID to a Model Recipe Card. It requires an active card with at least one declared certificate, and every declared certificate must be live for the operator.
- **Automatic stale-out** — changing declarations, updating the recipe card, expiry, revocation, voided work, or lapsed rental makes the audit stamp dynamically invalid; a distinct event records clearing.
- **Dynamic views** — `isDeclarationLive` / `isCoverageValid` answer "is this still true right now?" rather than only "was it true once?"
- **Honest limits** — the stamp certifies *declared* licenses and *attested* coverage, never proof of what a model trained on or proof of a negative.

### F. Deployers, operators & developers

- **One-command deployment** — four contracts to any EVM chain; output installation sheet (`deployments/<chainId>.json`) with a start block.
- **Deployment guardrails** — non-zero admin, payment token must exist/have code, built-in USDC defaults on 4 chains, explicit opt-in for test MockUSDC, no accidental overwrite, role handover and renounce options.
- **Verification & dry run** — helper ABI-encodes constructors and drives `forge verify-contract`; dry-run smoke-tested in CI.
- **No upgrade keys** — contracts are plain and non-upgradeable; a new version is a new deployment and a new evidence trail.
- **Deterministic hashing kit** — canonical JSON, domain-separated fingerprints, duplicate-safe sorted Merkle tree, proof verification, golden-vector tests, ABI-drift test between Rust mirrors and Solidity artifacts.
- **Read-only tooling** — Rust CLI for inspection/hashing and a TUI dashboard (Works, Grants, Offers, Manifests) with lazy loading, error surfacing and chain/code checks.
- **Guided setup wizard** — `registry-cli setup` walks through network choice (verifying the RPC chain ID), deployer balance, admin/role handover and renounce choices, payment token selection (built-in USDC, custom token or local MockUSDC), a no-send simulation, explicit confirmation (typing `DEPLOY` on live networks), broadcast, then verifies contract code and every role on-chain and optionally runs source verification. A non-interactive mode mirrors `Deploy.s.sol` env vars for automation/CI.
- **Continuous quality gates** — 131 Foundry tests + 55 Rust tests (186 total), format/lint warnings-as-errors, size checks, fuzz + invariants, deploy smoke test; five internal audit/remediation reports in the repo (initial + follow-ups 1–4), with residual observations in `docs/codebase/CONCERNS.md`.
- **Stakeholder communication** — interactive infographic and two narrated overview videos — the original 2:19 cut and the 3:29 v2 cut with live guided-setup, license-lifecycle, royalty and governance demos — with source and reproducible build pipeline.

### G. What is deliberately not built
No marketplace UI, no fee switch, no token, no upgrade/emergency admin power over funds or terms, no on-chain storage of deed text or personal data, no proof-of-training, no automatic royalty splits inside a bundle, no built-in KYC/legal enforcement.

---

## 3. What features are needed

### P0 — Before any real money or real artists' rights (launch blockers)

1. **Independent external audit** (security + legal/regulatory review for target jurisdictions). Internal reviews are done; this is not optional for production.
2. **Legal formation & identity layer**
   - Verifier/auditor identity, evidence and accreditation standards (verifiable credentials or EAS schemas; KYC/KYB where required).
   - Deed templates that reference `chainId`, contract address, `tokenId` and `deedHash`; terms-of-service, appeal process, privacy/records policy, and a legal opinion on enforceability.
3. **Custodian operations kit**
   - Multisig setup guide, role-handover/renounce scripts (with audit), conflict-of-interest rules, incident response and void runbook.
4. **Durable off-chain evidence**
   - Funded IPFS/Arweave pinning and retrieval, hash-check verification tool ("does this file match the on-chain fingerprint?"), and confidentiality/salt guidance for low-entropy terms.
5. **Production deployment & monitoring**
   - Verified contract sources on the target chain, a canonical instance list, monitoring/indexer for events, status page and bug bounty.
6. **Enforceable deal protections (currently a product gap)**
   - Today a grantor can `revoke` immediately at will and upfront payments are final. Labs need explicit **non-revocable / notice-period** options, cancellation/refund or escrow windows, and stated remedies if a license is later revoked or voided.
7. **Enforceable rate cards & reporting integrity**
   - `payLicense` accepts any positive `amount`/`units`; the rate-per-unit lives only in the off-chain scope fingerprint. To make metering trustworthy, anchor unit/rate/token in the license (or enforce a scope schema) and add reporter bonds / staking / audit penalties for under-reporting.

### P1 — Needed so normal artists and labs can actually use it (adoption layer)

- **Guided web studio for non-technical users**: email/smart-account onboarding, gasless claims/grants (EIP-712 + relayer), offer builder with templates, dashboards; deploy on a cheap L2.
- **Discovery and transparency**: public indexer/explorer, search by work/rights/price/territory, open-offer book, shareable evidence pages, and a verified IPFS/Arweave document viewer.
- **Alerts**: notifications for disputes, revocations, licence expiry, new offers and royalty accruals.
- **Money rails**: fiat on/off-ramp payouts, invoices/receipts/tax forms, smart-account withdrawal helper, and a standard **royalty splitter / treasury contract** so collectives get on-chain splits.
- **Reporting & audit workflow**: standard usage-report JSON schema, auditor workpaper template, sample periods, an under-reporting dispute process, attribution/audit-rights mechanics.
- **Model artifact binding**: manifest schema validator, signed manifests, C2PA-style attachment and verifier, and a downloadable evidence pack for enterprise buyers.
- **Lifecycle conveniences**: renewal offers/reminders, grace periods, batch grant/claim/transfer tools, expiry management.
- **Developer interfaces**: indexer/graph API, SDK, webhooks, event schemas; a `verify` command that checks local files against on-chain hashes; standards mapping for ODRL/C2PA/EAS.

### P2 — Needed to scale trust and institutional use

- **Decentralised disputes**: staked optimistic challenges / appeal panels / bonds instead of role-only suspension; insurance or slashing for bad verifiers/auditors.
- **Governance & transparency**: published role registry, term limits, guild/DAO/multisig composition, role-audit trail.
- **Standards & certification**: published EAS schemas, auditor accreditation, insurer/indemnity wrappers, alignment with EU AI Act transparency, C2PA and guild agreements.
- **Privacy & confidentiality**: consortium/permissioned deployment (the Besu QBFT member-chain scaffold on the roadmap), sealed-bid offers, private terms and usage proofs.
- **Deeper rights mechanics**: on-chain sublicensing, territory/use restrictions, attribution requirements, duplicate-content detection service, derivative-work lineage.
- **Cross-chain & version registry**: canonical deployment directory, cross-chain license visibility, migration/versioning playbook for non-upgradeable contracts.
- **Funding & sustainability**: grants/public-good or off-protocol service fees (keep the protocol itself fee-free) to fund audits, maintenance, verification/audit operations.

### P3 — Optional / later bets

- AI-to-AI automated licensing agents; paid streaming per use; verified metering oracles; collective fractional payouts; reputation/credit scores for operators.
- **Avoid** (for this design): protocol fee switch, token, upgradeable admin over issued licenses, on-chain legal text/private pricing, and claiming proof of training data.

---

## 4. One-line stakeholder map

| Stakeholder | Core job | Already served | Biggest missing piece |
|---|---|---|---|
| Artist / voice actor | Prove ownership, set terms, get paid | Claim, verify, offers, 100% payouts, rentals, disputes | Identity/legal wrapper, guided app, fiat payout, notices |
| Guild / collective | License many works, collect as one | Bundle passports, one treasury beneficiary | On-chain royalty splits, governance tooling |
| AI lab / operator | Buy rights, declare usage, pay fairly | Buy-now offers, certificates, recipe cards, metered pay | Discovery, non-revocable terms, enforceable rates, refunds |
| Verifier | Review authorship | Custodian role, freeze/rotate/recheck rules | Evidence/identity standard, accreditation |
| Arbiter / disputer | Resolve conflicts, stop fraud | Suspend/void/reinstate, append-only history | Decentralised/staked dispute process, appeals |
| Auditor / insurer | Certify coverage | Audit stamp anchored on model cards, auto-staleness | Standard attestation schemas, accreditation, liability model |
| Deployer / developer | Run and integrate | 4-contract kit, hashing kit, CLI/TUI, CI | Explorer/indexer, SDK/API, canonical instance directory |
| Enterprise buyer / regulator | Verify claims | Audit stamps, public events, read-only checks | Legal recognition, independent audit, privacy option |
