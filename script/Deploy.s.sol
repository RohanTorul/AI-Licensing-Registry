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
///   PRIVATE_KEY          deployer key (required)
///   ADMIN_ADDRESS        address that receives all roles (default: deployer, must be non-zero)
///   PAYMENT_TOKEN        ERC-20 for offers/royalties (default: known USDC address for
///                        the chain; must have code). On chain 31337 you must also set
///                        ALLOW_MOCK_USDC=true to deploy a test-only MockUSDC.
///   ALLOW_MOCK_USDC      explicit opt-in to deploy MockUSDC on chain 31337
///   VERIFIER_ADDRESS     optional role handover: receives WorkRegistry VERIFIER_ROLE
///   ARBITER_ADDRESS      optional role handover: receives arbiter roles
///   DISPUTER_ADDRESS     optional role handover: receives LicenseRegistry DISPUTER_ROLE
///   AUDITOR_ADDRESS      optional role handover: receives ModelRegistry AUDITOR_ROLE
///   RENOUNCE_ADMIN       optional: after all four handover addresses are granted, deployer
///                        renounces every bootstrap role (requires all four above)
///   OVERWRITE_DEPLOYMENT optional: allow replacing an existing deployments/<chainId>.json
///
/// Role handover env vars require ADMIN_ADDRESS == deployer (the deployer must be able to
/// call grantRole). After broadcast, verify sources with `forge verify-contract`, e.g.:
///   forge verify-contract <addr> contracts/WorkRegistry.sol:WorkRegistry \
///     --chain <id> --constructor-args $(cast abi-encode "constructor(address)" $ADMIN)
/// (use `constructor(address,address)` for LicenseRegistry/ModelRegistry, `constructor(address)` for RoyaltyVault).
contract DeployScript is Script {
    struct Config {
        address admin;
        address paymentToken;
        bool mockPaymentToken;
        address verifier;
        address arbiter;
        address disputer;
        address auditor;
        bool renounceAdmin;
    }

    struct Deployments {
        address paymentToken;
        WorkRegistry workRegistry;
        LicenseRegistry licenseRegistry;
        ModelRegistry modelRegistry;
        RoyaltyVault royaltyVault;
    }

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        uint256 chainId = block.chainid;
        Config memory cfg = _loadConfig(deployer, chainId);

        string memory root = vm.projectRoot();
        string memory path = string.concat(root, "/deployments/", vm.toString(chainId), ".json");
        require(
            !vm.exists(path) || vm.envOr("OVERWRITE_DEPLOYMENT", false),
            "deployment file exists; set OVERWRITE_DEPLOYMENT=true to replace it"
        );

        console2.log("Network chainId:", chainId);
        console2.log("Deployer:      ", deployer);
        console2.log("Admin:         ", cfg.admin);
        if (!cfg.mockPaymentToken) {
            console2.log("Payment token: ", cfg.paymentToken);
        }

        // First broadcast transaction lands in the next block.
        uint256 startBlock = vm.getBlockNumber() + 1;
        Deployments memory d = _deployAndConfigure(pk, cfg);
        _writeDeployment(root, path, chainId, deployer, cfg, d, startBlock);

        console2.log("");
        console2.log("Deployed:");
        console2.log("  WorkRegistry    ", address(d.workRegistry));
        console2.log("  LicenseRegistry ", address(d.licenseRegistry));
        console2.log("  ModelRegistry   ", address(d.modelRegistry));
        console2.log("  RoyaltyVault    ", address(d.royaltyVault));
        console2.log("");
        console2.log("Saved to", path);
        console2.log("Note: the admin address holds VERIFIER_ROLE / ARBITER_ROLE / DISPUTER_ROLE / AUDITOR_ROLE.");
        console2.log("Move them to a multisig or use the handover env vars before production.");
        console2.log("Verify sources with forge verify-contract (see the script header).");
    }

    function _loadConfig(address deployer, uint256 chainId) internal view returns (Config memory cfg) {
        cfg.admin = vm.envOr("ADMIN_ADDRESS", deployer);
        require(cfg.admin != address(0), "ADMIN_ADDRESS is zero");

        cfg.paymentToken = vm.envOr("PAYMENT_TOKEN", address(0));
        if (cfg.paymentToken == address(0)) {
            cfg.paymentToken = _knownPaymentToken(chainId);
            if (cfg.paymentToken == address(0)) {
                require(
                    chainId == 31337 && vm.envOr("ALLOW_MOCK_USDC", false),
                    "set PAYMENT_TOKEN, or ALLOW_MOCK_USDC=true on chain 31337"
                );
                cfg.mockPaymentToken = true;
            }
        }
        if (!cfg.mockPaymentToken) {
            require(cfg.paymentToken.code.length > 0, "PAYMENT_TOKEN has no code");
        }

        cfg.verifier = vm.envOr("VERIFIER_ADDRESS", address(0));
        cfg.arbiter = vm.envOr("ARBITER_ADDRESS", address(0));
        cfg.disputer = vm.envOr("DISPUTER_ADDRESS", address(0));
        cfg.auditor = vm.envOr("AUDITOR_ADDRESS", address(0));
        cfg.renounceAdmin = vm.envOr("RENOUNCE_ADMIN", false);

        bool anyHandover = cfg.verifier != address(0) || cfg.arbiter != address(0) || cfg.disputer != address(0)
            || cfg.auditor != address(0);
        require(
            cfg.verifier != deployer && cfg.arbiter != deployer && cfg.disputer != deployer && cfg.auditor != deployer,
            "handover address must differ from deployer"
        );
        if (anyHandover || cfg.renounceAdmin) {
            require(cfg.admin == deployer, "role handover requires ADMIN_ADDRESS == deployer");
        }
        if (cfg.renounceAdmin) {
            require(
                cfg.verifier != address(0) && cfg.arbiter != address(0) && cfg.disputer != address(0)
                    && cfg.auditor != address(0),
                "RENOUNCE_ADMIN requires all four handover addresses"
            );
        }
    }

    function _deployAndConfigure(uint256 pk, Config memory cfg) internal returns (Deployments memory d) {
        vm.startBroadcast(pk);

        address paymentToken = cfg.paymentToken;
        if (cfg.mockPaymentToken) {
            MockUSDC mock = new MockUSDC();
            paymentToken = address(mock);
            console2.log("MockUSDC (test only):", paymentToken);
        }
        d.paymentToken = paymentToken;

        d.workRegistry = new WorkRegistry(cfg.admin);
        d.licenseRegistry = new LicenseRegistry(cfg.admin, d.workRegistry);
        d.modelRegistry = new ModelRegistry(cfg.admin, d.licenseRegistry);
        d.royaltyVault = new RoyaltyVault(IERC20(paymentToken), d.licenseRegistry);

        _grantHandoverRoles(cfg, d);
        if (cfg.renounceAdmin) {
            _renounceAllBootstrapRoles(pk, d);
        }

        vm.stopBroadcast();
    }

    function _grantHandoverRoles(Config memory cfg, Deployments memory d) internal {
        if (cfg.verifier != address(0)) {
            d.workRegistry.grantRole(d.workRegistry.VERIFIER_ROLE(), cfg.verifier);
        }
        if (cfg.arbiter != address(0)) {
            d.workRegistry.grantRole(d.workRegistry.ARBITER_ROLE(), cfg.arbiter);
            d.licenseRegistry.grantRole(d.licenseRegistry.ARBITER_ROLE(), cfg.arbiter);
        }
        if (cfg.disputer != address(0)) {
            d.licenseRegistry.grantRole(d.licenseRegistry.DISPUTER_ROLE(), cfg.disputer);
        }
        if (cfg.auditor != address(0)) {
            d.modelRegistry.grantRole(d.modelRegistry.AUDITOR_ROLE(), cfg.auditor);
        }
    }

    function _renounceAllBootstrapRoles(uint256 pk, Deployments memory d) internal {
        address deployer = vm.addr(pk);
        d.workRegistry.renounceRole(d.workRegistry.DEFAULT_ADMIN_ROLE(), deployer);
        d.workRegistry.renounceRole(d.workRegistry.VERIFIER_ROLE(), deployer);
        d.workRegistry.renounceRole(d.workRegistry.ARBITER_ROLE(), deployer);
        d.licenseRegistry.renounceRole(d.licenseRegistry.DEFAULT_ADMIN_ROLE(), deployer);
        d.licenseRegistry.renounceRole(d.licenseRegistry.DISPUTER_ROLE(), deployer);
        d.licenseRegistry.renounceRole(d.licenseRegistry.ARBITER_ROLE(), deployer);
        d.modelRegistry.renounceRole(d.modelRegistry.DEFAULT_ADMIN_ROLE(), deployer);
        d.modelRegistry.renounceRole(d.modelRegistry.AUDITOR_ROLE(), deployer);
    }

    function _writeDeployment(
        string memory root,
        string memory path,
        uint256 chainId,
        address deployer,
        Config memory cfg,
        Deployments memory d,
        uint256 startBlock
    ) internal {
        vm.createDir(string.concat(root, "/deployments"), true);
        string memory obj = "deployment";
        vm.serializeUint(obj, "chainId", chainId);
        vm.serializeAddress(obj, "deployer", deployer);
        vm.serializeAddress(obj, "admin", cfg.admin);
        vm.serializeAddress(obj, "paymentToken", d.paymentToken);
        vm.serializeBool(obj, "mockPaymentToken", cfg.mockPaymentToken);
        vm.serializeUint(obj, "startBlock", startBlock);
        vm.serializeUint(obj, "deployedAt", vm.getBlockTimestamp());
        vm.serializeAddress(obj, "workRegistry", address(d.workRegistry));
        vm.serializeAddress(obj, "licenseRegistry", address(d.licenseRegistry));
        vm.serializeAddress(obj, "modelRegistry", address(d.modelRegistry));
        string memory finalJson = vm.serializeAddress(obj, "royaltyVault", address(d.royaltyVault));
        vm.writeJson(finalJson, path);
    }

    function _knownPaymentToken(uint256 chainId) internal pure returns (address) {
        if (chainId == 10) return 0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85; // OP Mainnet USDC
        if (chainId == 8453) return 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913; // Base USDC
        if (chainId == 42161) return 0xaf88d065e77c8cC2239327C5EDb3A432268e5831; // Arbitrum One USDC
        if (chainId == 84532) return 0x036CbD53842c5426634e7929541eC2318f3dCF7e; // Base Sepolia USDC
        return address(0);
    }
}
