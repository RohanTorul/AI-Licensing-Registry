# AILR showcase video — narration script

Engine: Qwen3-TTS (`Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice`) · speaker `Aiden` · language `English` · duration 377.50s
Instruct: Clear, engaging American technology narrator. Confident, warm, moderate pace, crisp pronunciation.

## 00 / OPEN AI LICENSING REGISTRY  (0.0s → 13.6s, 13.6s)
- **0.75–4.66** A public registry for licensing works and voices to AI models.
- **4.81–8.04** Open source. Self-deployable. Guided setup.
- **8.19–12.62** No token. No protocol fee. No upgrade keys.

## 01 / THE THESIS  (13.6s → 26.9s, 13.3s)
- **14.05–17.27** AI licensing needs proof, not screenshots.
- **17.42–20.46** AILR is the public evidence layer.
- **20.61–22.46** Hashes commit to the deed and scope.
- **22.61–26.37** Payments settle; disputes and history stay auditable.

## 02 / END-TO-END FLOW  (26.9s → 56.0s, 29.0s)
- **27.38–30.94** Claim a work: publish content hash and metadata.
- **31.09–33.60** A verifier attests authorship on-chain.
- **33.75–37.14** Verified work becomes licensable on published terms.
- **37.29–42.73** A lab accepts an offer, pays in ERC-20, gets a license NFT.
- **42.88–46.40** The lab declares the license; an auditor anchors coverage.
- **46.55–50.80** Metered usage pays the beneficiary; rentals and transfers stay traceable.
- **50.95–55.46** Disputes, revocations and voids are events; history is never deleted.

## 03 / CLAIM & VERIFY  (56.0s → 75.0s, 19.1s)
- **56.42–61.00** Claim work with content hash and metadata; the NFT is soulbound.
- **61.15–65.42** Only a verifier can attest it; unverified work is not licensable.
- **65.57–69.83** Disputed while unverified? Void it and file a fresh claim.
- **69.98–74.48** Verified work is licensable; history keeps each period.

## 04 / OFFERS & LICENSE TOKENS  (75.0s → 96.4s, 21.3s)
- **75.48–80.08** The artist publishes an offer: price, token, terms and payee.
- **80.23–84.97** The lab approves the ERC-20 and accepts; payment goes directly to the beneficiary.
- **85.12–90.51** Fee-on-transfer tokens and expired offers revert; the license mints atomically.
- **90.66–95.79** Exclusive offers are non-transferable and conflict with any live exclusive.

## 05 / RIGHTS ARE TOKEN BEHAVIOUR  (96.4s → 118.1s, 21.7s)
- **96.82–102.61** A license NFT carries deed hash, scope hash, window and status.
- **102.76–107.60** Soulbound grants cannot transfer; transferable ones move only while active.
- **107.75–112.72** ERC-4907 rents use rights and records each rental period.
- **112.87–117.54** Exclusive grants cannot be rented; Merkle-root grants bundle works.

## 06 / LIFECYCLE & DISPUTES  (118.1s → 139.0s, 20.9s)
- **118.55–124.08** Every transition is append-only: revoke, supersede, dispute, void.
- **124.23–128.59** Revoked grants keep token and history; voided grants never count as valid.
- **128.74–133.49** A work or root dispute suspends grants; the arbiter can void or reinstate.
- **133.64–138.43** Events are public; views answer historical questions.

## 07 / COMMITMENTS, NOT PROSE  (139.0s → 160.5s, 21.5s)
- **139.45–144.49** The deed stays off-chain; only its keccak256 digest is stored.
- **144.64–149.72** Scope uses canonical JSON: sorted keys, no whitespace, decimals as strings.
- **149.87–155.11** Versioned prefixes separate deed, scope, manifest and report hashes.
- **155.26–159.93** Merkle leaves double-hash work ids; sorted pairs make proofs compact.

## 08 / METERING & SETTLEMENT  (160.5s → 180.3s, 19.8s)
- **160.95–164.95** Operators declare licenses; auditors anchor coverage.
- **165.10–170.81** No one is forced to pay. The payer submits amount, units, period and report hash.
- **170.96–175.93** The vault checks window, activity, source and payer, then credits the beneficiary.
- **176.08–179.68** Withdraw pays out; payments are final and there is no admin rescue.

## 09 / TRUST & TOOLING  (180.3s → 200.5s, 20.3s)
- **180.72–185.70** Roles gate curation: verifier, disputer, arbiter, auditor, admin.
- **185.85–191.56** No role can move funds, alter hashes, delete history or upgrade.
- **191.71–199.91** Vault has no admin; roles use independent keys. Inspect with read-only CLI/TUI.

## SETUP 01 / BUILD & PREREQUISITES  (200.5s → 231.1s, 30.5s)
- **201.03–207.53** Clone the repo; install Foundry and Rust; check forge, cast, anvil, cargo.
- **207.68–214.26** forge build and cargo build --release compile contracts, CLI and TUI.
- **214.41–221.96** Baseline: 131 Foundry tests, 55 Rust tests, lint, format and size gates.
- **222.11–230.51** Start Anvil on 8545, chain id 31337, then run registry-cli setup.

## SETUP 02 / GUIDED DEPLOYMENT  (231.1s → 264.2s, 33.2s)
- **231.57–237.05** Step 1: choose network and RPC; verify chain ID.
- **237.20–242.67** Step 2: deployer key hidden or env; address and balance shown.
- **242.82–250.14** Step 3: choose admin, hand over four roles, optionally renounce.
- **250.29–256.17** Step 4: pick USDC, custom ERC-20, or local MockUSDC.
- **256.32–263.55** Steps 5–6: review, simulate, confirm, verify code and 8 roles.

## SETUP 03 / VERIFY & HANDOVER  (264.2s → 285.9s, 21.7s)
- **264.73–269.14** Post-deploy checks verify code on all four contracts from the descriptor.
- **269.29–275.22** 8 hasRole checks: admin renounced; verifier, arbiter, disputer, auditor set.
- **275.37–285.24** Descriptor saved locally; publish or commit it, then inspect with registry-cli and registry-tui.

## DEMO 01 / LICENSE LIFECYCLE  (285.9s → 318.8s, 32.9s)
- **286.40–294.11** Live on Anvil: artist claims work 1; verifier attests; CLI shows Verified.
- **294.26–301.21** Artist offers 750 mUSDC; lab accepts; grant 1 mints to lab.
- **301.36–306.58** Renter uses grant 1; exclusive grant 2 rejects ExclusiveNotRentable.
- **306.73–311.06** Grant 3 transfers, then is revoked; record stays Revoked.
- **311.21–318.12** Read-only CLI and TUI inspect Works, Grants, Offers and Manifests.

## DEMO 02 / COVERAGE, ROYALTIES & GOVERNANCE  (318.8s → 347.4s, 28.6s)
- **319.30–325.41** Manifest 1 declares license 1; auditor anchors coverage; isCoverageValid true.
- **325.56–333.83** Usage settles: 100 mUSDC for 250,000 units; artist withdraws to 850.
- **333.98–340.10** Disputer suspends grant 2; arbiter reinstates, then voids; history remains.
- **340.25–346.76** 131 Foundry, 55 Rust tests, five internal audits; external audit pending.

## 10 / AUDIT TRAIL & CLOSE  (347.4s → 377.5s, 30.1s)
- **347.93–358.58** Five internal audit reports: actionable fixes landed; residual risks documented; 186 tests.
- **358.73–364.52** Not independently audited: do not deploy with real money or rights yet.
- **364.67–370.43** Open source, self-deployable: no token, no protocol fee, no upgrade keys.
- **370.58–375.10** Fork it, deploy it, improve it — read the docs and residual risks.
