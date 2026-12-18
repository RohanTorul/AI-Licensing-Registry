# AILR overview video — narration script

Voice: `af_heart` · lang `en-us` · speed 1.18 · duration 208.60s

## 00 / OPEN AI LICENSING REGISTRY  (0.0s → 10.6s, 10.6s)
- **0.75–4.48** A public registry for licensing works and voices to AI models.
- **4.63–6.47** Open source. Self-deployable.
- **6.62–9.62** No token. No protocol fee. No upgrade keys.

## 01 / THE THESIS  (10.6s → 20.9s, 10.3s)
- **11.05–12.52** AI licensing needs proof.
- **12.67–16.07** This registry is the evidence layer: who claimed what, and when.
- **16.22–18.08** A hashed deed carries the obligation.
- **18.23–20.38** Arbitration turns evidence into title.

## 02 / END-TO-END FLOW  (20.9s → 34.7s, 13.7s)
- **21.38–22.47** It starts with a claim.
- **22.62–23.95** A verifier attests it.
- **24.10–25.56** The artist publishes an offer.
- **25.71–28.00** A lab accepts, pays, and gets a license.
- **28.15–30.76** Publishes a manifest, and declares its licenses.
- **30.91–32.36** An auditor anchors coverage.
- **32.51–34.16** Usage settles to the beneficiary.

## 03 / CLAIM & VERIFY  (34.7s → 46.1s, 11.4s)
- **35.07–36.33** Anyone can claim a work.
- **36.48–39.33** Nothing is licensable until a verifier attests it.
- **39.48–43.14** Verification history is append-only: past answers never change.
- **43.29–45.54** A verifier can never overturn a dispute.

## 04 / OFFERS & LICENSE TOKENS  (46.1s → 59.5s, 13.4s)
- **46.47–49.55** The artist publishes an offer: hashed terms, price, window.
- **49.70–52.30** A lab accepts and pays the beneficiary directly.
- **52.45–56.44** Fee-on-transfer tokens are rejected. A soulbound license is minted.
- **56.59–58.98** Exclusives can never be transferred or rented.

## 05 / RIGHTS ARE TOKEN BEHAVIOUR  (59.5s → 72.3s, 12.8s)
- **59.90–62.49** Transferable licenses move only while live.
- **62.64–64.28** Soulbound locks stay permanent.
- **64.43–68.49** Rentals are holder-only, never exclusive, with history kept for arrears.
- **68.64–71.81** Collective licenses cover many works through one Merkle root.

## 06 / LIFECYCLE & DISPUTES  (72.3s → 83.2s, 10.9s)
- **72.73–74.37** Grantors revoke or supersede.
- **74.52–77.57** A disputer suspends. An arbiter reinstates or voids.
- **77.72–79.48** A work dispute suspends its grants.
- **79.63–82.71** And gaps never become payable, even after reinstatement.

## 07 / COMMITMENTS, NOT PROSE  (83.2s → 95.8s, 12.5s)
- **83.63–85.67** The chain stores commitments, not prose.
- **85.82–89.01** Deed, scope, manifest, and usage reports live off-chain,
- **89.16–92.32** hashed with a domain prefix and canonical JSON.
- **92.47–95.25** Golden vectors make it reproducible in any language.

## 08 / METERING & SETTLEMENT  (95.8s → 109.9s, 14.1s)
- **96.17–100.11** The vault settles signed usage reports; payLicense checks the whole period:
- **100.26–103.96** inside the window, grant active, source verified, authorized payer.
- **104.11–107.15** It credits what arrives: one hundred percent to the beneficiary.
- **107.30–109.29** No fee. No admin. No reversal.

## 09 / TRUST & TOOLING  (109.9s → 123.3s, 13.5s)
- **110.27–113.49** Roles verify, dispute, adjudicate, or anchor coverage.
- **113.64–117.25** No role can move funds, change hashes, delete history, or upgrade.
- **117.40–122.83** Deploy with the guided setup wizard, then inspect with the read-only CLI and terminal UI.

## DEMO 01 / GUIDED SETUP  (123.3s → 146.1s, 22.8s)
- **123.78–128.48** First, the new guided setup wizard — interactive, or non-interactive for CI.
- **128.63–133.31** It verifies the network chain ID, then shows the deployer address and gas balance.
- **133.46–137.43** Admin and custodian roles can be handed over, and the deployer can renounce.
- **137.58–142.24** It chooses the payment token, simulates without sending, and asks before broadcasting.
- **142.39–145.50** Then it verifies all four contracts and every role on-chain.

## DEMO 02 / LICENSE LIFECYCLE  (146.1s → 171.4s, 25.2s)
- **146.58–150.81** Now a live demo. The artist claims a work; the verifier checks and stamps it.
- **150.96–156.59** The artist publishes a standing offer for 750; the lab approves the token and buys it.
- **156.74–160.67** The lab rents the use right, while the exclusive grant refuses to be rented.
- **160.82–165.63** A transferable license moves to a new holder; a revoke ends it but keeps the record.
- **165.78–170.79** Read-only CLI and terminal UI inspectors show works, grants, offers and manifests.

## DEMO 03 / COVERAGE, ROYALTIES & GOVERNANCE  (171.4s → 193.1s, 21.7s)
- **171.82–176.79** The lab publishes a manifest, declares license #1, and the auditor anchors coverage.
- **176.94–182.54** Usage settles in arrears: 100 mUSDC to the artist; total withdrawn reaches 850.
- **182.69–187.12** Governance: a disputer suspends grant #2; the arbiter reinstates it, then voids it.
- **187.27–192.44** Every step is append-only evidence — and 175 automated tests back the code.

## 10 / AUDIT TRAIL & CLOSE  (193.1s → 208.6s, 15.5s)
- **193.52–198.06** Four internal audits fixed every finding, backed by 175 tests.
- **198.21–200.51** But the code is not yet independently audited.
- **200.66–203.65** Open source. MIT licensed. Self-deployable.
- **203.80–206.17** Provable, metered, revocable licenses.
