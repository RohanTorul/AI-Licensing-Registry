# Glossary — Technical Terms Explained

Each entry is a standalone explanation block covering a term used in the AILR
codebase, scripts, Rust tools, tests or documentation. Terms are grouped by
topic; many have "In AILR" notes pointing to where they matter.

---

## 1. Blockchain & EVM fundamentals

> **Explanation — blockchain**
> An append-only, replicated ledger maintained by many independent nodes. New
> blocks of ordered transactions are appended; changing old history requires
> rewriting all later blocks across a majority of the network, which is
> prohibitively expensive on live chains. AILR relies on this finality for the
> record of claims, licenses, transfers, disputes and payments.

> **Explanation — Ethereum / EVM**
> Ethereum is the original smart-contract blockchain; the Ethereum Virtual Machine
> (EVM) is the deterministic runtime that executes contract bytecode. Many
> "EVM-compatible" chains (Base, OP Mainnet/OP Stack, Arbitrum, Anvil, etc.) share
> the same address format, ABI, opcodes and tooling. AILR's Solidity contracts are
> deployed to any EVM-compatible chain.

> **Explanation — smart contract**
> Code deployed at a blockchain address. Its storage is public; functions can be
> `view`/`pure` (read-only calls) or state-changing (must be invoked by a
> transaction). AILR's four contracts are smart contracts; there is no
> off-chain server holding authoritative state.

> **Explanation — Solidity**
> The high-level, statically typed language used to write the contracts (`.sol`
> files). Compiled by `solc` (pinned 0.8.26 in `foundry.toml`) to EVM bytecode.
> Solidity checks arithmetic for overflow by default (0.8+), supports custom
> errors, modifiers, inheritance and libraries.

> **Explanation — Foundry (Forge / Anvil / Cast)**
> A Rust-based Ethereum development toolchain:
> - **forge** compiles, tests, lints, runs scripts and verifies contracts.
> - **anvil** runs a local EVM node for testing (default chain ID 31337).
> - **cast** sends transactions/calls, reads chain data and ABI-encodes arguments.
> AILR uses Foundry for build/test/deploy/verification scripts.

> **Explanation — address**
> A 20-byte identifier (`0x` + 40 hex characters) used for externally owned
> accounts (wallets/keys) and contracts. The zero address (`0x000…000`) is a
> sentinel/invalid target; AILR rejects it in constructors and where noted.
> Checksummed mixed-case addresses are just a display/typo check; the numeric
> value is case-insensitive.

> **Explanation — private key / signer**
> A 32-byte secret that signs transactions; its derived public key/address is the
> account identity. Whoever holds a private key controls that address. AILR
> contracts never see keys; they identify callers via `msg.sender` (the address
> that signed the transaction, or the immediate calling contract). The deploy
> script/setup read `PRIVATE_KEY` only to sign deployment transactions; the setup
> wizard never writes it to disk.

> **Explanation — transaction / gas / wei**
> A signed instruction sent to the chain that can change state. Execution consumes
> gas; the sender pays the gas price × gas used in the chain's native currency
> (denominated in wei; 1 ETH = 10^18 wei on Ethereum-like chains). View calls
> (`eth_call`) cost no gas. AILR has no payable functions; all its own payments
> are ERC-20 token transfers, separate from native gas.

> **Explanation — block / block timestamp / finality**
> Blocks bundle transactions; each has a timestamp in Unix seconds chosen by the
> block producer within consensus limits. AILR uses `block.timestamp` for windows,
> expiry and history (`Time.nowTs()`). "Finality" is the point after which a
> confirmed block is considered irreversible; AILR documents that grants are
> effective upon chain finality. Timing is approximate (seconds, not precise
> wall-clock), so don't rely on exact-second business logic beyond the coded
> boundary checks.

> **Explanation — testnet / mainnet / local node**
> A testnet (e.g., Base Sepolia, chain 84532) uses valueless test funds for
> development; a mainnet (Base 8453, OP Mainnet 10, Arbitrum One 42161) uses
> real-value assets; a local node (Anvil chain 31337) runs only on your machine.
> AILR's wizard treats listed testnets/local chain as safer (default `y`
> broadcast confirmation) and other chains as live (requires typing `DEPLOY`).

> **Explanation — chain ID / RPC / JSON-RPC**
> A chain ID is a unique numeric identifier returned by `eth_chainId` (8453 for
> Base, 31337 for default Anvil, etc.). An RPC endpoint exposes JSON-RPC methods
> over HTTP/HTTPS. AILR's CLI, TUI and setup verify the RPC's `eth_chainId`
> matches the intended chain ID and check code with `eth_getCode` before trusting
> reported data.

> **Explanation — L2 (Layer 2)**
> A secondary network built on top of a base chain (often Ethereum) for cheaper
> and faster transactions while relying on the base chain for security. Base is
> an OP Stack L2; Arbitrum One is an optimistic rollup L2; OP Mainnet is an L2.
> AILR's deployment defaults include these because of low fees and USDC
> availability.

> **Explanation — immutability / non-upgradeable contract**
> Once deployed, EVM bytecode at an address cannot be modified (absent a
> deliberate proxy/delegatecall pattern). AILR uses no proxy or upgrade function;
> constructor addresses are `immutable`. Fixes require a new deployment and new
> descriptor. State can change through functions, but code cannot be swapped.

> **Explanation — `msg.sender` / `msg.value`**
> `msg.sender` is the immediate caller address of the current contract call (the
> signer for an externally submitted transaction, or the calling contract for
> internal calls). AILR uses it for access control and ownership. `msg.value` is
> native currency sent with a call; AILR contracts are non-payable and never use
> `msg.value`.

> **Explanation — revert / custom error**
> A revert aborts the call and rolls back all state changes of that call/transaction,
> returning an error. AILR uses Solidity custom errors (e.g., `ZeroHash()`,
> `NotGrantor(tokenId, caller)`) for cheaper, typed error reporting; OpenZeppelin
> inherits add standard errors (e.g., `AccessControlUnauthorizedAccount`).

> **Explanation — event / log / indexed parameter**
> An event writes a log entry during execution that is cheaper than contract
> storage and accessible via `eth_getLogs`. `indexed` parameters are placed in
> topics for efficient filtering; non-indexed data is ABI-encoded in the log data.
> AILR emits events for every meaningful transition (claims, grants, offers,
> payments, disputes, coverage) so indexers can reconstruct history. Logs cannot
> be modified after the block; state fields may later change.

> **Explanation — reentrancy / ReentrancyGuard**
> Reentrancy occurs when an external call (e.g., ERC-20 transfer hook or ERC-721
> receiver callback) calls back into the contract before the original function
> finishes, potentially exploiting half-updated state. `ReentrancyGuard` stores a
> locked status and rejects nested calls from functions marked `nonReentrant`.
> AILR applies it to state-changing entry points that make external calls or mint
> tokens, and updates state before external interactions.

> **Explanation — checks-effects-interactions (CEI)**
> A safe ordering pattern: validate inputs (checks), update own storage
> (effects), then make external calls (interactions). Even with reentrancy guards,
> CEI reduces risk. AILR follows it in `_issue`, `acceptOffer`, `payLicense`, and
> withdrawal functions (zero balance before token transfer).

> **Explanation — ERC / EIP**
> Ethereum Request for Comment / Ethereum Improvement Proposal: standards for
> interfaces and behaviors so wallets, exchanges and tools can interoperate.
> Examples used here: ERC-20 (fungible tokens), ERC-721 (NFTs), ERC-4907 (rentable
> NFTs), EIP-5192 (soulbound/locked NFTs), EIP-2981 (resale royalty, not used).
> Interface IDs are XOR of function selectors; contracts advertise support via
> `supportsInterface`.

> **Explanation — OpenZeppelin Contracts**
> A widely used audited (separately from AILR) library of Solidity building blocks
> vendored under `lib/openzeppelin-contracts`. AILR inherits `ERC721`,
> `AccessControl`, `ReentrancyGuard`, `SafeERC20`, `MerkleProof`, `ERC20` (Mock),
> etc. Inherited functions/errors are part of the contract ABI.

---

## 2. Tokens, NFTs & ownership

> **Explanation — ERC-20 token / USDC / MockUSDC**
> ERC-20 is the standard fungible-token interface: `balanceOf`, `allowance`,
> `approve`, `transfer`, `transferFrom`, `decimals`, etc. USDC is an existing
> fiat-backed ERC-20 stablecoin used by AILR for real deployments (built-in
> addresses on chains 10/8453/42161/84532). `MockUSDC` in `contracts/mocks/` is a
> test-only 6-decimal ERC-20 (matching USDC decimals) with unrestricted public
> `mint`, deployed only on local chain 31337 with explicit `ALLOW_MOCK_USDC=true`;
> it has no real value and anyone can mint it.

> **Explanation — approval / allowance / `transferFrom`**
> A token owner calls `approve(spender, amount)` to let another address pull up to
> `amount` tokens via `transferFrom(owner, recipient, amount)`. AILR's buyers must
> approve `LicenseRegistry` before `acceptOffer` (if priced and not self-pay);
> payers must approve `RoyaltyVault` before `payLicense`. Approvals are separate
> transactions and do not move tokens themselves.

> **Explanation — SafeERC20 / fee-on-transfer token**
> `SafeERC20` wraps ERC-20 calls and reverts on false/no-return failures, and
> checks code existence. A fee-on-transfer token burns/takes a fee during
> transfer, so the recipient receives less than `amount`. AILR measures balance
> before/after: `acceptOffer` rejects any shortfall (`PriceTransferMismatch`);
> `RoyaltyVault.payLicense` credits the actual received amount; withdrawals
> transfer the full accrued amount (a fee token's own fee would still apply on
> withdrawal). forge tests include custom callback and fee-on-transfer tokens.

> **Explanation — ERC-721 / NFT / tokenId**
> ERC-721 is the non-fungible token standard: each token is identified by a unique
> `uint256 tokenId` and has one owner; transfers/approvals emit `Transfer`,
> `Approval`, `ApprovalForAll`. AILR's WorkRegistry mints claim NFTs (`workId` =
> tokenId); LicenseRegistry mints license grants (`tokenId` = grant id). In both,
> ids start at 1 and increase.

> **Explanation — `tokenURI` / metadata URI**
> ERC-721 defines `tokenURI(tokenId)` returning a URI to JSON metadata for
> wallets/marketplaces. AILR does not override `tokenURI` (returns empty string);
> Work metadata is stored in `Types.Work.metadataURI` (editable while Claimed),
> and grant terms are hashes/URIs in structs and events. Integrators should read
> contract fields/getters directly, not expect marketplace metadata resolution.

> **Explanation — `safeTransferFrom` / ERC-721 receiver hook**
> `safeTransferFrom` calls `onERC721Received` on a receiving contract after
> updating ownership; if the hook doesn't return the magic selector or reverts,
> the transfer reverts. Minting via `_safeMint` also invokes the hook if the
> recipient is a contract. AILR updates state before mint/transfer and guards
> mutators with `nonReentrant` where callbacks could otherwise reenter.

> **Explanation — soulbound / EIP-5192 / locked**
> A soulbound token is non-transferable and bound to its initial holder. EIP-5192
> adds `locked(tokenId) → bool` and `Locked`/`Unlocked` events for permanently
> non-transferable NFTs. In `LicenseRegistry`, `transferable == false` means
> soulbound: transfers revert `TokenNotTransferable`, `locked()` returns true
> permanently, `Locked` is emitted at mint and `Unlocked` is never emitted.
> `WorkRegistry` tokens are also non-transferable by custom `_update` revert
> (`WorkNotTransferable`) but do **not** implement EIP-5192's `locked()`.

> **Explanation — mint / burn**
> Mint creates a new token (ERC-721 `Transfer` from zero address); burn destroys
> one (to zero address). AILR mints Work and License NFTs but exposes no burn
> function; history/tokens are never deleted (revocation/dispute/void are status
> changes plus events).

> **Explanation — ERC-4907 / rental / user / expires**
> ERC-4907 extends ERC-721 with a time-bounded "user" role separate from the
> owner: `setUser(tokenId, user, expires)`, `userOf(tokenId)` returns user only
> while `expires > now`, `userExpires(tokenId)`, event `UpdateUser`. In AILR only
> the owner can set a user, exclusive grants cannot be rented, active rentals end
> on transfer/revoke/dispute/void/supersede, and historical rental intervals let
> a renter settle usage accrued while they held the rental.

> **Explanation — approval / operator vs owner**
> ERC-721 owners can approve one token (`approve`) or all tokens
> (`setApprovalForAll`) to an operator. AILR's `LicenseRegistry.setUser` requires
> `msg.sender == ownerOf(tokenId)`, so approvals/operators/marketplaces cannot
> rent out someone else's license or transfer a locked token.

> **Explanation — transferable license**
> A grant with `transferable == true` can be moved via ERC-721 `transferFrom` /
> `safeTransferFrom` while it is fully live (`Active` status, inside
> `[validFrom, validTo)`, source verified). Original grantor/beneficiary/deed/scope
> fields stay unchanged; holder changes, ownership intervals are recorded, active
> rental is cleared. Exclusive grants must be non-transferable
> (`ExclusiveMustBeNonTransferable`). An ERC-721 self-transfer (`from == to`) is a
> no-op for AILR history/renter state.

---

## 3. AILR domain objects & lifecycle

> **Explanation — WorkRegistry / work / claim**
> WorkRegistry records claims over creative works. `claimWork(contentHash,
> metadataURI)` is permissionless and mints a soulbound claim NFT. Claim status
> starts `Claimed`; a `VERIFIER_ROLE` holder must call `verifyWork` to make it
> `Verified` before any license can be issued. `contentHash` is the asset hash
> (or Merkle root for a set); metadata URI points off-chain.

> **Explanation — works root / Merkle root**
> A `bytes32` Merkle root representing a set of works. Root owners register it
> (`registerWorksRoot`), a verifier attests it (`verifyWorksRoot`), and then the
> owner can issue collective grants/offers over the root (`workId = 0`,
> `worksRoot = root`) instead of one grant per work. A proof (`proof`) shows a
> particular `workId` is in the root via `isWorkCovered`.

> **Explanation — Merkle tree / leaf / proof / root**
> A binary hash tree: leaves are hashed items (here `leafFor(workId)` double-hash
> of the id), each parent is the hash of its two sorted child hashes, and the root
> commits to all leaves. A proof is the sibling hash at each level; hashing the
> leaf with the proof reproduces the root, proving membership without revealing
> the whole set. AILR sorts work ids ascending, rejects duplicates, and promotes
> an odd leftover node unchanged; Rust `ailr-encoding` and Solidity `leafFor`/
> OpenZeppelin `MerkleProof` must agree (golden vectors test this).

> **Explanation — verifier / attestation / attestation UID**
> A verifier is an accountable key holding `VERIFIER_ROLE`. `attestationUid`
> (bytes32) is an opaque identifier for an off-chain attestation (e.g., an EAS
> attestation or signed verification record). Contracts only require it non-zero
> and store/rotate it; they do not verify its signature, schema, expiry or truth.
> Trust lies in the verifier role and off-chain process.

> **Explanation — EAS (Ethereum Attestation Service)**
> An optional on-chain attestation protocol where attesters make signed claims
> (schemas) identified by UIDs, revocable by the attester. AILR does **not**
> integrate EAS contracts; comments/docs mention EAS as the intended source of
> `verificationUid` / `coverageUid`. Those are just `bytes32` values in AILR.

> **Explanation — LicenseRegistry / grant / license token**
> LicenseRegistry issues each license as an ERC-721 token (`Grant` struct).
> `grant(...)` lets a verified claimant/root owner issue directly; `acceptOffer`
> issues after payment. A grant records grantor, beneficiary, deed/scope hashes,
> valid window, transferability, exclusivity, status, and history. "License" and
> "grant" are used interchangeably in the code/docs.

> **Explanation — grantor / holder / beneficiary / operator / renter**
> - **grantor**: artist/root owner who issued the grant (can revoke/supersede; fixed).
> - **holder**: current ERC-721 owner of the license token (can transfer if
>   allowed, rent via `setUser`, may pay usage if owner interval covers period).
> - **beneficiary**: payee entitled to usage royalties (and upfront offer price);
>   defaults to grantor at mint, can be a separate treasury/collective address;
>   can withdraw accrued vault funds. Immutable for a grant.
> - **operator**: generally a model operator/lab publishing manifests in
>   `ModelRegistry`; in `ModelRegistry` functions, "operator" is the manifest
>   publisher address (`manifest.operator`).
> - **renter / user**: address assigned via ERC-4907 `setUser` for a time window;
>   can pay usage for periods fully inside their rental interval; is not the NFT
>   owner and cannot transfer/rent onward (only owner can call `setUser`).

> **Explanation — offer / standing offer**
> A pre-published license offer (`Offer` struct) created by a verified claimant or
> root owner with fixed terms and optional price/token/expiry. Anyone can accept
> while `Open` and `now < offerExpiresAt` (exclusive expiry; 0 = never) by paying
> the price (if non-zero) and receiving a license token. Grantor can cancel while
> Open. Offers do not auto-cancel at expiry; `acceptOffer` rejects at/after
> `offerExpiresAt`. The offer's ERC-20 token is chosen by the grantor and should be
> verified as trusted by the acceptor.

> **Explanation — deed / deedHash**
> The full legal license text lives off-chain; `deedHash` is a 32-byte commitment
> computed as `keccak256("ailr:v1:deed:" || UTF-8 text)`. Contracts require it
> non-zero and store it; never store the text. Publish the deed off-chain and let
> anyone verify the hash.

> **Explanation — scope / scopeHash / ODRL**
> A machine-readable license scope JSON (e.g., permitted uses, model classes,
> territory, sublicensing, attribution, metering unit, rate, audit rights). ODRL
> (Open Digital Rights Language) is a rights-expression vocabulary often used as
> the schema inspiration. AILR stores only `scopeHash = keccak256("ailr:v1:scope:"
> || canonical_json(scope))`; it does not enforce scope terms on-chain.

> **Explanation — rate card / metered usage**
> Pricing per unit (e.g., `0.0004 USDC` per character) agreed in the off-chain
> scope/report. AILR's `RoyaltyVault.payLicense` accepts caller-supplied `amount`
> and `units` and records them + a `reportHash`; it does not calculate or enforce
> `units × ratePerUnit`. Off-chain enforcement/reporting is required.

> **Explanation — usage report / reportHash**
> An off-chain record of metered usage for a license over a period; `reportHash`
> is `keccak256("ailr:v1:report:" || canonical_json(report))`. In `payLicense`,
> `reportHash` must be non-zero and is emitted in `UsagePaid`; contracts do not
> verify report contents or that amount matches units.

> **Explanation — ModelRegistry / model manifest / manifestHash**
> `ModelRegistry` stores what a model operator declares about a model and the
> licenses it holds. A manifest is off-chain canonical JSON (model ID, versions,
> operator, dataset summary, license references, metering info, etc.) committed
> as `manifestHash = keccak256("ailr:v1:manifest:" || canonical_json(manifest))`
> with a `manifestURI` pointer. `publish` starts an active manifest;
> `declareLicenses` links held/rented license tokens.

> **Explanation — coverage attestation / coverageUid / isCoverageValid**
> An auditor's off-chain opinion that a manifest's declared licenses cover it;
> the auditor anchors its UID via `attestCoverage` (`AUDITOR_ROLE`), requiring
> active manifest, non-empty declarations and every declared token currently
> authorized to the operator. `isCoverageValid` dynamically rechecks active +
> coverageUid + non-empty + all declarations live. It does not verify the
> attestation's content/signature; it's a live consistency signal. Operators must
> re-declare after `update`; adding/removing declarations clears coverage;
> `deactivate` clears coverage and declarations; an empty `declareLicenses([])`
> is a no-op and `clearCoverage` is a no-op when already zero.

> **Explanation — advisory vs administrative roles (role table)**
> AILR roles gate curation, not funds/upgrades: `VERIFIER_ROLE` verifies/disputes
> claims and roots; `DISPUTER_ROLE` suspends Active grants; `ARBITER_ROLE`
> adjudicates/voids claims, roots, grants; `AUDITOR_ROLE` anchors/clears coverage;
> `DEFAULT_ADMIN_ROLE` grants/revokes these roles. None can move vault funds,
> modify stored hashes, delete history, or upgrade contracts. Role holders are
> trusted keys and should be independent/multisig.

> **Explanation — exclusive license**
> `exclusive == true`: one live exclusive grant per work at a time; must be
> single-work (`worksRoot` forbidden) and non-transferable; cannot be rented.
> Future-dated exclusives still block new exclusive grants (checked against
> `_isLive` ignoring `validFrom`). Reinstating a disputed exclusive fails if a
> newer live exclusive exists. Marker bookkeeping: set before mint, cleared on
> revoke/void/supersede/void-adjudication, checked/restored on reinstatement and
> `_issue`. Existing exclusive marker doesn't block non-exclusive grants.

> **Explanation — revoke / supersede / dispute / void**
> - **revoke**: grantor ends an Active grant (`Revoked`, `revokedAt=now`, history
>   kept; no refund).
> - **supersede**: grantor marks Active grant replaced by a live successor of same
>   grantor/source (`Superseded`, `supersededBy`); successor must already exist
>   and be live.
> - **dispute**: disputer suspends an Active grant (`Disputed`, `revokedAt=now`);
>   arbiter resolves.
> - **void**: arbiter sets `Voided` directly (`voidGrant` from Active/Disputed) or
>   via `adjudicate(true)` from Disputed; `Voided` is treated as never valid by
>   `wasValidAt` and rejected by `RoyaltyVault`.
> - **reinstate**: arbiter `adjudicate(false)` on Disputed returns Active, clears
>   `revokedAt`, appends a new active interval; exclusive conflict check applies.
> All keep events/tokens/intervals (append-only status). Historical helpers
> (`wasValidAt`, `wasActiveThroughout`, `wasLicensedAt`, `wasLicensedThroughout`)
> enforce grant status/window (and source verification where applicable), use
> binary search over sorted intervals (O(log n) lookups), and treat `validFrom`
> as inclusive and `validTo` as exclusive.

> **Explanation — period / arrears settlement**
> Usage is settled after the usage period ends ("in arrears"): `payLicense`
> requires `periodEnd <= now`, a valid half-open period inside grant window,
> continuous active/source-verified/payer-authorized intervals. Even if the grant
> later expires/revokes/disputes/supersedes, pre-termination usage can still be
> settled (except if the grant is `Voided`, which never settles). Dispute gaps
> closed by later reinstatement are never payable; use `wasValidAt`/intervals to
> answer historical questions.

> **Explanation — epoch / timestamp sentinel 0**
> AILR stores Unix timestamps as `uint64` with `0` as "unset/never/perpetual"
> depending on field: `validTo = 0` perpetual (otherwise exclusive end: active
> while `now < validTo`); `offerExpiresAt = 0` never expires (otherwise exclusive:
> acceptable while `now < offerExpiresAt`); `revokedAt/terminatedAt/verifiedAt = 0`
> never/not yet; `TimeInterval.end = 0` open-ended. `fmt_ts` in TUI renders 0 as
> `(none)`, with custom strings for validTo/flags. Don't treat 0 as 1970-01-01.

> **Explanation — deployment descriptor**
> `deployments/<chainId>.json` written by the deploy script/setup: `chainId`,
> `deployer`, `admin`, `paymentToken`, `mockPaymentToken`, `startBlock`,
> `deployedAt`, `workRegistry`, `licenseRegistry`, `modelRegistry`,
> `royaltyVault`. Required by CLI/TUI/setup post-checks and shared so others can
> use an instance. It is a local file, not on-chain; gitignored by default.

---

## 4. Hashing, data & verification

> **Explanation — hash / keccak256**
> A one-way function producing a fixed 256-bit (32-byte) digest. Ethereum uses
> Keccak-256 (not NIST SHA3-256). AILR stores `bytes32` digests for content,
> deeds, scopes, manifests, reports and Merkle nodes; changing any input changes
> the digest. Preimage resistance means the original data cannot be recovered
> from the hash; collision resistance means no practical alternative data matches
> it.

> **Explanation — `bytes32` / `address(0)` / `uint64` / `uint256`**
> Solidity fixed-size types: `bytes32` is 32 raw bytes (often a hash/root/UID);
> `address` is 20 bytes; `uint64` holds 0..2^64-1 (used for timestamps/ids to pack
> storage); `uint256` is 256-bit unsigned integer (token amounts/ids). Zero
> values are default storage; `address(0)` commonly means "none/unset" and is
> rejected where a real address is required. Rust mirrors use `B256`, `Address`,
> `uint64`/`u64`, `U256`/`uint256`.

> **Explanation — domain separation / versioned prefix**
> Hashing `"ailr:v1:<type>:" + payload` ensures the same payload hashed as a
> deed, scope, manifest or report yields different digests and can't be swapped
> across roles. Version `v1` allows future format changes while keeping old
> commitments verifiable. `hash_utf8` has no prefix and is only a raw helper used
> in tests.

> **Explanation — canonicalization / canonical JSON**
> Deterministic serialization so independent clients hash identical bytes: keys
> sorted, no whitespace, arrays unchanged, strings JSON-escaped, non-integer
> numbers rejected (decimals as strings). If two parties canonicalize the same
> data differently (key order, spacing, `1.0` vs `"1.0"`), their hashes won't
> match. Rust `canonical_json` enforces these rules; CLI `hash scope/manifest/
> report` parses JSON files with it.

> **Explanation — commitment scheme / reveal**
> Store a hash now, reveal the original data later; anyone recomputes the hash to
> prove it matches. It hides content (especially important for private legal
> terms) while making tampering detectable. A hash does not prove the revealed
> content was legally valid or true; it only proves the commitment matches.

> **Explanation — golden vector / ABI drift test**
> A golden vector is a fixed input/output pair checked into tests to prevent
> accidental changes in algorithms/encoding (e.g., known hash `G_DEED`, leaf,
> root). An ABI drift test compares Rust-generated struct type strings against
> Solidity compiled ABI artifacts in `out/` so hand-written Rust mirrors cannot
> silently diverge from Solidity return structs.

> **Explanation — UTC timestamp formatting (TUI)**
> The TUI converts Unix seconds to `YYYY-MM-DD HH:MM:SS UTC (unix)` using an
> integer civil-date algorithm without external chrono dependencies; 0 maps to
> `(none)` or a caller-provided label. `registry-cli` inspection prints raw
> integers.

---

## 5. Rust tooling & terminal/API terms

> **Explanation — Rust / crate / Cargo**
> Rust is a memory-safe systems language; a crate is a package/compilation unit;
> Cargo is its build/dependency/test tool. This workspace has crates `ailr-encoding`
> and `ailr-cli` (library + two binaries). `Cargo.lock` pins dependency versions.

> **Explanation — `sol!` macro / Alloy**
> Alloy is a Rust Ethereum SDK; `alloy_sol_types::sol!` parses Solidity-like
> declarations/structs/interfaces into Rust types and encoding/decoding helpers.
> `#[sol(rpc)]` generates a typed client wrapper for contract views. `Provider`
> handles JSON-RPC HTTP calls; `alloy-signer-local` derives addresses from private
> keys/validates secp256k1 keys.

> **Explanation — async / tokio / channel**
> Async Rust (`async`/`await`, `#[tokio::main]`) lets network I/O run concurrently
> without blocking threads. Tokio's `mpsc` channels pass typed messages between
> tasks. The TUI spawns one background worker task; UI and worker communicate via
> `Request`/`Response` channels so rendering/navigation stay synchronous and
> testable.

> **Explanation — TUI / ratatui / crossterm / TestBackend**
> Terminal User Interface: full-screen interactive terminal app. `ratatui`
> renders widgets/layouts; `crossterm` reads keys and handles raw mode. `TestBackend`
> is ratatui's in-memory backend used by UI tests to assert rendered cell text.
> `registry-tui` runs only after printing normal errors for bad config before
> terminal init, and restores the terminal afterward.

> **Explanation — clap / derive parser**
> Rust CLI parsing library. Derive macros turn structs/enums into command-line
> parsers with `--help`, positional args, flags, env fallbacks, validation and
> default values. AILR uses clap for `registry-cli` (`work/grant/offer/manifest/
> hash/setup`), `registry-tui`, and setup flags.

> **Explanation — serde / serde_json**
> Rust serialization/deserialization framework. `serde_json` parses/writes JSON;
> `#[serde(rename_all = "camelCase")]` maps `chain_id` ↔ `chainId`. Unknown fields
> are ignored by default by `Deployment`; `serde_json::Value` is used for canonical
> hashing and CLI output.

> **Explanation — `anyhow` error context**
> Error handling crate for application code; `Context` adds human-readable context
> to underlying errors, and the binaries print `error: {err:#}` chain and exit
> code 1. `ailr-encoding` uses `thiserror` for a typed library error enum (`Error`).

> **Explanation — saturating conversion (`saturating_to`)**
> Rust numeric conversion that clamps to the destination type's min/max instead
> of wrapping/panicking. TUI converts U256 counts/timestamps via `saturating_to`
> (counts could exceed `u64` in theory; clamps to max) and `format_native_balance`
> uses `saturating_to::<u64>` for fractional digits. Solidity `uint64` casts use a
> checked helper in `Time.sol` for `block.timestamp`.

> **Explanation — hidden input / raw mode**
> `crossterm` `enable_raw_mode()` disables line buffering/echo; the wizard reads
> key events, echoes `*` for chars, handles backspace/Enter/Esc/Ctrl-C, then
> disables raw mode. When stdin isn't a terminal (pipe), it reads a regular line
> instead. Used only for private key / explorer API key prompts.

> **Explanation — child process environment**
> The setup wizard launches `forge` as a child process and sets/removes specific
> environment variables via `Command::env`/`env_remove` (`plan_env`). The private
> key is passed in that child environment, not written to disk. Other inherited
> variables remain unless explicitly removed (see CONCERNS).

---

## 6. Security & operations terms

> **Explanation — audit / internal vs independent audit**
> An audit is a structured security review of code/design for vulnerabilities and
> specification mismatches. AILR has had five internal audit reports (initial
> audit + follow-ups 1–4, documented in `AUDIT*.md`), but **no independent
> third-party audit**. Internal review is not a substitute; do not deploy with
> real money or rights before independent audit.

> **Explanation — threat model / trust assumption**
> The set of actors and capabilities you assume are honest/compromised. In AILR,
> role holders (verifier/disputer/arbiter/auditor/admin) are trusted keys;
> off-chain attesters/reporters are not verified by code; token contracts are
> assumed standard except for explicit fee-on-transfer handling; users must
> protect private keys. Contracts enforce invariants and access control but
> cannot prevent off-chain dishonesty or under-reporting.

> **Explanation — simulation / dry-run / broadcast**
> Foundry `forge script` runs a script against a simulated VM (no state changes on
> chain) unless `--broadcast` is passed. AILR setup always simulates first, then
> requires explicit confirmation before broadcasting. Caveat: `Deploy.s.sol` writes
> the deployment descriptor even during simulation; setup's `DescriptorBackup`
> removes/restores it so dry runs/aborts leave no fake deployment file.

> **Explanation — block explorer / source verification**
> A website/indexer to inspect addresses, transactions, code and events (e.g.,
> Etherscan-compatible explorers for Base/Arbitrum/OP). Source verification tells
> the explorer your deployed bytecode corresponds to published source +
> constructor args, enabling human-readable contract interaction. AILR's
> `verify_sources.py` uses `forge verify-contract` with `cast abi-encode`
> constructor arguments read from the descriptor.

> **Explanation — deployment descriptor / startBlock**
> The JSON file describing a deployment. `startBlock` is the planned first
> deployment block (`block.number + 1` before broadcast), useful for starting log
> indexing; `deployedAt` is the script's block timestamp. CLI/TUI use descriptor
> addresses/chainId; setup post-deploy additionally reads `royaltyVault`/`admin`
> from raw JSON for code/role checks.

> **Explanation — indexer / event replay**
> A service that reads logs from a start block and maintains derived
> state/history/search. AILR ships no indexer; full historical reconstruction
> (transfers, disputes, rental changes) requires replaying events. On-chain
> interval helpers cover key historical questions but current structs store only
> summaries; use events/indexer for complete audit trails.

> **Explanation — upgradeable contract / proxy (not used here)**
> A pattern where a fixed proxy address delegates calls to replaceable logic
> contracts, letting admins change behavior. AILR deliberately does not use it:
> code and constructor wiring are immutable. "Upgrades" mean deploying new
> contracts and clients migrating to a new descriptor.

> **Explanation — protocol fee / fee switch (not present)**
> A cut of payments taken by the platform. AILR has no fee variable, no fee
> recipient, no fee switch: `acceptOffer` pays 100% directly to beneficiary;
> `RoyaltyVault.payLicense` credits 100% (actual received) to beneficiary;
> withdrawals pay it all out. Implementing a fee would require new contracts.

> **Explanation — escrow / refund (not present)**
> A neutral holder releasing funds on conditions or returning them. AILR does not
> escrow upfront prices (direct buyer→beneficiary transfer) and has no refund or
> reversal function. Revoking/voiding a license later does not return upfront
> payments; years/paid periods are final. Off-chain contracts/implementations
> must handle remedies if needed.
