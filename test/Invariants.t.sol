// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {MockUSDC} from "../contracts/mocks/MockUSDC.sol";
import {Types} from "../contracts/Types.sol";

/// @dev Bounded random actions over a small pool of works/roots to exercise the
///      grant / root / offer / rental / vault / manifest state machine.
contract LicenseHandler is Test, IERC721Receiver {
    address internal constant RENTER = address(0xB0B);

    WorkRegistry public immutable workRegistry;
    LicenseRegistry public immutable licenseRegistry;
    ModelRegistry public immutable modelRegistry;
    RoyaltyVault public immutable vault;
    MockUSDC public immutable token;
    bytes32 public immutable root;

    uint256[] internal workIds;
    uint256[] internal offerIds;
    uint256[] internal manifestIds;

    constructor(
        WorkRegistry workRegistry_,
        LicenseRegistry licenseRegistry_,
        ModelRegistry modelRegistry_,
        RoyaltyVault vault_,
        MockUSDC token_
    ) {
        workRegistry = workRegistry_;
        licenseRegistry = licenseRegistry_;
        modelRegistry = modelRegistry_;
        vault = vault_;
        token = token_;
        root = keccak256("handler-root");

        for (uint256 i = 0; i < 3; ++i) {
            workRegistry.claimWork(keccak256(abi.encode("handler-work", i)), "ipfs://handler");
            workIds.push(workRegistry.totalClaims());
        }
        workRegistry.registerWorksRoot(root, "ipfs://handler-root");

        token.mint(address(this), 1e24);
        token.approve(address(vault), type(uint256).max);
    }

    /// @dev Idempotent: only verifies claims/roots that are still `Claimed`.
    function verifyAll() external {
        for (uint256 i = 0; i < workIds.length; ++i) {
            uint256 workId = workIds[i];
            if (workRegistry.getWork(workId).status == Types.WorkStatus.Claimed) {
                workRegistry.verifyWork(workId, keccak256(abi.encode("handler-att", workId)));
            }
        }
        if (workRegistry.getWorksRoot(root).status == Types.WorkStatus.Claimed) {
            workRegistry.verifyWorksRoot(root, keccak256("handler-root-att"));
        }
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    function _nowTs() internal view returns (uint64) {
        // casting to 'uint64' is safe because unix timestamps fit for millennia.
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(vm.getBlockTimestamp());
    }

    // --- grants ---------------------------------------------------------

    function grantRandom(uint8 workIdx, uint64 fromOffset, uint64 duration, bool exclusive, bool transferable)
        external
    {
        uint256 workId = workIds[uint256(workIdx) % workIds.length];
        uint64 start = _nowTs() + (fromOffset % 1_000);
        uint64 end = start + 1 + (duration % 1_000);
        LicenseRegistry.GrantParams memory p = LicenseRegistry.GrantParams({
            workId: workId,
            worksRoot: bytes32(0),
            deedHash: keccak256("handler-deed"),
            scopeHash: keccak256("handler-scope"),
            validFrom: start,
            validTo: end,
            transferable: transferable,
            exclusive: exclusive,
            holder: address(this),
            beneficiary: address(this)
        });
        try licenseRegistry.grant(p) {} catch {}
    }

    function grantRootRandom(uint64 fromOffset, uint64 duration, bool transferable) external {
        uint64 start = _nowTs() + (fromOffset % 1_000);
        uint64 end = start + 1 + (duration % 1_000);
        LicenseRegistry.GrantParams memory p = LicenseRegistry.GrantParams({
            workId: 0,
            worksRoot: root,
            deedHash: keccak256("handler-root-deed"),
            scopeHash: keccak256("handler-root-scope"),
            validFrom: start,
            validTo: end,
            transferable: transferable,
            exclusive: false,
            holder: address(this),
            beneficiary: address(this)
        });
        try licenseRegistry.grant(p) {} catch {}
    }

    function revokeRandom(uint8 idIdx) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        try licenseRegistry.revoke(id) {} catch {}
    }

    function disputeRandom(uint8 idIdx) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        try licenseRegistry.dispute(id) {} catch {}
    }

    function adjudicateRandom(uint8 idIdx, bool voided) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        try licenseRegistry.adjudicate(id, voided) {} catch {}
    }

    function voidGrantRandom(uint8 idIdx) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        try licenseRegistry.voidGrant(id) {} catch {}
    }

    function _grantId(uint8 idIdx) internal view returns (uint256) {
        uint256 total = licenseRegistry.totalGrants();
        if (total == 0) return 0;
        return (uint256(idIdx) % total) + 1;
    }

    // --- collective roots / works --------------------------------------

    function voidWork(uint8 workIdx) external {
        uint256 workId = workIds[uint256(workIdx) % workIds.length];
        try workRegistry.disputeWork(workId) {} catch {}
        try workRegistry.adjudicate(workId, true) {} catch {}
    }

    function voidRoot() external {
        try workRegistry.disputeWorksRoot(root) {} catch {}
        try workRegistry.adjudicateWorksRoot(root, true) {} catch {}
    }

    // --- offers ---------------------------------------------------------

    function createOfferRandom(uint8 workIdx, uint32 duration, bool exclusive, bool transferable, bool useRoot)
        external
    {
        LicenseRegistry.OfferParams memory o = LicenseRegistry.OfferParams({
            token: address(0),
            workId: useRoot ? 0 : workIds[uint256(workIdx) % workIds.length],
            worksRoot: useRoot ? root : bytes32(0),
            deedHash: keccak256("handler-offer-deed"),
            scopeHash: keccak256("handler-offer-scope"),
            licenseValidFrom: 0,
            licenseValidTo: _nowTs() + 1 + uint64(duration % 1_000),
            offerExpiresAt: 0,
            price: 0,
            transferable: transferable,
            exclusive: exclusive && !transferable && !useRoot,
            beneficiary: address(0)
        });
        try licenseRegistry.createOffer(o) returns (uint256 id) {
            offerIds.push(id);
        } catch {}
    }

    function acceptOfferRandom(uint8 idx) external {
        if (offerIds.length == 0) return;
        uint256 offerId = offerIds[uint256(idx) % offerIds.length];
        try licenseRegistry.acceptOffer(offerId) {} catch {}
    }

    function cancelOfferRandom(uint8 idx) external {
        if (offerIds.length == 0) return;
        uint256 offerId = offerIds[uint256(idx) % offerIds.length];
        try licenseRegistry.cancelOffer(offerId) {} catch {}
    }

    // --- ERC-4907 rentals -----------------------------------------------

    function rentRandom(uint8 idIdx, uint32 duration) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        uint64 expires = _nowTs() + 1 + uint64(duration % 1_000);
        try licenseRegistry.setUser(id, RENTER, expires) {} catch {}
    }

    // --- vault ----------------------------------------------------------

    function payRandom(uint8 idIdx, uint32 unitSeed) external {
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        Types.Grant memory g = licenseRegistry.grantOf(id);
        uint64 nowTs = _nowTs();
        uint64 start = g.validFrom;
        uint64 end = nowTs;
        if (g.validTo != 0 && g.validTo < end) end = g.validTo;
        if (end <= start) return;
        try vault.payLicense(id, 100, start, end, 1 + (uint256(unitSeed) % 1_000), keccak256("handler-report")) {}
            catch {}
    }

    function withdrawRandom() external {
        try vault.withdraw() {} catch {}
    }

    // --- manifests ------------------------------------------------------

    function publishManifestRandom(bytes32 seed) external {
        uint256 id = modelRegistry.publish(keccak256(abi.encode("handler-manifest", seed)), "ipfs://m");
        manifestIds.push(id);
    }

    function declareManifestRandom(uint8 manifestIdx, uint8 idIdx) external {
        if (manifestIds.length == 0) return;
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        uint256 manifestId = manifestIds[uint256(manifestIdx) % manifestIds.length];
        uint256[] memory ids = new uint256[](1);
        ids[0] = id;
        try modelRegistry.declareLicenses(manifestId, ids) {} catch {}
    }

    function unlinkManifestRandom(uint8 manifestIdx, uint8 idIdx) external {
        if (manifestIds.length == 0) return;
        uint256 id = _grantId(idIdx);
        if (id == 0) return;
        uint256 manifestId = manifestIds[uint256(manifestIdx) % manifestIds.length];
        try modelRegistry.unlinkLicense(manifestId, id) {} catch {}
    }

    function attestManifestRandom(uint8 manifestIdx) external {
        if (manifestIds.length == 0) return;
        uint256 manifestId = manifestIds[uint256(manifestIdx) % manifestIds.length];
        try modelRegistry.attestCoverage(manifestId, keccak256("handler-cov")) {} catch {}
    }

    function updateManifestRandom(uint8 manifestIdx, bytes32 seed) external {
        if (manifestIds.length == 0) return;
        uint256 manifestId = manifestIds[uint256(manifestIdx) % manifestIds.length];
        try modelRegistry.update(manifestId, keccak256(abi.encode("handler-manifest-v2", seed)), "ipfs://m2") {}
            catch {}
    }

    function deactivateManifestRandom(uint8 manifestIdx) external {
        if (manifestIds.length == 0) return;
        uint256 manifestId = manifestIds[uint256(manifestIdx) % manifestIds.length];
        try modelRegistry.deactivate(manifestId) {} catch {}
    }

    // --- time -----------------------------------------------------------

    function skipTime(uint32 delta) external {
        vm.warp(uint256(_nowTs()) + (uint256(delta) % 30 days));
    }
}

/// @dev R13: expanded state-machine invariants (foundry.toml [invariant]).
contract InvariantsTest is Test {
    WorkRegistry internal workRegistry;
    LicenseRegistry internal licenseRegistry;
    ModelRegistry internal modelRegistry;
    MockUSDC internal usdc;
    RoyaltyVault internal vault;
    LicenseHandler internal handler;

    function setUp() public {
        vm.warp(1_700_000_000);
        workRegistry = new WorkRegistry(address(this));
        licenseRegistry = new LicenseRegistry(address(this), workRegistry);
        modelRegistry = new ModelRegistry(address(this), licenseRegistry);
        usdc = new MockUSDC();
        vault = new RoyaltyVault(IERC20(address(usdc)), licenseRegistry);
        handler = new LicenseHandler(workRegistry, licenseRegistry, modelRegistry, vault, usdc);

        workRegistry.grantRole(workRegistry.VERIFIER_ROLE(), address(handler));
        workRegistry.grantRole(workRegistry.ARBITER_ROLE(), address(handler));
        licenseRegistry.grantRole(licenseRegistry.DISPUTER_ROLE(), address(handler));
        licenseRegistry.grantRole(licenseRegistry.ARBITER_ROLE(), address(handler));
        modelRegistry.grantRole(modelRegistry.AUDITOR_ROLE(), address(handler));
        handler.verifyAll();

        targetContract(address(handler));
    }

    function _countsAsLiveExclusive(Types.Grant memory g) internal view returns (bool) {
        // Conservative (ignores validFrom and work liveness): still proves the core invariant.
        return g.workId != 0 && g.exclusive && g.status == Types.GrantStatus.Active
            && (g.validTo == 0 || g.validTo >= block.timestamp);
    }

    function invariant_atMostOneLiveExclusivePerWork() public view {
        uint256 total = licenseRegistry.totalGrants();
        for (uint256 i = 1; i <= total; ++i) {
            Types.Grant memory a = licenseRegistry.grantOf(i);
            if (!_countsAsLiveExclusive(a)) continue;
            for (uint256 j = i + 1; j <= total; ++j) {
                Types.Grant memory b = licenseRegistry.grantOf(j);
                if (_countsAsLiveExclusive(b) && b.workId == a.workId) {
                    revert("two live exclusives for one work");
                }
            }
        }
    }

    function invariant_activeGrantRequiresLicensableSource() public view {
        uint256 total = licenseRegistry.totalGrants();
        for (uint256 i = 1; i <= total; ++i) {
            if (!licenseRegistry.isActive(i)) continue;
            Types.Grant memory g = licenseRegistry.grantOf(i);
            if (g.workId != 0) {
                if (!workRegistry.isLicensable(g.workId)) {
                    revert("active grant rests on a non-licensable work");
                }
            } else if (!workRegistry.isWorksRootLicensable(g.worksRoot)) {
                revert("active collective grant rests on a non-licensable root");
            }
        }
    }

    function invariant_vaultSolventForHandler() public view {
        if (usdc.balanceOf(address(vault)) < vault.accrued(address(handler))) {
            revert("vault holds less than accrued for beneficiary");
        }
    }

    function invariant_manifestLinksWithinCap() public view {
        uint256 total = modelRegistry.totalManifests();
        uint256 cap = modelRegistry.MAX_DECLARED_LICENSES();
        for (uint256 i = 1; i <= total; ++i) {
            if (modelRegistry.linkedLicenses(i).length > cap) {
                revert("manifest exceeds declared-license cap");
            }
        }
    }

    function invariant_coverageValidImpliesLiveActiveManifest() public view {
        uint256 total = modelRegistry.totalManifests();
        for (uint256 i = 1; i <= total; ++i) {
            if (!modelRegistry.isCoverageValid(i)) continue;
            ModelRegistry.Manifest memory m = modelRegistry.getManifest(i);
            if (!m.active || m.coverageUid == bytes32(0)) {
                revert("valid coverage on inactive/unattested manifest");
            }
            uint256[] memory tokens = modelRegistry.linkedLicenses(i);
            if (tokens.length == 0) revert("valid coverage without declarations");
            for (uint256 j = 0; j < tokens.length; ++j) {
                if (!modelRegistry.isDeclarationLive(i, tokens[j])) {
                    revert("valid coverage with a non-live declaration");
                }
            }
        }
    }
}
