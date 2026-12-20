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

---

## 7. Solidity, EVM & contract mechanics

> **Explanation — ABI (Application Binary Interface) / ABI encoding**
> The ABI is the machine-readable description of a contract's functions, events,
> errors and struct outputs: function names, argument types/order, return types
> and event topics. Calls on-chain are encoded as calldata according to the ABI;
> return data is ABI-encoded too. Solidity `abi.encode(a, b)` produces 32-byte
> padded, standard ABI words (used for Merkle leaves here: `abi.encode(workId)`);
> `abi.encodeWithSelector` prefixes a 4-byte function selector (used in tests for
> `vm.expectRevert`). Keeping Rust `sol!` mirrors and Solidity ABI in sync is
> checked by the ABI-drift test. `cast abi-encode "constructor(address)" <addr>`
> creates constructor arguments for source verification.

> **Explanation — function selector / interface ID / EIP-165**
> A function selector is the first 4 bytes of `keccak256("name(argTypes)")`; it is
> how the EVM dispatches calldata to a contract function. An ERC-165 interface ID
> is the XOR of all function selectors in an interface; contracts advertise it via
> `supportsInterface(bytes4)` so callers can detect standard support. AILR returns
> ERC-721, AccessControl (via `super`), ERC-4907 and EIP-5192 interface IDs from
> `LicenseRegistry.supportsInterface`; `WorkRegistry` supports ERC-721 and
> AccessControl but not EIP-5192.

> **Explanation — storage / memory / calldata / stack**
> In Solidity, **storage** is the contract's persistent state on-chain (expensive,
> survives calls); **memory** is temporary per-call mutable memory; **calldata**
> is immutable input data attached to an external call (cheapest, read-only);
> the **stack** holds small local values during execution. Structs can be passed
> as `calldata` (external read-only views) or decoded to `memory` for internal
> mutation; mappings/arrays in storage persist. AILR structs in events/return
> values are ABI-encoded copies, not pointers to storage.

> **Explanation — visibility `external` / `public` / `internal` / `private`**
> Visibility controls who can call a function: `external` only from outside the
> contract (part of the ABI, calldata args); `public` from outside or inside
> (ABI, usually memory/calldata args); `internal` only inside or derived
> contracts; `private` only inside the same contract. State variables are
> `internal/private` by convention here; getters are explicit functions. A function
> changing from `external` to `public` keeps the same ABI selector but allows
> internal calls (done for `wasValidAt`/`grantOf` to share logic).

> **Explanation — `view` / `pure` / state-changing / non-payable**
> `view` functions promise not to modify state (read-only `eth_call`, no gas for
> callers via RPC); `pure` functions neither read nor modify state (e.g.,
> `leafFor`, `MockUSDC.decimals`). Other functions need a transaction and gas.
> Functions without `payable` reject native currency sent as `msg.value`; AILR
> has no `payable` functions and no `receive`/`fallback`, so every AILR contract
> rejects plain ETH transfers.

> **Explanation — modifier / `onlyRole` / `nonReentrant`**
> A modifier wraps a function body with reusable checks/effects (`function f()
> external onlyRole(DISPUTER_ROLE)`). `onlyRole(role)` reverts with
> `AccessControlUnauthorizedAccount` unless `msg.sender` has the role;
> `nonReentrant` is OpenZeppelin's `ReentrancyGuard` lock preventing nested calls
> while a guarded function runs. Modifiers are inlined at compile time, not
> dynamic dispatch.

> **Explanation — AccessControl / role hash / `hasRole` / `grantRole` / `revokeRole` / `renounceRole`**
> OpenZeppelin `AccessControl` stores `mapping(bytes32 role => mapping(address
> account => bool)) hasRole`. A role id is normally `keccak256("ROLE_NAME")`;
> `DEFAULT_ADMIN_ROLE` is `bytes32(0)` and can grant/revoke all roles on that
> contract. In AILR the deploy script/setup grants specialized roles to admin or
> handover addresses; `post_deploy` calls `hasRole` to verify. There is no
> contract role that can move vault funds or change stored deed/scope hashes.

> **Explanation — struct / enum / mapping / array**
> A `struct` groups named fields (e.g., `Types.Grant`); an `enum` is a small
> finite set of values stored as `uint8` in ABI-facing code (`WorkStatus`,
> `GrantStatus`, `OfferStatus`); a `mapping(K => V)` is a hash table (no length/
> iteration); an array is an ordered list with length (AILR uses append-only
> arrays for intervals and `_linkedLicenses`, with swap-remove on unlink).
> Mappings/arrays of structs live in storage; events carry copies.

> **Explanation — contract account vs externally owned account (EOA)**
> An EOA is an address controlled by a private key (a wallet); a contract account
> is an address controlled by its bytecode, with no private key. Both can send
> transactions/calls and receive/hold tokens; only contracts have code/`eth_getCode`
> non-empty. Contracts can also be beneficiaries/operators/renters; a contract
> beneficiary must implement a way to call `withdraw`/`withdrawTo`.

> **Explanation — deployed bytecode / initcode / EIP-170**
> Creation transactions carry initcode (constructor + runtime code); the
> resulting deployed **runtime bytecode** is stored permanently at the address.
> EIP-170 caps runtime bytecode at 24,576 bytes per contract on Ethereum (and
> many EVM chains); Foundry `forge build --sizes -D warnings` checks this and
> CI treats the size gate as enforced. `LicenseRegistry` is 22,702 B at the
> current commit (1,874 B margin); new functionality needs monitoring/splitting.

> **Explanation — `abi.encode` vs `bytes.concat` / checked arithmetic**
> `abi.encode` ABI-pads values to 32-byte words; `bytes.concat` simply joins raw
> byte chunks (used in `leafFor(workId) = keccak256(bytes.concat(keccak256(abi.encode(workId))))`).
> Solidity 0.8+ checks arithmetic for overflow/underflow by default and reverts;
> AILR uses `uint64` timestamps after the explicit `Time.nowTs()` cast helper.
> Unchecked blocks could wrap silently, so avoid them unless justified.

> **Explanation — EIP-712**
> A standard for hashing and signing typed structured data (domain separator +
> type hash + struct fields) so wallets can display readable signing requests.
> AILR does **not** yet use EIP-712; claims/grants are direct transactions from
> the claimant/grantor. Gasless relayer support is on the roadmap (`EIP-712
> signed claims/grants`), and contract state/hashing would need to match.

> **Explanation — ERC-1155 / ERC-2981 (not implemented)**
> ERC-1155 is a multi-token standard where one contract manages many fungible and
> non-fungible token classes (considered in `DESIGN.md` for collective grants
> held by many licensees, not implemented). ERC-2981 is an optional royalty-info
> interface for NFT marketplaces (resale royalties); AILR does **not** implement
> it, so transferable licenses pay the original artist no resale royalty.

> **Explanation — CREATE2 / salt (not used)**
> CREATE2 deploys a contract to a deterministic address using `keccak256(0xff ++
> deployer ++ salt ++ keccak256(initcode))`. A "salt" is an arbitrary value mixed
> in to choose among multiple deterministic addresses. AILR does not use CREATE2;
> Merkle leaves are deterministic over work ids with no owner salt, which is why
> root registration has the squatting caveat in `CONCERNS.md`.

> **Explanation — `tx.origin` vs `msg.sender` (phishing note)**
> `tx.origin` is the original EOA that signed the transaction; `msg.sender` is the
> immediate caller (which can be a contract). Using `tx.origin` for authorization
> is dangerous (phishing contracts can induce calls). AILR never uses `tx.origin`
> for auth; all authorization is based on `msg.sender` and roles/ownership.

---

## 8. Testing & quality-assurance terms

> **Explanation — unit / integration / end-to-end tests**
> Unit tests isolate one function/contract with mocked or in-process state.
> Integration tests combine multiple contracts/modules to test interaction.
> End-to-end tests walk a real user flow across everything (deploy → claim →
> verify → offer → purchase → manifest → coverage → payment → withdraw).
> Foundry's `test/` suite includes all three in-process; `Demo.t.sol` is the
> printed end-to-end demo.

> **Explanation — Foundry test contract / `setUp` / assertions**
> A Foundry test is a Solidity contract inheriting `forge-std/Test`; `setUp()`
> runs before each test to deploy/seed fresh state; `test*` functions assert with
> `assertTrue`, `assertFalse`, `assertEq`, etc. `RegistryTestBase` in
> `test/Base.t.sol` is the shared abstract fixture (not a test contract itself).
> A test failing reverts; Foundry reports pass/fail per test function and suite.

> **Explanation — fuzz testing**
> Instead of fixed inputs, Foundry generates random values for function
> parameters and runs the test for each (256 runs configured in `foundry.toml`),
> shrinking counterexamples automatically. AILR fuzz tests check properties such
> as soulbound grants always being locked/untransferable, `wasValidAt` matching
> the validity window, and vault payments crediting the exact received amount.
> Foundry treats test functions with parameters as fuzz tests (e.g.
> `testFuzz_...`, `testfuzz_...`).

> **Explanation — invariant / stateful testing / handler**
> Invariant tests run random sequences of actions (calls to a "handler"
> contract) and after each sequence verify properties that must always hold.
> `LicenseHandler` in `test/Invariants.t.sol` wraps calls in `try/catch` and
> randomly grants/offers/rents/disputes/voids/pays/skips time; invariants check
> at most one live exclusive per work, active grants require licensable sources,
> vault solvency for the handler, manifest declaration cap and that valid
> coverage implies a live active manifest. Configured: 64 runs, depth 32.

> **Explanation — proof of concept (PoC) / regression test**
> A PoC is a minimal focused test or script demonstrating a suspected defect
> before fixing it. A regression test is a permanent test added after a fix so
> the same bug cannot return. Each audit finding in this repo was reproduced
> with a PoC; the permanent regression tests (examples in
> `test/AuditFollowup4.t.sol`) guard the fixed behavior. The original throw-away
> PoCs from the audit are described in `AUDIT-FOLLOWUP-4.md`.

> **Explanation — golden vector / differential / ABI-drift test**
> A golden vector pins an expected output for fixed input (e.g., known Keccak
> hashes, Merkle leaf/root/proof constants) so algorithm/encoding changes are
> noticed. Differential testing checks two implementations agree (here Rust tree
> paths/hashes vs Solidity `leafFor`/OpenZeppelin `MerkleProof` and golden JS
> vectors). ABI-drift testing compares compiled Solidity ABI struct field names/
> types with Rust `sol!` struct type strings.

> **Explanation — Foundry cheatcodes (`vm.prank`, `vm.warp`, `vm.expectRevert`, `vm.expectEmit`, `vm.recordLogs`)**
> Cheatcodes are special `vm.*` calls available only in tests that manipulate
> the test EVM: `vm.prank(addr)` sets the next call's `msg.sender`;
> `vm.warp(ts)` sets `block.timestamp`; `vm.expectRevert(selector)` asserts the
> next call reverts with an error; `vm.expectEmit(...)` asserts event emission;
> `vm.recordLogs()`/`vm.getRecordedLogs()` inspect emitted logs; `vm.deal` funds
> native balances (not used in current tests); `vm.createSelectFork` would test
> against live state (not used).

> **Explanation — `TestBackend` / rendered buffer**
> ratatui's `TestBackend` renders a UI into an in-memory grid of cells instead of a
> real terminal. UI tests call `Terminal::draw`, read each cell's symbol across
> rows, and assert text fragments appear (tabs, status, help overlay, error).
> This tests layout/rendering without needing a TTY and catches accidental blank
> screens or missing labels.

> **Explanation — coverage / gas report / size gate**
> Coverage (`forge coverage --report summary`) measures which source lines/
> branches tests execute; high numbers don't guarantee correctness but reveal
> untested paths. Gas reports (`forge test --gas-report`) show per-function gas
> consumption; AILR currently documents them but CI does not gate a gas budget.
> The size gate (`forge build --sizes -D warnings`) fails if runtime bytecode
> exceeds EIP-170 or other size warnings; it runs in CI.

> **Explanation — lint / format / clippy / warnings-as-errors / CI**
> A linter checks code for suspicious patterns beyond compilation: `forge lint`
> for Solidity rules, `clippy` for Rust; formatters (`forge fmt`, `cargo fmt`)
> enforce deterministic style. `-D warnings` turns compiler/tool warnings into
> errors so CI fails on them. CI (Continuous Integration, GitHub Actions in
> `.github/workflows/ci.yml`) runs these checks plus builds/tests on every push
> or pull request; local commands mirror them in `SECURITY.md`.

---

## 9. Off-chain, RPC & API terms

> **Explanation — on-chain vs off-chain**
> On-chain means persisted/executed in blockchain state and visible to all nodes
> (contracts, events, hashes, token ownership). Off-chain means stored/computed
> outside the chain (deed text, metadata files, manifests, usage reports, signing
> keys, indexers, front-ends). AILR deliberately puts only commitments/hashes,
> statuses and events on-chain; full texts and rate cards stay off-chain.

> **Explanation — JSON-RPC / `eth_call` / `eth_chainId` / `eth_getCode` / `eth_getBalance` / `eth_getLogs`**
> JSON-RPC is the HTTP request/response protocol nodes expose. `eth_call`
> executes a read-only contract call without a transaction; `eth_chainId` returns
> the chain's ID; `eth_getCode` returns contract bytecode (empty for EOAs/no
> code); `eth_getBalance` returns native balance in wei; `eth_getLogs` queries
> events by address/topics/block range. AILR CLI/TUI call the first four via
> Rust Alloy; indexers typically use `eth_getLogs`.

> **Explanation — provider / endpoint / RPC URL**
> A provider is the client library object that sends JSON-RPC requests to an RPC
> URL (endpoint). AILR's Rust tools use `ProviderBuilder::new().connect_http(url)`;
> the deploy script/`forge` use `--rpc-url`. Before reporting, AILR checks the
> endpoint's chain ID and contract code to catch wrong-chain/RPC misconfiguration.

> **Explanation — read-only / mutating operation**
> A read-only operation (`view`/`pure`, `eth_call`, CLI inspection, TUI) changes
> no chain state, needs no private key/gas and can run against public RPCs. A
> mutating operation sends a transaction (claim, verify, create/accept offer,
> rent, transfer, revoke, dispute, pay, withdraw, deploy) and needs a signer and
> gas. `registry-cli` inspection/hash commands and `registry-tui` are read-only;
> `registry-cli setup` is the only mutating helper (delegates to `forge script`).

> **Explanation — deterministic / pure state model / `window.seek`**
> Deterministic means the same input produces the same output every time.
> AILR's Rust TUI models state transitions as pure functions of key/response
> inputs; the video storyboard animations are pure functions of time via
> `window.seek(t)` (no random layout, timeouts or requestAnimationFrame), which
> lets Playwright capture exact frames reproducibly. Non-determinism in
> tests or media would make replays/hashing unreliable.

> **Explanation — `cast` / `forge` CLI subcommands (cheat sheet)**
> `forge build` compiles contracts; `forge test` runs tests; `forge script`
> simulates/broadcasts deployment scripts; `forge verify-contract` submits source
> to explorers; `forge lint`/`fmt` check style; `cast call`/`send` are read/
> write RPC calls; `cast abi-encode` encodes constructor args; `cast chain-id`
> reads chain ID. AILR wraps `forge script` in `registry-cli setup` and invokes
> `cast abi-encode` in `verify_sources.py`.

---

## 10. Money, legal, compliance & trust terms

> **Explanation — fiat vs crypto / stablecoin**
> Fiat is government-issued currency (USD/EUR) held in bank/payment accounts;
> crypto is blockchain-native value. A stablecoin is an ERC-20 token designed to
> track fiat value (USDC is the main example here). AILR settles only in ERC-20
> tokens; there is no fiat on/off-ramp, bank integration, card processor or
> custodian in this repo. Fiat payout requires an external payment processor/
> treasury layer.

> **Explanation — on-ramp / off-ramp**
> An on-ramp converts fiat to crypto (e.g., buying USDC); an off-ramp converts
> crypto to fiat/bank payout. AILR records on-chain entitlements and ERC-20
> transfers; design docs suggest a payment processor can off-ramp the same usage
> events to fiat, but that layer is not implemented here. Most artists may need
> such an off-ramp (and KYC/compliance) to receive usable money.

> **Explanation — KYC / KYB / AML / tax**
> Know Your Customer / Know Your Business are identity/verification checks;
> Anti-Money Laundering rules require monitoring/reporting; tax rules may require
> invoicing, withholding or reporting. AILR contracts do not perform any of
> these; they are pseudonymous address-based. Any fiat/legal implementation layer
> must handle identity, sanctions, tax and recordkeeping with counsel.

> **Explanation — invoice / billing / metered usage / arrears**
> An invoice is a bill for a period/amount; meter/billing measures usage and
> calculates charges. AILR's `payLicense` is a self-reported settlement record
> (payer supplies amount/units/reportHash after the period ends — "in arrears"),
> not an automatic meter or invoice generator. Rates live off-chain; contracts
> validate period ownership/active/source status, not price correctness.

> **Explanation — indemnity / insurance / warranty**
> Indemnity is a promise to cover another party's losses/liability; insurance
> pools risk; a warranty is a contractual assurance. Third-party attestations
> (coverage opinions) can support underwriting, but AILR contracts provide only
> evidence/records, not legal indemnity, insurance or warranty. Any commercial
> liability layer is off-chain/contractual.

> **Explanation — C2PA / content provenance / ODRL**
> C2PA (Coalition for Content Provenance and Authenticity) is a technical
> standard for cryptographically signed provenance metadata attached to media
> (Content Credentials). ODRL (Open Digital Rights Language) is a JSON/XML
> vocabulary for expressing rights/permissions/duties. AILR uses hashes of
> ODRL-style scope JSON and mentions C2PA-style model artifact manifests; it does
> not implement C2PA signing/verification or ODRL policy evaluation on-chain.

> **Explanation — multisig / DAO / guild**
> A multisig (multi-signature wallet, e.g., Safe) requires several keys to
> approve a transaction, reducing single-key risk; a DAO is a token/collective-
> governed organization; a guild is a collective/association of creators. AILR
> roles should be given to independent multisigs/guilds/DAOs or renounced;
> `DEFAULT_ADMIN_ROLE` can reassign roles, and `RENOUNCE_ADMIN` leaves no admin.

> **Explanation — pseudonymous address / public chain privacy**
> Blockchain addresses are pseudonymous: transactions are public and linkable,
> not anonymous. AILR stores addresses, hashes, timestamps and events publicly;
> legal identities, confidential rates, deed text and usage reports should stay
> off-chain/encrypted. On-chain data is permanent and world-readable.

> **Explanation — right of publicity / deepfake statutes / EU AI Act (GPAI)**
> Right of publicity (image/personality rights) and state deepfake/voice-cloning
> statutes give people control over commercial use of their likeness/voice; they
> vary by jurisdiction and are not the same as copyright. The EU AI Act is a
> regulation with transparency/obligations for general-purpose AI (GPAI) models
> and certain AI systems; it is not legal advice and compliance depends on role,
> jurisdiction and implementing guidance. AILR's registry can provide evidence
> (who licensed what to whom), but does not itself satisfy any legal regime — get
> counsel for your use case.

---

## 11. Media & video pipeline terms

> **Explanation — TTS / Kokoro-82M / Qwen3-TTS 1.7B / ONNX / voice model**
> Text-to-speech (TTS) synthesizes spoken audio from text. A voice model is a
> trained neural model producing speech from phonemes/text; Kokoro-82M is an
> ~82-million-parameter open TTS model run locally through ONNX Runtime (ONNX is
> an open neural-network interchange format/runtime). The AILR v1/v2 narration
> used Kokoro's `af_heart` voice locally (`docs/video/build_audio.py`); the v3
> showcase uses **Qwen3-TTS 1.7B** (`Qwen3-TTS-12Hz-1.7B-CustomVoice`, speaker
> `Aiden`, local PyTorch CUDA inference via `docs/video/build_audio_qwen.py`, no
> cloud TTS). Model files stay in local caches/model directories, not the repo.

> **Explanation — WAV / PCM / loudness LUFS / true peak dBTP / loudnorm**
> WAV is uncompressed digital audio, typically PCM (Pulse-Code Modulation) samples. Loudness for
> broadcast/web is measured in LUFS (Loudness Units relative to Full Scale;
> integrated loudness `-16 LUFS` is a web/streaming target), and true peak in
> dBTP (decibels relative to full scale, `-1.5 dBTP` leaves headroom to avoid
> clipping). `ffmpeg loudnorm` normalizes integrated loudness and true peak.

> **Explanation — H.264 / x264 / CRF / bitrate / yuv420p / AAC / faststart**
> H.264 (AVC) is a widely supported video codec; x264 is the encoder library.
> CRF (Constant Rate Factor) targets constant perceived quality (lower number =
> higher quality/bigger file); bitrate targets an average data rate (`kbps`/
> `Mbps`), used for the compact 2-pass encode. `yuv420p` is chroma-subsampled
> pixel format needed for broad player compatibility. AAC is the audio codec;
> `+faststart` moves the MP4 index (moov atom) to the start so HTTP playback
> begins sooner. AILR videos: H.264 High, yuv420p, 30 fps, 1920×1080, AAC 48 kHz
> stereo.

> **Explanation — ffmpeg / ffprobe / 2-pass encoding**
> `ffmpeg` is the command-line media converter/muxer; `ffprobe` inspects stream
> metadata (codecs, duration, dimensions, bitrates). Two-pass encoding analyzes
> the video on pass 1 and distributes bits optimally on pass 2 to hit a target
> size/bitrate (used for the `<20 MB` compact v2 cut). `ffmpeg -f null -` decodes
> the whole file to verify integrity.

> **Explanation — Playwright / Chromium / CDP / page capture**
> Playwright is browser automation software; it drives headless Chromium, and
> the Chrome DevTools Protocol (CDP) `Page.captureScreenshot` captures lossless
> PNG frames of the storyboard after calling `window.seek(t)`. The frame PNGs
> are piped straight into ffmpeg, so no raw frames are stored on disk.

> **Explanation — storyboard / timeline.js / captions SRT / poster**
> A storyboard is the animated HTML/CSS/JS stage (`storyboard.html` /
> `storyboard-v2.html`); `timeline*.js` exports generated timing data
> (`window.TIMELINE`) for scenes/parts; SRT is the SubRip subtitle text format
> (captions are also burned into the video); a poster is the still cover image
> (PNG/JPG). AILR keeps original and v2 storyboards/captions/timelines and both
> video cuts plus compact v2; build intermediates live in ignored `.build/`.

> **Explanation — VMAF / master vs compact / media licensing**
> VMAF (Video Multimethod Assessment Fusion) is a perceptual video-quality score
> versus a reference (1–100 scale; compact v2 scored 95.2 against the v2 master).
> The master is the high-bitrate rendition; the compact is a smaller re-encode
> preserving resolution/content for easier sharing. Bundled fonts (Inter, Space
> Grotesk, JetBrains Mono) are SIL OFL; the Kokoro model has its own upstream
> license; narration/design/soundtrack are original to this repository (MIT).

---

## 12. Repository, publishing & open-source terms

> **Explanation — Git / repository / commit / branch / main / remote**
> Git is the version-control system; a repository stores commits (snapshots of
> the tree with metadata/messages). A branch is a movable pointer to a commit;
> AILR's current release branch is `main`, and `audit-fix-2026-12-16` is an older
> merged audit branch. A remote is the hosted copy (`origin`); pushing sends
> commits to it. Cloning copies the repo; CI on a remote runs on pushed branches.

> **Explanation — `.gitignore` / `.gitattributes` / Git LFS**
> `.gitignore` tells Git which untracked paths never to stage (build outputs,
> local deployments, `.env*`, media `.build/`, caches, OS/editor files). It does
> **not** untrack already committed files. `.gitattributes` sets per-pattern
> behavior: LF normalization, binary markers (MP4/images/fonts), and Linguist
> documentation classification. Git LFS (Large File Storage) stores large binary
> blobs outside normal Git objects and commits tiny pointer files; if a host
> requires it, migrate videos with `git lfs migrate` (see `CONTRIBUTING.md`) or
> attach them as release assets.

> **Explanation — submodule / `lib/` dependency pinning**
> A git submodule is a separate Git repository recorded at a specific commit
> inside another repo (here `lib/forge-std` and `lib/openzeppelin-contracts`).
> `clone --recursive`/`git submodule update --init --recursive` materializes them
> at the pinned commits; `foundry.toml` remappings point imports at those paths.
> `Cargo.lock` similarly pins Rust crate versions.

> **Explanation — SPDX / MIT license / open source**
> SPDX license identifiers (e.g., `SPDX-License-Identifier: MIT` in each source
> file / script) declare license per file; the root `LICENSE` is MIT, allowing
> use, modification and redistribution with attribution and no warranty. Open
> source means source is public and licensed; it does not imply security audit,
> production readiness or fitness for a particular legal purpose.

> **Explanation — semantic versioning / changelog / contributing guide**
> Semantic versioning is `MAJOR.MINOR.PATCH` (`0.1.0` here indicates pre-1.0);
> a changelog lists added/changed/fixed items per snapshot; a contributing guide
> documents setup, required checks, style, security and media rules. These help
> contributors and users know status and how to participate; AILR has
> `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md` and `docs/README.md` as the
> entry points.

> **Explanation — README / docs-as-code / Markdown**
> A README is the front-page document Git hosts render; docs-as-code keeps
> architecture, API, operations, tests and glossary in version-controlled
> Markdown/HTML next to code so they review in the same PRs. AILR uses Markdown
> (`*.md`) plus a self-contained HTML infographic; relative links are verified
> and `docs/README.md` is the documentation hub.

> **Explanation — placeholder / upload checklist**
> `<your-repo-url>` is a placeholder to replace with your real repository URL
> when publishing/cloning. Upload checklist: remove secrets, confirm ignored
> artifacts (`out/`, `target/`, `deployments/`, `.env`, `docs/video/.build/`),
> check line endings/binary attributes, verify links and CI on `main`, keep the
> unaudited warning prominent, and decide media/LFS policy before pushing.
