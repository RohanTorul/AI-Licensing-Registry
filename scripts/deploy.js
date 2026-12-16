// Deploy the full registry set to any EVM network.
//
//   npx hardhat run scripts/deploy.js --network baseSepolia
//   npx hardhat run scripts/deploy.js --network localhost
//
// Env:
//   ADMIN_ADDRESS    address that receives all roles (default: deployer)
//   PAYMENT_TOKEN    ERC-20 used for offers and royalties (default: known USDC
//                    address for the chain, or a fresh MockUSDC on 31337)
//
// The deployment is written to deployments/<chainId>.json.
const fs = require("fs");
const path = require("path");
const { ethers, network } = require("hardhat");

// Canonical USDC addresses. Override with PAYMENT_TOKEN if you use another token.
const KNOWN_PAYMENT_TOKENS = {
  10: "0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85", // OP Mainnet USDC
  8453: "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913", // Base USDC
  42161: "0xaf88d065e77c8cC2239327C5EDb3A432268e5831", // Arbitrum One USDC
  84532: "0x036CbD53842c5426634e7929541eC2318f3dCF7e", // Base Sepolia USDC
};

async function main() {
  const [deployer] = await ethers.getSigners();
  const chainId = Number((await ethers.provider.getNetwork()).chainId);
  const admin = process.env.ADMIN_ADDRESS || deployer.address;

  let paymentToken = process.env.PAYMENT_TOKEN || KNOWN_PAYMENT_TOKENS[chainId];
  let mockPaymentToken = false;

  if (!paymentToken) {
    if (chainId === 31337) {
      const mock = await (await ethers.getContractFactory("MockUSDC")).deploy();
      await mock.waitForDeployment();
      paymentToken = await mock.getAddress();
      mockPaymentToken = true;
      console.log("MockUSDC (test only):", paymentToken);
    } else {
      throw new Error(
        `No known payment token for chain ${chainId}. ` +
          "Set PAYMENT_TOKEN=<erc20 address> or deploy a MockUSDC yourself."
      );
    }
  }

  console.log(`Network: ${network.name} (chainId ${chainId})`);
  console.log(`Deployer: ${deployer.address}`);
  console.log(`Admin:    ${admin}`);
  console.log(`Payment:  ${paymentToken}${mockPaymentToken ? " (mock)" : ""}`);

  const startBlock = await ethers.provider.getBlockNumber();

  const workRegistry = await (
    await ethers.getContractFactory("WorkRegistry")
  ).deploy(admin);
  await workRegistry.waitForDeployment();

  const licenseRegistry = await (
    await ethers.getContractFactory("LicenseRegistry")
  ).deploy(admin, await workRegistry.getAddress());
  await licenseRegistry.waitForDeployment();

  const modelRegistry = await (
    await ethers.getContractFactory("ModelRegistry")
  ).deploy(admin, await licenseRegistry.getAddress());
  await modelRegistry.waitForDeployment();

  const royaltyVault = await (
    await ethers.getContractFactory("RoyaltyVault")
  ).deploy(paymentToken, await licenseRegistry.getAddress());
  await royaltyVault.waitForDeployment();

  const deployment = {
    chainId,
    network: network.name,
    deployer: deployer.address,
    admin,
    paymentToken,
    mockPaymentToken,
    startBlock,
    deployedAt: new Date().toISOString(),
    contracts: {
      WorkRegistry: await workRegistry.getAddress(),
      LicenseRegistry: await licenseRegistry.getAddress(),
      ModelRegistry: await modelRegistry.getAddress(),
      RoyaltyVault: await royaltyVault.getAddress(),
    },
  };

  const dir = path.join(__dirname, "..", "deployments");
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `${chainId}.json`);
  fs.writeFileSync(file, JSON.stringify(deployment, null, 2) + "\n");

  console.log("\nDeployed:");
  for (const [name, address] of Object.entries(deployment.contracts)) {
    console.log(`  ${name.padEnd(16)} ${address}`);
  }
  console.log(`\nSaved to ${path.relative(process.cwd(), file)}`);
  console.log(
    "\nNote: the admin address holds VERIFIER_ROLE / ARBITER_ROLE / DISPUTER_ROLE / " +
      "AUDITOR_ROLE. Move them to a multisig (e.g. Safe) before using this in production."
  );
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
