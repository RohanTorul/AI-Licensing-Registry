// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {Types} from "../contracts/Types.sol";

/// @dev Bounded random actions over a small pool of works to exercise the
///      grant/revoke/dispute/void/exclusivity state machine.
contract LicenseHandler is Test, IERC721Receiver {
    WorkRegistry public immutable workRegistry;
    LicenseRegistry public immutable licenseRegistry;
    uint256[] internal workIds;

    constructor(WorkRegistry workRegistry_, LicenseRegistry licenseRegistry_) {
        workRegistry = workRegistry_;
        licenseRegistry = licenseRegistry_;
        for (uint256 i = 0; i < 3; ++i) {
            workRegistry.claimWork(keccak256(abi.encode("handler-work", i)), "ipfs://handler");
            workIds.push(workRegistry.totalClaims());
        }
    }

    function verifyAll() external {
        for (uint256 i = 0; i < workIds.length; ++i) {
            workRegistry.verifyWork(workIds[i], keccak256(abi.encode("handler-att", workIds[i])));
        }
    }

    function _nowTs() internal view returns (uint64) {
        // casting to 'uint64' is safe because unix timestamps fit for millennia.
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(vm.getBlockTimestamp());
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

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

    function revokeRandom(uint8 idIdx) external {
        uint256 total = licenseRegistry.totalGrants();
        if (total == 0) return;
        uint256 id = (uint256(idIdx) % total) + 1;
        try licenseRegistry.revoke(id) {} catch {}
    }

    function disputeRandom(uint8 idIdx) external {
        uint256 total = licenseRegistry.totalGrants();
        if (total == 0) return;
        uint256 id = (uint256(idIdx) % total) + 1;
        try licenseRegistry.dispute(id) {} catch {}
    }

    function adjudicateRandom(uint8 idIdx, bool voided) external {
        uint256 total = licenseRegistry.totalGrants();
        if (total == 0) return;
        uint256 id = (uint256(idIdx) % total) + 1;
        try licenseRegistry.adjudicate(id, voided) {} catch {}
    }

    function voidWork(uint8 workIdx) external {
        uint256 workId = workIds[uint256(workIdx) % workIds.length];
        try workRegistry.disputeWork(workId) {} catch {}
        try workRegistry.adjudicate(workId, true) {} catch {}
    }

    function skipTime(uint32 delta) external {
        vm.warp(uint256(_nowTs()) + (uint256(delta) % 30 days));
    }
}

/// @dev L10: state-machine invariants (foundry.toml [invariant]).
contract InvariantsTest is Test {
    WorkRegistry internal workRegistry;
    LicenseRegistry internal licenseRegistry;
    LicenseHandler internal handler;

    function setUp() public {
        vm.warp(1_700_000_000);
        workRegistry = new WorkRegistry(address(this));
        licenseRegistry = new LicenseRegistry(address(this), workRegistry);
        handler = new LicenseHandler(workRegistry, licenseRegistry);

        workRegistry.grantRole(workRegistry.VERIFIER_ROLE(), address(handler));
        workRegistry.grantRole(workRegistry.ARBITER_ROLE(), address(handler));
        licenseRegistry.grantRole(licenseRegistry.DISPUTER_ROLE(), address(handler));
        licenseRegistry.grantRole(licenseRegistry.ARBITER_ROLE(), address(handler));
        handler.verifyAll();

        targetContract(address(handler));
    }

    function _countsAsLiveExclusive(Types.Grant memory g) internal view returns (bool) {
        return g.workId != 0 && g.exclusive && g.status == Types.GrantStatus.Active
            && (g.validTo == 0 || uint256(g.validTo) >= vm.getBlockTimestamp());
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

    function invariant_activeGrantRequiresLicensableWork() public view {
        uint256 total = licenseRegistry.totalGrants();
        for (uint256 i = 1; i <= total; ++i) {
            if (!licenseRegistry.isActive(i)) continue;
            Types.Grant memory g = licenseRegistry.grantOf(i);
            if (g.workId != 0 && !workRegistry.isLicensable(g.workId)) {
                revert("active grant rests on a non-licensable work");
            }
        }
    }
}
