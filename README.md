# Open AI Licensing Registry

Open-source, self-deployable registry for licensing creative works and voices to AI models.
**No company. No token. No protocol fee. No upgrade keys over issued licenses.**

Artists claim their work, get it verified, and publish terms. Anyone — typically an AI lab — can pay to accept those terms and receive a license token that proves, on a public chain, what they are allowed to use, for how long, and under which deed. Labs then publish a model manifest declaring those licenses, and a third party (a guild, an auditor, anyone the community trusts) can attest coverage for that manifest.

Everything is content-hashed and public: anyone can verify terms and history without trusting any website or operator.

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

Step-by-step reproducible demo: `npm run demo`.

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
  mocks/MockUSDC.sol     test-only ERC-20
lib/
  encoding.js            hash / Merkle / canonical-JSON conventions used off-chain
scripts/
  deploy.js              deploy the four contracts to any EVM chain
  demo.js                full end-to-end flow on an in-process chain
  verify.js              read-only CLI to inspect works / grants / offers / manifests
  compile.js             offline solc-js type-check
test/
  registries.test.js     43 Hardhat tests
deployments/             written by deploy.js (<chainId>.json)
```

---

## Quickstart

Requires Node 18+.

```bash
npm install
npm test        # 43 tests
npm run demo    # end-to-end flow, no wallet or node needed
```

`npm run demo` deploys everything to an in-process Hardhat chain and walks an artist claim → verification → offer → lab purchase → model manifest → coverage attestation → metered payment.

---

## Deploying it yourself

```bash
# local, ephemeral
npx hardhat run scripts/deploy.js --network localhost

# Base Sepolia testnet (test USDC address is built in)
npx hardhat run scripts/deploy.js --network baseSepolia

# Base mainnet (real USDC address is built in)
npx hardhat run scripts/deploy.js --network base
```

Environment variables:

| Variable | Purpose |
|---|---|
| `DEPLOYER_PRIVATE_KEY` | signing key for the network (used by `hardhat.config.js`) |
| `ADMIN_ADDRESS` | receives all roles; defaults to deployer. Use a Safe multisig for anything real. |
| `PAYMENT_TOKEN` | ERC-20 for offers/royalties; defaults to USDC on known chains, `MockUSDC` on chain 31337 |
| `RPC_URL` | used by `scripts/verify.js` |

Output is saved to `deployments/<chainId>.json`. No configuration is hidden: all addresses and roles are in that file.

### Roles and trust model

The contracts have **no owner privileges over issued works, grants or money**. Roles only gate curatorial actions:

| Role | Held by (as deployed) | Can do | Cannot do |
|---|---|---|---|
| `VERIFIER_ROLE` (Work) | `ADMIN_ADDRESS` | mark claims verified / disputed | move tokens, edit terms |
| `ARBITER_ROLE` (Work & License) | `ADMIN_ADDRESS` | resolve disputes, void a forged grant | delete history, alter a deed hash |
| `DISPUTER_ROLE` (License) | `ADMIN_ADDRESS` | flag a grant as contested | issue or revoke grants |
| `AUDITOR_ROLE` (Model) | `ADMIN_ADDRESS` | anchor / clear a coverage attestation | declare licenses for labs |

For a public-good deployment, hand these roles to a multisig that includes artists'/guild representation, or **renounce them** and run a purely permissionless registry where coverage is attested by separate keys. The contracts are non-upgradeable by design.

### Inspecting a deployment

```bash
RPC_URL=https://mainnet.base.org node scripts/verify.js 8453 manifest 1
RPC_URL=https://mainnet.base.org node scripts/verify.js 8453 grant 42
```

You do not need this script — it only wraps plain view calls. Everything is also readable from an explorer.

---

## Off-chain conventions

The chain stores commitments, not prose. Conventions live in [`lib/encoding.js`](lib/encoding.js):

| Thing on-chain | How it is computed |
|---|---|
| `contentHash` | `keccak256` of the asset, or of a canonical set manifest |
| `deedHash` | `keccak256(deed text bytes)` — full legal text lives on IPFS/Arweave |
| `scopeHash` | `keccak256(canonicalJson(scopeObject))` — machine-readable terms (ODRL-style) |
| `manifestHash` | `keccak256(canonicalJson(manifestObject))` — model manifest |
| `reportHash` | `keccak256(canonicalJson(usageReport))` |
| Merkle leaf for work id | `keccak256(bytes.concat(keccak256(abi.encode(workId))))` |

`canonicalJson` sorts object keys and removes whitespace, so two implementations can hash the same object to the same bytes.

---

## Security

**This code is unaudited. Do not deploy it with real money or real artists' rights until an independent review is done.**

Known limits, deliberately accepted for v0:

- **Verification is only as good as the verifier.** Anyone can file a claim; an imposter's claim stays `Claimed` and is never licensable. There is no on-chain duplicate-content detection.
- **`wasValidAt` is lightweight.** Exact historical reconstruction (transfers, dispute windows) requires replaying events through an indexer.
- **Collective (Merkle-root) grants pay one `beneficiary`.** Splitting internal royalties among a collective is off-chain.
- **`declareLicenses` checks at declaration time.** Continuing coverage is the auditor's job (the `LicenseCoverage` attestation), not enforced on-chain.
- **Model artefacts are not bound on-chain.** Use C2PA-style manifests attached to the model file and reference their hash in your manifest.
- **No privacy on a public chain.** Deed text, rate cards and usage data stay off-chain; only hashes and scope commitments are public.

---

## Roadmap (non-breaking, optional)

- [ ] EIP-712 signed claims/grants so artists can claim without holding gas (relayer-paid)
- [ ] Public read-only site / indexer reference implementation
- [ ] Staked optimistic challenges for disputes instead of role-gated `dispute`
- [ ] Usage-report schema + sample auditor workpaper format
- [ ] Deploy to Base mainnet + verify sources

---

## License

[MIT](LICENSE). Fork it, deploy it, improve it.
