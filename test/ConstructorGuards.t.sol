// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {MockUSDC} from "../contracts/mocks/MockUSDC.sol";

/// @dev M9: zero-address constructor arguments are rejected.
contract ConstructorGuardsTest is Test {
    address internal constant ADMIN = address(0xA11CE);

    function test_workRegistryRejectsZeroAdmin() public {
        vm.expectRevert(WorkRegistry.ZeroAddress.selector);
        new WorkRegistry(address(0));
    }

    function test_licenseRegistryRejectsZeroAdminAndZeroRegistry() public {
        WorkRegistry work = new WorkRegistry(ADMIN);
        vm.expectRevert(LicenseRegistry.ZeroAddress.selector);
        new LicenseRegistry(address(0), work);
        vm.expectRevert(LicenseRegistry.ZeroAddress.selector);
        new LicenseRegistry(ADMIN, WorkRegistry(address(0)));
    }

    function test_modelRegistryRejectsZeroAdminAndZeroRegistry() public {
        LicenseRegistry license = new LicenseRegistry(ADMIN, new WorkRegistry(ADMIN));
        vm.expectRevert(ModelRegistry.ZeroAddress.selector);
        new ModelRegistry(address(0), license);
        vm.expectRevert(ModelRegistry.ZeroAddress.selector);
        new ModelRegistry(ADMIN, LicenseRegistry(address(0)));
    }

    function test_royaltyVaultRejectsZeroTokenAndZeroRegistry() public {
        MockUSDC usdc = new MockUSDC();
        LicenseRegistry license = new LicenseRegistry(ADMIN, new WorkRegistry(ADMIN));
        vm.expectRevert(RoyaltyVault.ZeroAddress.selector);
        new RoyaltyVault(IERC20(address(0)), license);
        vm.expectRevert(RoyaltyVault.ZeroAddress.selector);
        new RoyaltyVault(IERC20(address(usdc)), LicenseRegistry(address(0)));
    }
}
