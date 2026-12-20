# Design: On-Chain License Registry for Licensed AI Training & Voice Replication

**Status:** draft v0 · historical design memo · internal audit remediation tracked in [`AUDIT.md`](AUDIT.md) and follow-ups 1–4 (current residuals in [`docs/codebase/CONCERNS.md`](docs/codebase/CONCERNS.md)); **not independently audited** · **Scope:** original technical design memo + the optional compliance layer built on it

> **Repo note (authoritative):** the code in this repository ships as a standalone,
> self-deployable, fee-free open-source registry with no company attached. See
> [`README.md`](README.md) for the protocol, deployment and trust model. Where this
> memo talks about "the business", read it as an *optional* third-party layer
> (verifiers, auditors, guilds) that anyone can operate on top of the registry.
> The shipped contracts include `LicenseRegistry` standing offers and a
> `RoyaltyVault` that pays 100% to the grant beneficiary with no protocol fee.

---

## 0. Thesis in one paragraph

The product is **a registry of provable, metered, revocable licenses for AI training data and voice/performance rights**, with a public ledger as the evidence layer and a third-party attestation business ("compliance") as the revenue layer. The first beachhead is **voice / digital replicas**, because the license asset is discrete, the usage is meterable, the legal hook (right of publicity + deepfake statutes) is stronger than copyright, and guilds + buyers already exist. Training-set licensing generalizes the same registry once a collective licensing structure exists.

**The NFT is plumbing, not the pitch.** The pitch is *licensable, meterable, auditable consent*.

---

## 1. What the ledger must prove — and what it cannot

| Question | Answerable on-chain? | How |
|---|---|---|
| Who held license token X at time T? | **Yes** | append-only transfer/grant history |
| Was token X granted by the signer of the mint? | **Yes** | signature on grant tx |
| Was the signer the actual rightsholder? | **Only via attestation** | verifier attestation at claim; two-tier claim status |
| What terms attach to X? | **Yes, by hash** | `deedHash` on-chain → content-addressed deed off-chain |
| What did the lab actually do under X? | **Only by report** | signed usage reports + audit right |
| Did the model train on *only* licensed works? | **No** | unprovable negative; certify declared datasets only |
| Is the model "ethical"? | **No** | drop this word; it is unenforceable and a liability |

> **Rule:** the ledger is the *evidence layer*, the deed is the *obligation layer*, adjudication is what turns evidence into title.

---

## 2. Actors

| Actor | Role | Trust level |
|---|---|---|
| **Artist / rightsholder** | claims a work/voice, signs grant, receives royalties | root of title; identity must be verified |
| **Verifier (us / guild)** | attests that a claim belongs to the artist | attester key; revocable |
| **Licensee / model operator (lab)** | holds license tokens, publishes model manifest, files usage reports | contractual reporter |
| **Auditor (us)** | issues compliance attestations over a manifest | attester key; carries liability |
| **Arbiter** | resolves disputes, flags/voids bad claims | multisig; cannot silently delete |
| **Payer / enterprise buyer** | demands compliance + indemnity | consumer of attestations |

---

## 3. Core objects

| Object | What it is | Where it lives | Canonical id |
|---|---|---|---|
| `Work` | an artwork, voice sample set, performance, or dataset contribution | NFT claim + metadata | `workId` (uint256) |
| `Grant` | one license instrument issued to one holder | NFT (see §6) | `licenseTokenId` |
| `Deed` | legal license text + machine-readable terms | off-chain, content-addressed | `deedHash = keccak256(deed)` |
| `Manifest` | what a model is and which licenses it claims | signed JSON, hash on-chain | `manifestHash` |
| `Attestation` | verifier/auditor signed statement | EAS schema | `attestationUid` |
| `UsageReport` | metered usage per license per period | signed JSON, hash on-chain | `reportHash` |

### 3.1 Work claim

```
struct WorkClaim {
    uint256 workId;
    address claimant;        // artist's signing key
    bytes32 contentHash;     // hash of the asset (or Merkle root for a set)
    string  metadataURI;     // IPFS/Arweave: title, medium, authorship evidence
    bytes32 attestationUid;  // verifier attestation, 0 while unverified
    Status  status;          // CLAIMED | VERIFIED | DISPUTED | VOIDED
}
```

- Anyone can `claim()`. Only `VERIFIED` claims can be licensed. Two-tier keeps onboarding permissionless while making the licensed surface gated.
- `VOIDED` sets a terminal flag; the original claim event remains on-chain forever (nothing is deleted).
- Duplicate / imposter claims: `DISPUTED` → Arbiter adjudicates → `VOIDED` or `VERIFIED`. This is the *only* defence against the forged-mint problem, and it is governance, not code.

### 3.2 Grant (license instrument)

```
struct Grant {
    uint256 workId;
    address grantor;         // must equal WorkClaim.claimant at mint time
    address holder;          // licensee
    bytes32 deedHash;        // commitment to the legal text
    bytes32 scopeHash;       // commitment to machine-readable scope
    uint64  validFrom;
    uint64  validTo;         // 0 = perpetual
    bool    transferable;    // must match token behaviour (§6)
    bool    exclusive;
    Status  status;          // ACTIVE | EXPIRED | REVOKED | SUPERSEDED | DISPUTED
}
```

`scopeHash` commits to a canonical JSON scope expression (ODRL-style):

```json
{
  "uses": ["voice_replication", "audio_generation"],
  "models": { "class": ["tts", "character_ai"], "permitted": ["model-id/*"] },
  "territory": ["US", "EU"],
  "sublicensing": false,
  "attributionRequired": true,
  "meteringUnit": "character",
  "ratePerUnit": { "currency": "USD", "amount": "0.0004" },
  "auditRights": { "noticeDays": 5, "frequencyPerYear": 1 }
}
```

For a collective covering thousands of works, `workId` is replaced by a **Merkle root** of work IDs; each license validates with an inclusion proof — one grant covers 10k works at O(1) storage cost. Collective roots must be anchored in `WorkRegistry`: the owner registers the root and a verifier attests it before any collective grant or offer can reference it.

Hash conventions (implemented in `crates/encoding`): digests are domain-separated with versioned prefixes (`ailr:v1:deed:`, `ailr:v1:scope:`, `ailr:v1:manifest:`, `ailr:v1:report:`). JSON payloads use canonical JSON (sorted keys, no whitespace, integers only — decimals as strings). Merkle leaves are `keccak256(keccak256(abi.encode(workId)))`, and trees sort work ids ascending and reject duplicates.

### 3.3 Model manifest

```json
{
  "modelId": "acme-voice-3",
  "operator": "0x…",
  "version": "3.1.0",
  "dataset": { "summaryHash": "…", "declaredSources": ["…"] },
  "licenses": [
    { "chainId": 8453, "contract": "0x…", "tokenId": 12, "merkleProof": ["0x…"] }
  ],
  "metering": { "unit": "character", "reporter": "0x…" },
  "signedBy": "0x…", "signature": "0x…"
}
```

Attach the manifest hash to the model artifact itself (C2PA-style content credentials for models). Anyone can then verify: *this model artifact is declared to run on these licenses* — the "authenticity" claim, scoped honestly.

### 3.4 Attestations (EAS schemas)

- `ArtistVerification(workId, claimant, evidenceHash, validUntil)`
- `LicenseCoverage(manifestHash, licensesRoot, auditedAt, auditor, opinion)` — the compliance product's output
- `UsageReport(licenseTokenId, periodStart, periodEnd, units, reportHash, reporter)`

Attestations are revocable by the attester. A revoked attestation is visible history, not an erased record.

---

## 4. On-chain architecture

Three registries + one attestation anchor. Keep it boring.

```
WorkRegistry        — claims, verification status, disputes
LicenseRegistry     — Grants (ERC-721 family), standing offers, transfers, status machine
ModelRegistry       — manifest hashes, operator → model → licenses
AttestationAnchor   — EAS deployment (or thin wrapper over it)
RoyaltyVault        — per-license metered payment routing (100% to beneficiary, no fee)
```

**Whole-file doctrine:** the license text is never stored on-chain. Chain stores `keccak256(deed)`; deed lives on IPFS/Arweave. Legal instrument names `chainId + contract + tokenId + deedHash`, so the chain is admissible evidence of assignment.

**Immutable ledger, mutable state.** All transitions are appended events (`Granted`, `Transferred`, `Revoked`, `Disputed`, `Adjudicated`). Current `status` is a derived index replayable from events. Never delete. Revocation is an event, not a rollback.

**Finality:** treat a grant as effective only after L2 finality (minutes). Document this in the license: "effective upon finalization of the grant transaction on chain X."

---

## 5. License lifecycle & the revocation/forged-mint path

```
           claim()            attests            issueGrant()
  (none) ──────────► CLAIMED ────────► VERIFIED ──────────────► ACTIVE
                                                                  │
                              ┌───────────────┬───────────────┐   │
                              ▼               ▼               ▼   ▼
                           EXPIRED        REVOKED         DISPUTED
                                              ▲               │
                                              │           arbiter
                                              └── ADJUDICATED ──► VOIDED / reinstated
```

- **Revocation** requires the `grantor` (or an arbiter for disputes). Sets status, emits event. Revocation/suspension/void clears any active ERC-4907 renter. Sub-licensing is not an on-chain cascade; it is governed by the scope terms and off-chain audit.
- **Forged mint**: the Arbiter can `DISPUTE` any claim or grant. `VOIDED` makes the token non-redeemable. Grants additionally stop being live whenever their underlying work or collective root is disputed or voided, and `ModelRegistry` views (`isDeclarationLive`, `isCoverageValid`) revalidate manifests dynamically so stale coverage is visible on-chain. Because the trail is public, a lab that relied on a voided token has a documented claim against the seller — but the rightsholder has no liability. That's the design that makes the register court-useful.
- **Transfer**: only if `transferable`. Assignment moves holder; history is the evidence. Non-transferable tokens (exclusive, revocable) are soulbound.

---

## 6. Token standards — pick by license behaviour

| License shape | Token | Rationale |
|---|---|---|
| Exclusive / revocable / identity-bound (voice headline deal) | **ERC-721 + EIP-5192 (soulbound)** | no resale, no sub-right leakage |
| Time-bounded rental ("rent the right to possess for 12 months") | **ERC-721 + ERC-4907** (`user`, `expires`) | native rental semantics; licence not transferable but use is |
| Collective blanket license, many holders | **ERC-1155** | one class, many holders, cheap |
| Royalty-on-resale (only if you ever want it) | ERC-2981 | *do not* confuse with usage royalties — usage is metered (§7) |

Deliberately **not** using transferable-by-default ERC-721 for revocable rights: a free-transfer token lets a lab resell rights you never granted.

---

## 7. Metering, reporting, settlement

**The ledger cannot see usage. Only reports can.** So the product must contract for reporting:

1. Operator signs `UsageReport` per license per period (`units`, `reportHash` pointing to a metered export with a Merkle root over records).
2. `RoyaltyVault` routes `units × ratePerUnit` to the grant's `beneficiary` (or a fiat rail reading the same events); the protocol itself takes no fee.
3. Contract grants **audit right**: notice + one audit/year; random audit sampling; under-reporting triggers penalty multiples and is itself an event on-chain (reputation consequence for the operator).
4. **Honest constraint:** most artists will not accept crypto. Keep the ledger as the *entitlement record*; settle in fiat through a payment processor (and mind KYC/collecting-society status — get counsel). Don't make artists wallet-dependent to get paid.

---

## 8. What is public vs private (real constraint)

Voice contracts are often NDA'd; pricing is confidential. Do **not** put confidential terms on a public chain.

| Public on-chain | Private off-chain |
|---|---|
| `workId`, `contentHash` (or Merkle root) | the asset itself, metadata detail |
| `grantor`, `holder` (pseudonymous keys ok) | legal identities, KYC |
| `deedHash`, `scopeHash` | full deed text + rate card (encrypted or off-chain) |
| timestamps, status, events | pricing details, usage record detail |
| attestation UIDs | audit workpapers |

Publish hashes + commitments; prove later by revealing preimage. That preserves court-admissible evidence without leaking commercial terms.

---

## 9. The compliance layer (optional, third-party)

Anyone can attest; the registry only has a market once an **attestation is recognized**. The forcing functions, in order of nearness:

1. **IP indemnity underwriting.** Enterprise AI buyers demand indemnity; labs already give it. A `LicenseCoverage` attestation backed by registry evidence and an audit scope lowers the cost of (or makes insurable) that indemnity. *This is the sharpest reason a lab pays you.*
2. **Guild recognition.** SAG-AFTRA-style consent/compensation terms can reference the registry as the compliance artifact. Standards adoption, not product adoption.
3. **Regulatory catch-up.** EU AI Act GPAI transparency, state deepfake statutes. Don't lobby for a standard that names your product; be the best implementation of a neutral requirement ("provable license").

What you actually sell: **attestation + warranty + indemnity**, not a badge. An audit is an attestation over *declared* datasets — never claim proof of a negative.

---

## 10. Stack choices

- **Chain:** L2 — Base or Arbitrum. Low fees, mature ERC-4907/EAS tooling, USDC rails.
- **Standards:** ERC-721, EIP-5192, ERC-4907, ERC-1155, EAS for attestations, ODRL for scope, C2PA for model-artifact manifest binding, IPFS/Arweave for deeds.
- **Contracts:** Solidity + Foundry; OpenZeppelin base. Shipped contracts are **non-upgradeable** (no proxy/admin upgrade path) — fixes ship as new deployments, and clients migrate by pointing at new addresses. Grants are immutable instruments.
- **Off-chain:** indexer (Ponder/The Graph) for status derivation; Postgres as read model; signed-JSON manifest verifier as a CLI + public verifier page.

---

## 11. Non-goals / open questions (decide before building)

- **Non-goals:** proving what a model was trained on; proving "ethical"; NFT marketplaces; speculative secondary trading.
- Open: who is the first **guild** counterparty? Who is the first **lab** that accepts audit + reporting? Is liability carried by the auditor entity or by an insurer? Do you need regulated status to collect artist royalties in the first jurisdiction?
- Open: does the first lab *want* soulbound tokens, or does it want a plain signed license and a receipt? Be ready for the answer to be "plain signed license" — the registry must still be the evidence, even if no one calls it an NFT.

---

## 12. MVP cut (90 days)

1. `WorkRegistry` + `LicenseRegistry` on Base Sepolia, ERC-721 + EIP-5192, one voice actor, one lab.
2. Deed anchored by hash, scope as ODRL JSON, `UsageReport` + `RoyaltyVault` with USDC testnet.
3. Public verifier page: paste `manifestHash` or `tokenId` → see holder history, deed hash, attestations.
4. One signed `LicenseCoverage` attestation, underwritten by a written opinion. That artifact is the coverage attestation; a third party can sell it as a compliance product on top of the protocol.
5. Nothing else. No marketplace, no token sale, no governance token.
