// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {MockUSDC} from "../contracts/mocks/MockUSDC.sol";

/// @notice Deploy the full registry set to any EVM network.
///
///   PRIVATE_KEY=0x... forge script script/Deploy.s.sol \
///       --rpc-url $RPC_URL --broadcast
///
/// Env:
///   PRIVATE_KEY      deployer key (required)
///   ADMIN_ADDRESS    address that receives all roles (default: deployer)
///   PAYMENT_TOKEN    ERC-20 for offers/royalties (default: known USDC address
///                    for the chain, or a fresh MockUSDC on chain 31337)
///
/// Writes deployments/<chainId>.json (flat keys: chainId, deployer, admin,
/// paymentToken, mockPaymentToken, startBlock, deployedAt, workRegistry,
/// licenseRegistry, modelRegistry, royaltyVault).
contract DeployScript is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        uint256 chainId = block.chainid;
        address admin = vm.envOr("ADMIN_ADDRESS", deployer);

        address paymentToken = vm.envOr("PAYMENT_TOKEN", address(0));
        bool mockPaymentToken = false;
        if (paymentToken == address(0)) {
            paymentToken = _knownPaymentToken(chainId);
            if (paymentToken == address(0)) {
                require(chainId == 31337, "set PAYMENT_TOKEN for this chain");
                mockPaymentToken = true;
            }
        }

        console2.log("Network chainId:", chainId);
        console2.log("Deployer:      ", deployer);
        console2.log("Admin:         ", admin);
        if (!mockPaymentToken) {
            console2.log("Payment token: ", paymentToken);
        }

        uint256 startBlock = block.number;

        vm.startBroadcast(pk);

        if (mockPaymentToken) {
            MockUSDC mock = new MockUSDC();
            paymentToken = address(mock);
        }
        WorkRegistry workRegistry = new WorkRegistry(admin);
        LicenseRegistry licenseRegistry = new LicenseRegistry(admin, workRegistry);
        ModelRegistry modelRegistry = new ModelRegistry(admin, licenseRegistry);
        RoyaltyVault royaltyVault = new RoyaltyVault(IERC20(paymentToken), licenseRegistry);

        vm.stopBroadcast();

        if (mockPaymentToken) {
            console2.log("MockUSDC (test only):", paymentToken);
        }

        // Persist the deployment descriptor. Flat keys keep it easy to parse
        // from the Rust CLI or any other language.
        string memory root = vm.projectRoot();
        vm.createDir(string.concat(root, "/deployments"), true);
        string memory obj = "deployment";
        vm.serializeUint(obj, "chainId", chainId);
        vm.serializeAddress(obj, "deployer", deployer);
        vm.serializeAddress(obj, "admin", admin);
        vm.serializeAddress(obj, "paymentToken", paymentToken);
        vm.serializeBool(obj, "mockPaymentToken", mockPaymentToken);
        vm.serializeUint(obj, "startBlock", startBlock);
        vm.serializeUint(obj, "deployedAt", block.timestamp);
        vm.serializeAddress(obj, "workRegistry", address(workRegistry));
        vm.serializeAddress(obj, "licenseRegistry", address(licenseRegistry));
        vm.serializeAddress(obj, "modelRegistry", address(modelRegistry));
        string memory finalJson = vm.serializeAddress(obj, "royaltyVault", address(royaltyVault));

        string memory path = string.concat(root, "/deployments/", vm.toString(chainId), ".json");
        vm.writeJson(finalJson, path);

        console2.log("");
        console2.log("Deployed:");
        console2.log("  WorkRegistry    ", address(workRegistry));
        console2.log("  LicenseRegistry ", address(licenseRegistry));
        console2.log("  ModelRegistry   ", address(modelRegistry));
        console2.log("  RoyaltyVault    ", address(royaltyVault));
        console2.log("");
        console2.log("Saved to", path);
        console2.log(
            "Note: the admin address holds VERIFIER_ROLE / ARBITER_ROLE / DISPUTER_ROLE / AUDITOR_ROLE."
        );
        console2.log("Move them to a multisig (e.g. Safe) before using this in production.");
    }

    function _knownPaymentToken(uint256 chainId) internal pure returns (address) {
        if (chainId == 10) return 0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85; // OP Mainnet USDC
        if (chainId == 8453) return 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913; // Base USDC
        if (chainId == 42161) return 0xaf88d065e77c8cC2239327C5EDb3A432268e5831; // Arbitrum One USDC
        if (chainId == 84532) return 0x036CbD53842c5426634e7929541eC2318f3dCF7e; // Base Sepolia USDC
        return address(0);
    }
}
