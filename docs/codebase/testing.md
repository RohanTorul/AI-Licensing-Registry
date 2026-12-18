# Testing Guide

AILR has two automated test suites:

- **Foundry/Solidity:** 122 test cases reported by `forge test --summary` across
  **10 test contracts** (suite file `test/Base.t.sol` is an abstract helper, not a
  test contract).
- **Rust:** 53 unit tests across `ailr-encoding` (16), the `ailr-cli` library
  (20: TUI model + TUI rendering), and the `registry-cli` binary/setup module
  (17).

All checks pass at the time these docs were generated. See
[`CONCERNS.md`](./CONCERNS.md) for gaps not covered by automated tests and
[`SECURITY.md`](../../SECURITY.md) for CI enforcement.

> **Explanation — unit vs integration vs end-to-end tests**
> A unit test exercises one function/contract in isolation with controlled
> inputs; an integration test combines several components (e.g., registry +
> vault + manifests); an end-to-end test walks a realistic full scenario from
> deployment through claim, purchase, manifest and payment. Foundry's `test/`
> suite mixes all three using an in-process EVM with `vm.prank`/`vm.warp`/`vm.fee`
> style cheatcodes. `test/Demo.t.sol` is an end-to-end walkthrough used both as a
> test and as a printed demonstration (`forge test --match-test
> test_EndToEndDemo -vv`).

> **Explanation — fuzz test**
> Instead of one fixed input, Foundry generates randomized inputs (256 runs per
> fuzz test by default from `foundry.toml`) and checks the assertion holds for
> all of them. Foundry shrinks failing cases to a minimal counterexample. AILR
> has fuzz tests for soulbound invariants, `wasValidAt` window behavior, and
> vault payment credit accounting.

> **Explanation — invariant / stateful test**
> Foundry's invariant testing executes random sequences of actions on a handler
> contract (here `LicenseHandler`) and after each sequence checks a property
> (invariant) holds across the whole system state. `foundry.toml` configures
> `invariant.runs = 64`, `depth = 32`, `fail_on_revert = false` (handler actions
> wrap calls in `try/catch` so invalid random actions simply revert internally).
> Forge's summary reports the whole invariant test contract as one test case,
> even though it contains five invariant functions.

---

## 1. Foundry tests

Run:

```bash
forge test -vv
forge test --summary
forge test --match-test test_EndToEndDemo -vv
forge test --match-contract RoyaltyVaultTest -vv
forge test --match-test testFuzz -vv
forge coverage --report summary
```

Configuration (`foundry.toml`): solc 0.8.26, optimizer 200, fuzz runs 256,
invariant runs 64/depth 32/fail_on_revert false, warnings denied in build/lint.

### 1.1 `test/Base.t.sol` — shared fixture (abstract)

`RegistryTestBase` deploys WorkRegistry, LicenseRegistry, ModelRegistry, MockUSDC,
RoyaltyVault with test addresses (artist, verifier, arbiter, lab, other, renter,
auditor, disputer), grants roles, defines `T0 = 1_700_000_000`, constant
`DEED`/`SCOPE`, mirrored events for `vm.expectEmit`, helpers:
`_registerVerifiedWork`, `_registerVerifiedRoot`, `_grantParams`,
`_offerParams`, `_issueSimpleGrant`, `_nowTs`, `_expectUnauthorized`,
`_approveUsdc`. All suites inherit it (except `ConstructorGuardsTest` which
deploys directly to test zero-arg reverts, and `InvariantsTest` which builds its
own handler setup).

### 1.2 Suite counts and focus

| Test contract | File | Passed | Focus |
|---|---|---:|---|
| `AcceptOfferTokenSafetyTest` | `AcceptOfferTokenSafety.t.sol` | 2 | Malicious ERC-20 reentrancy during `acceptOffer`; fee-on-transfer rejection |
| `ConstructorGuardsTest` | `ConstructorGuards.t.sol` | 4 | Zero-address constructor args on all four contracts |
| `DemoTest` | `Demo.t.sol` | 1 | Full end-to-end walkthrough with printed trace |
| `ExclusiveReentrancyTest` | `ExclusiveReentrancy.t.sol` | 1 | Mint callback reentrancy cannot create second exclusive |
| `InvariantsTest` | `Invariants.t.sol` | 1 (5 invariant functions) | Stateful handler invariants (see §1.3) |
| `LicenseOffersTest` | `LicenseOffers.t.sol` | 12 | Offer creation/acceptance/payment/cancel/expiry/root/exclusive rules |
| `LicenseRegistryTest` | `LicenseRegistry.t.sol` | 48 | Grants, lifecycle, history, rentals, Merkle, exclusivity, interface support |
| `ModelRegistryTest` | `ModelRegistry.t.sol` | 14 | Manifests, declarations, coverage, unlink, caps, dynamic validity |
| `RoyaltyVaultTest` | `RoyaltyVault.t.sol` | 24 | Payment validation, historical authorization/arrears, withdrawals, fee-on-transfer |
| `WorkRegistryTest` | `WorkRegistry.t.sol` | 15 | Claims, verification, disputes, roots, metadata, reentrancy, events |
| **Total** | | **122** | |

### 1.3 All Foundry test functions

#### `AcceptOfferTokenSafety.t.sol` (2)

- `test_maliciousTokenCallbackCannotReenterOtherMutators` — `CallbackToken`
  ERC-20 calls `licenseRegistry.cancelOffer` from within `transferFrom`;
  `nonReentrant` rejects, offer stays open, tokens paid, grant minted.
- `test_feeOnTransferTokenIsRejected` — 10% fee token; `acceptOffer` reverts
  `PriceTransferMismatch(1000, 900)`, offer stays Open, no grant, balances
  unchanged (atomic revert).

#### `ConstructorGuards.t.sol` (4)

- `test_workRegistryRejectsZeroAdmin` — `ZeroAddress`.
- `test_licenseRegistryRejectsZeroAdminAndZeroRegistry`.
- `test_modelRegistryRejectsZeroAdminAndZeroRegistry`.
- `test_royaltyVaultRejectsZeroTokenAndZeroRegistry`.

#### `Demo.t.sol` (1)

- `test_EndToEndDemo` — deploy → claim → verify → create offer (750e6 MockUSDC,
  1-year term, collective beneficiary) → lab accepts → publish manifest +
  declare token → auditor attests coverage → lab pays 800e6 USDC for 2,000,000
  characters for first 30 days → beneficiary withdraws 750+800 = 1,550 USDC;
  asserts statuses, owner, locked, coverage, vault totals and prints a full
  annotated trace.

#### `ExclusiveReentrancy.t.sol` (1)

- `test_exclusiveGrantCannotBeDuplicatedByMintCallbackReentrancy` — attacker
  contract calls `grant` and in `onERC721Received` tries a second exclusive
  `grant` over same work; reentrant call rejected, only one grant exists.

#### `Invariants.t.sol` (5 invariant functions; Forge reports suite as 1)

Handler `LicenseHandler` holds works/root, has roles (verifier, arbiter,
disputer, auditor), creates random grants (single/root), offers, rentals,
payments, manifest ops, time skips, disputes/voids/revocations; all in `try/catch`.
Target contract is handler. Invariants:

- `invariant_atMostOneLiveExclusivePerWork`
- `invariant_activeGrantRequiresLicensableSource`
- `invariant_vaultSolventForHandler`
- `invariant_manifestLinksWithinCap`
- `invariant_coverageValidImpliesLiveActiveManifest`

#### `LicenseOffers.t.sol` (12)

- `test_publishesOfferAndAnyoneCanAcceptWithPayment` — creates priced offer with
  beneficiary `other`, lab approves and accepts; checks grant fields, direct
  payment, offer status/acceptedBy/grantTokenId, double accept reverts.
- `test_beneficiaryCanAcceptOwnPaidOffer` — when acceptor == beneficiary, token
  transfer skipped (no balance/allowance needed); grant minted.
- `test_freeOfferNeedsNoPaymentAndDefaultsBeneficiaryToGrantor` — zero price,
  beneficiary default grantor, no payment required.
- `test_validatesOffersAtCreation` — claimant only, verified work only, XOR
  reference, non-zero hashes, exclusive/transferable rule, price/token rule,
  expiry not past, valid window.
- `test_grantorCanCancelAndCancelledCannotBeAccepted` — non-grantor reverts;
  cancel sets Cancelled; accepting cancelled reverts `OfferNotOpen`.
- `test_expiredOfferCannotBeAccepted` — after `warp` past expiry, accept reverts
  `OfferExpired`.
- `test_acceptanceFailsIfWorkWasVoidedAfterOfferPublished` — work disputed+voided
  after offer; accept reverts `WorkNotLicensable`.
- `test_offerWithExpiredWindowRejectedAndAcceptAfterWindowReverts` — expired
  license window rejected at creation; window ending between creation/accept
  causes `_issue` `InvalidWindow`.
- `test_supportsCollectiveMerkleRootOffers` — root owner offer accepted; grant has
  `worksRoot`, `workId=0`.
- `test_collectiveOfferRequiresVerifiedRootOwnedByCreator` — non-owner/unverified
  root rejected.
- `test_collectiveExclusiveOfferRejectedAtCreation` — `ExclusiveRequiresWork`.
- `test_exclusiveOffersRespectSingleExclusiveRule` — existing live exclusive
  blocks new exclusive offer acceptance (`ExclusiveConflict`), etc.

#### `LicenseRegistry.t.sol` (48)

Grant creation, validation, transfer, exclusivity, lifecycle, history, rentals,
Merkle coverage, fuzz:

- `test_refusesToLicenseUnverifiedWork`
- `test_onlyClaimantCanGrant`
- `test_validatesReferencesAndWindow`
- `test_mintsTheGrantAndStoresAnchoredTerms`
- `test_nonTransferableGrantIsLockedAndCannotBeTransferred`
- `test_transferableGrantCanBeAssignedAndHistoryIsKept`
- `test_lockedIsPermanentSoulboundSemantics`
- `test_exclusiveGrantsConflictUntilRevoked`
- `test_supportsERC4907AndEIP5192Interfaces`
- `test_revokeOnlyGrantorKeepsTokenAndClearsActive`
- `test_isActiveRespectsValidityWindow`
- `test_wasValidAtAnswersHistoricalQuestions`
- `test_grantEmitsTransferBeforeBusinessEvents`
- `test_wasValidAtRespectsWorkDisputeAndVoid`
- `test_wasValidAtRespectsRootDisputeAndVoid`
- `test_wasValidAtStopsAtSupersede`
- `test_wasValidAtStopsAtDisputeAndResumesOnReinstatement`
- `test_disputeToVoidInvalidatesAForcedGrant`
- `test_disputeToReinstateReturnsGrantToActive`
- `test_supersedeRejectsInactiveOrUnrelatedSuccessor`
- `test_nonActiveGrantCannotBeTransferred`
- `test_transferableGrantCannotMoveOutsideWindowOrAfterWorkVoid`
- `test_voidGrantByArbiterInvalidatesActiveGrant`
- `testFuzz_soulboundGrantAlwaysLockedAndUntransferable(uint64 fromOffset, uint64 duration)`
- `testFuzz_wasValidAtMatchesWindowForActiveGrant(uint64 ts)`
- `test_supersedeMarksGrantReplaced`
- `test_supersedeRejectsInvalidSuccessor`
- `test_ownerCanRentOutRightUntilExpiry`
- `test_onlyHolderCanSetUser`
- `test_userOfExpiresAtExactTimestamp`
- `test_extendingSameRenterKeepsOriginalStart`
- `test_transferClearsTheRenter`
- `test_cannotSetUserOnRevokedGrant`
- `test_leafForMatchesGoldenVectors`
- `test_merkleCoversWorkByProof`
- `test_merkleOddTreePromotesLastNode`
- `test_isWorkCoveredRespectsInactiveAndWindow`
- `test_singleWorkGrantCoversOnlyThatWork`
- `test_grantRejectsAlreadyExpiredWindow`
- `test_futureDatedExclusiveBlocksAnotherExclusive`
- `test_expiredExclusiveDoesNotBlockAndMarkerFollowsNewExclusive`
- `test_reinstatingExclusiveConflictsWithNewLiveExclusive`
- `test_exclusiveGrantCannotBeRented`
- `test_collectiveGrantCannotBeExclusive`
- `test_collectiveGrantRejectsUnregisteredOrUnverifiedRoot`
- `test_workVoidAfterGrantInvalidatesGrant`
- `test_collectiveRootVoidAfterGrantInvalidatesGrant`
- `test_verifiedRootCanOnlyBeUsedByItsOwner`

#### `ModelRegistry.t.sol` (14)

- `test_publishesManifestAndDeclaresHeldLicenses`
- `test_declareRejectsNonOperator`
- `test_declareRejectsSomeoneElsesLicense`
- `test_declareRejectsRevokedLicense`
- `test_clearCoverageEmitsDistinctEvent`
- `test_addingDeclarationInvalidatesExistingCoverage`
- `test_inactiveManifestRejectsUpdatesDeclarationsUnlinksAndAttestation`
- `test_declareCapRespectsDuplicatePrecedence`
- `test_attestCoverageRejectsEmptyManifest`
- `test_renterDeclarationStopsCountingAfterRentalExpiry`
- `test_unlinkRemovesDeclarationAndInvalidatesCoverage`
- `test_coverageValidityFollowsLicenseRevocation`
- `test_updateClearsLinkedLicenses`
- `test_auditorAttestsCoverageAndUpdateInvalidatesIt`

#### `RoyaltyVault.t.sol` (24)

- `test_credits100PercentAndWithdraws`
- `test_rejectsZeroAmountsBadPeriodsAndUnknownLicenses`
- `test_paysBeneficiaryNotGrantor`
- `testfuzz_paymentCreditsExactlyTheAmount(uint96 amount, uint64 units)` (fuzz;
  note function name lowercase `testfuzz`, Foundry still recognizes it? Actually
  Forge treats `testFuzz`/`test` prefix; `testfuzz` starts with `test` so it runs
  as normal fuzz? Output count includes it as one of 24; it did pass.)
- `test_rejectsVoidedAndTerminatedBeforePeriod`
- `test_onlyHolderOrRenterCoveringPeriodCanPay`
- `test_reportValidation`
- `test_reinstatementPreservesArrearsAndHistory`
- `test_historicalOwnerAuthorization`
- `test_grantDisputeGapPreservedOnReinstatement`
- `test_renterSettlesArrearsAfterGrantRevoke`
- `test_renterSettlesArrearsAfterDispute`
- `test_renterSettlesArrearsAfterTransfer`
- `test_renterSettlesArrearsAfterWorkVoid`
- `test_renterSettlesArrearsAfterReRent`
- `test_voidedGrantStillRejectsAllSettlementIncludingRenters`
- `test_rejectsPeriodsStraddlingGrantTermination`
- `test_rejectsPeriodsStraddlingSourceTermination`
- `test_settlesInArrearsAfterLicenseExpiry`
- `test_revokedGrantSettlesPreTerminationUsage`
- `test_workVoidedAfterPeriodStillSettlesPreVoidUsage`
- `test_withdrawToRedirectsToAnotherAddress`
- `test_feeOnTransferTokenCreditsReceivedAmount`
- `test_periodMustLieInsideGrantWindow`

#### `WorkRegistry.t.sol` (15)

- `test_claimsWorkAndIsNotLicensableUntilVerified`
- `test_workTokenIsSoulbound`
- `test_disputeAdjudicateVoidAndReinstate`
- `test_onlyVerifierVerifies_onlyArbiterAdjudicates`
- `test_unknownWorkViewsRevert`
- `test_verifierCannotOverturnDispute`
- `test_updateMetadataOnlyWhileClaimed`
- `test_claimWorkRejectsReentrantClaim`
- `test_claimWorkEmitsTransferBeforeWorkClaimed`
- `test_verifierCanRotateAttestationUid`
- `test_worksRootAttestationRotationAndGuards`
- `test_verifyWorkCannotOverwriteExistingAttestation`
- `test_unverifiedClaimCannotBeReinstated`
- `test_worksRootLifecycle`
- `test_unverifiedWorksRootCannotBeReinstated`

---

## 2. Rust tests (53)

Run:

```bash
# from repository root; forge build first for ABI drift test
forge build
cargo test --workspace -- --list    # list tests
cargo test --workspace
cargo test -p ailr-encoding
cargo test -p ailr-cli
cargo test -p ailr-cli sol_structs_match_compiled_artifacts
```

### 2.1 `ailr-encoding` (16)

All in `crates/encoding/src/lib.rs::tests`:

- `deed_hashes_match_golden`
- `scope_hashes_match_golden`
- `canonical_json_sorts_keys_and_hashes_identically`
- `manifest_hash_matches_golden`
- `report_hash_matches_golden`
- `work_leaves_match_golden`
- `tree_7_9_matches_golden`
- `tree_1_2_3_promotes_odd_node`
- `tree_5_matches_golden`
- `single_leaf_tree_has_root_equal_to_leaf`
- `empty_tree_is_rejected`
- `duplicate_work_ids_are_rejected`
- `tree_is_order_independent_and_leaves_are_sorted`
- `verifying_with_wrong_root_or_tampered_proof_fails`
- `float_numbers_are_rejected`
- `hash_domains_are_separated`

Golden values (`G_DEED`, `G_SCOPE`, `G_MANIFEST`, `G_REPORT`, leaves/roots/proofs)
pin parity with previous implementations and Solidity leaf/root conventions.

### 2.2 `ailr-cli` library (`lib.rs` + `tui/`) (20)

**TUI state model (`tui/model.rs`, 13):**

- `timestamps_format_as_utc`
- `short_hex_and_truncate`
- `visible_window_keeps_selection_in_range`
- `counts_populate_tabs_and_selection`
- `navigation_clamps_and_requests_details_lazily`
- `responses_fill_cache_and_summaries`
- `tab_switching_and_number_keys`
- `jump_overlay_validates_and_selects`
- `help_overlay_and_quit_keys`
- `refresh_resets_state_and_requests_connect`
- `connection_failure_is_reported`
- `detail_scroll_keys_are_clamped_at_zero`
- `page_keys_move_selection_by_ten`

**TUI rendering (`tui/ui.rs`, 7):**

- `renders_header_tabs_list_and_detail`
- `renders_loading_and_empty_states`
- `renders_connection_failure_and_detail_error`
- `renders_manifest_notes_and_grants`
- `renders_help_overlay_and_closes_it`
- `renders_jump_overlay_and_error`
- `renders_tiny_terminal_fallback`

Uses `ratatui::backend::TestBackend` and asserts buffer contents/characters for
rendered frames.

### 2.3 `registry-cli` binary + setup (`main.rs`, `setup.rs`) (17)

**CLI/ABI (`main.rs`, 6):**

- `parse_u256_accepts_decimal_and_hex`
- `status_name_maps_and_bounds_checks`
- `deployment_json_parses_and_validates_addresses`
- `cli_parses_setup_command`
- `cli_parses_inspect_and_hash_commands`
- `sol_structs_match_compiled_artifacts` — ABI drift check against `out/*.json`
  (skippable only if `SKIP_ABI_DRIFT_CHECK` set and `out/` missing; panics otherwise)

**Setup wizard (`setup.rs`, 11):**

- `parses_private_key_and_derives_address`
- `rejects_bad_private_keys`
- `parses_addresses_and_rejects_zero`
- `formats_native_balance`
- `known_tokens_match_deploy_script_defaults`
- `network_helpers_cover_known_and_custom_chains`
- `plan_env_sets_mock_and_removes_inherited_vars`
- `plan_env_encodes_token_handover_and_renounce`
- `descriptor_backup_restores_absent_and_existing_files`
- `display_path_strips_windows_verbatim_prefix_only`
- `role_hash_matches_access_control_names`

---

## 3. What is not covered / gaps

Documented here for maintainers; not changed.

1. **No automated live-RPC tests for CLI/TUI.** `worker.rs` network fetching,
   `registry-cli work/grant/offer/manifest` end-to-end output, endpoint failure
   handling and chain-ID mismatch paths are exercised manually, not in cargo tests
   or CI. The worker has no unit tests with a mock provider.
2. **Guided setup wizard has unit tests for helpers only.** Prompt loops, hidden
   input, provider interactions (`probe_network`, `prompt_payment_token`),
   `post_deploy` code/role validation and `run_forge` invocation/backup behavior
   are not automatically tested against Anvil in the workspace tests or CI
   (history says they were run manually against Anvil). CI only smoke-tests
   `Deploy.s.sol` directly with `ALLOW_MOCK_USDC`.
3. **`verify_sources.py` is only smoke-tested via `--dry-run` count of commands.**
   No test exercises actual `forge verify-contract` invocation or secret-safe
   logging; no Python unit tests.
4. **ModelRegistry stale coverage on deactivate is not asserted.** Tests cover
   inactive manifest rejects mutators and dynamic views false, but not whether
   `coverageUid`/declarations remain in raw storage or that
   `CoverageCleared` is not emitted on deactivate.
5. **`LicenseRegistry.wasActiveThroughout` future-dated/expired window behavior
   is not directly tested.** Tests focus on `wasValidAt` and vault guards; the
   interval-view-only semantics are not pinned by a dedicated test.
6. **TUI wrapped-line scroll limit** (logical vs display line count) is untested.
7. **No property tests for ModelRegistry or WorkRegistry state machines** beyond
   the `LicenseHandler` invariants covering the combined system with a small
   pool; no invariant specifically on `ModelRegistry.coverageUid` stale state.
8. **No gas benchmarks enforced in CI** (`--gas-report` not gated; `--sizes`
   warning gate is).
9. **No external audit / formal verification** (strongest gap; see SECURITY.md).
10. **No test of direct native ETH rejection / receive** (no receive/fallback
    exists; Foundry would reject value).
11. **Fee-on-transfer token withdrawal behavior** not tested (only payment
    credit test); not a stated security bug but an accounting nuance.
12. **No frontend/deployment integration tests** (no web UI in repo); video
    storyboards are documentation artifacts, not tested code in CI.
