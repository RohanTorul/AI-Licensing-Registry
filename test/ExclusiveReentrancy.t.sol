// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {Types} from "../contracts/Types.sol";

/// @dev Malicious holder contract that attempts to re-enter `grant` while it is
///      receiving the ERC-721 mint callback, trying to create a second exclusive
///      grant over the same work.
contract ExclusiveReenterer {
    LicenseRegistry internal immutable licenseRegistry;
    bool public reentrySucceeded;
    uint256 public reentryAttempts;
    bool private _reentered;
    LicenseRegistry.GrantParams internal _second;

    constructor(LicenseRegistry licenseRegistry_) {
        licenseRegistry = licenseRegistry_;
    }

    function claimWork(WorkRegistry workRegistry, bytes32 contentHash, string calldata uri) external {
        workRegistry.claimWork(contentHash, uri);
    }

    function attackFirst(LicenseRegistry.GrantParams calldata first, LicenseRegistry.GrantParams calldata second)
        external
    {
        _second = second;
        uint256 tokenId = licenseRegistry.grant(first);
        require(tokenId == 1, "unexpected token id");
    }

    function onERC721Received(address, address, uint256, bytes calldata)
        external
        returns (bytes4)
    {
        if (!_reentered) {
            _reentered = true;
            reentryAttempts += 1;
            try licenseRegistry.grant(_second) returns (uint256) {
                reentrySucceeded = true;
            } catch {
                // expected after the fix
            }
        }
        return this.onERC721Received.selector;
    }
}

contract ExclusiveReentrancyTest is RegistryTestBase {
    function test_exclusiveGrantCannotBeDuplicatedByMintCallbackReentrancy() public {
        ExclusiveReenterer attacker = new ExclusiveReenterer(licenseRegistry);

        attacker.claimWork(workRegistry, keccak256("evil-work"), "ipfs://evil");
        uint256 workId = workRegistry.totalClaims();
        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256("att"));

        LicenseRegistry.GrantParams memory first = _grantParams();
        first.workId = workId;
        first.holder = address(attacker);
        first.exclusive = true;

        LicenseRegistry.GrantParams memory second = _grantParams();
        second.workId = workId;
        second.holder = address(attacker);
        second.exclusive = true;
        second.deedHash = keccak256("second-deed");

        attacker.attackFirst(first, second);

        // The re-entrant attempt must have been rejected and only one exclusive minted.
        assertTrue(attacker.reentryAttempts() == 1);
        assertFalse(attacker.reentrySucceeded());
        assertEq(licenseRegistry.totalGrants(), 1);

        Types.Grant memory g = licenseRegistry.grantOf(1);
        assertEq(uint256(g.status), uint256(Types.GrantStatus.Active));
        assertTrue(g.exclusive);
    }
}
