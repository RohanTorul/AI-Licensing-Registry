// Read-only CLI to inspect a deployment.
//
//   node scripts/verify.js <chainId> work     <workId>
//   node scripts/verify.js <chainId> grant    <tokenId>
//   node scripts/verify.js <chainId> offer    <offerId>
//   node scripts/verify.js <chainId> manifest <manifestId>
//
// Reads deployments/<chainId>.json. Set RPC_URL for the chain you are querying
// (defaults to http://127.0.0.1:8545 on chain 31337).
const fs = require("fs");
const path = require("path");
const { ethers } = require("ethers");

const WORK_STATUS = ["None", "Claimed", "Verified", "Disputed", "Voided"];
const GRANT_STATUS = ["None", "Active", "Revoked", "Disputed", "Voided", "Superseded"];
const OFFER_STATUS = ["None", "Open", "Accepted", "Cancelled"];

const WORK_ABI = [
  "function getWork(uint256) view returns (tuple(address claimant, bytes32 contentHash, string metadataURI, bytes32 verificationUid, uint8 status, uint64 claimedAt))",
];

const LICENSE_ABI = [
  "function grantOf(uint256) view returns (tuple(uint256 workId, bytes32 worksRoot, address grantor, address beneficiary, bytes32 deedHash, bytes32 scopeHash, uint64 validFrom, uint64 validTo, uint64 mintedAt, uint64 revokedAt, bool transferable, bool exclusive, uint8 status))",
  "function isActive(uint256) view returns (bool)",
  "function exists(uint256) view returns (bool)",
  "function ownerOf(uint256) view returns (address)",
  "function leafFor(uint256) pure returns (bytes32)",
  "function offerOf(uint256) view returns (tuple(address grantor, address beneficiary, address token, uint256 workId, bytes32 worksRoot, bytes32 deedHash, bytes32 scopeHash, uint64 licenseValidFrom, uint64 licenseValidTo, uint64 offerExpiresAt, uint256 price, bool transferable, bool exclusive, uint8 status, address acceptedBy, uint256 acceptedGrantTokenId))",
];

const MODEL_ABI = [
  "function getManifest(uint256) view returns (tuple(address operator, bytes32 manifestHash, string manifestURI, bytes32 coverageUid, uint64 publishedAt, bool active))",
  "function linkedLicenses(uint256) view returns (uint256[])",
];

function usage() {
  console.error(
    "Usage: node scripts/verify.js <chainId> <work|grant|offer|manifest> <id>"
  );
  process.exit(1);
}

function line(label, value) {
  console.log(`  ${label.padEnd(16)} ${value}`);
}

async function main() {
  const [chainIdArg, kind, idArg] = process.argv.slice(2);
  if (!chainIdArg || !kind || idArg === undefined) usage();

  const chainId = Number(chainIdArg);
  const id = BigInt(idArg);
  const depPath = path.join(__dirname, "..", "deployments", `${chainId}.json`);
  if (!fs.existsSync(depPath)) {
    throw new Error(`No deployment file at ${depPath}. Run scripts/deploy.js first.`);
  }
  const dep = JSON.parse(fs.readFileSync(depPath, "utf8"));
  const rpc =
    process.env.RPC_URL || (chainId === 31337 ? "http://127.0.0.1:8545" : null);
  if (!rpc) throw new Error("Set RPC_URL to an RPC endpoint for this chain.");

  const provider = new ethers.JsonRpcProvider(rpc, chainId);
  const work = new ethers.Contract(dep.contracts.WorkRegistry, WORK_ABI, provider);
  const license = new ethers.Contract(
    dep.contracts.LicenseRegistry,
    LICENSE_ABI,
    provider
  );
  const model = new ethers.Contract(dep.contracts.ModelRegistry, MODEL_ABI, provider);

  console.log(`chain ${chainId} · ${kind} #${id}`);

  if (kind === "work") {
    const w = await work.getWork(id);
    line("claimant", w.claimant);
    line("status", `${WORK_STATUS[Number(w.status)]} (${w.status})`);
    line("contentHash", w.contentHash);
    line("metadataURI", w.metadataURI);
    line("attestationUid", w.verificationUid);
    line("claimedAt", new Date(Number(w.claimedAt) * 1000).toISOString());
  } else if (kind === "grant") {
    const g = await license.grantOf(id);
    if (Number(g.status) === 0) throw new Error(`grant #${id} does not exist`);
    const holder = (await license.exists(id)) ? await license.ownerOf(id) : "(none)";
    line("status", `${GRANT_STATUS[Number(g.status)]} (${g.status})`);
    line("holder", holder);
    line("grantor", g.grantor);
    line("beneficiary", g.beneficiary);
    line("active", await license.isActive(id));
    line("transferable", g.transferable);
    line("exclusive", g.exclusive);
    line("workId", g.workId);
    line("worksRoot", g.worksRoot);
    line("deedHash", g.deedHash);
    line("scopeHash", g.scopeHash);
    line("validFrom", g.validFrom);
    line("validTo", Number(g.validTo) === 0 ? "(perpetual)" : g.validTo);
    line("mintedAt", g.mintedAt);
    line("revokedAt", Number(g.revokedAt) === 0 ? "(never)" : g.revokedAt);
  } else if (kind === "offer") {
    const o = await license.offerOf(id);
    if (Number(o.status) === 0) throw new Error(`offer #${id} does not exist`);
    line("status", `${OFFER_STATUS[Number(o.status)]} (${o.status})`);
    line("grantor", o.grantor);
    line("beneficiary", o.beneficiary);
    line("price", `${o.price} (token ${o.token})`);
    line("workId", o.workId);
    line("worksRoot", o.worksRoot);
    line("deedHash", o.deedHash);
    line("scopeHash", o.scopeHash);
    line("offerExpiresAt", o.offerExpiresAt);
    line("acceptedBy", o.acceptedBy);
    line("grantTokenId", o.acceptedGrantTokenId);
  } else if (kind === "manifest") {
    const m = await model.getManifest(id);
    line("operator", m.operator);
    line("manifestHash", m.manifestHash);
    line("manifestURI", m.manifestURI);
    line("publishedAt", new Date(Number(m.publishedAt) * 1000).toISOString());
    line("active", m.active);
    line(
      "coverageUid",
      m.coverageUid === ethers.ZeroHash ? "(none)" : m.coverageUid
    );
    const tokens = await model.linkedLicenses(id);
    console.log(`  linked licenses (${tokens.length}):`);
    for (const t of tokens) {
      const g = await license.grantOf(t);
      const status = GRANT_STATUS[Number(g.status)];
      const active = await license.isActive(t);
      const holder = (await license.exists(t)) ? await license.ownerOf(t) : "(none)";
      console.log(
        `    #${t}  ${status}${active ? " (active)" : ""}  holder=${holder}  workId=${g.workId}`
      );
    }
  } else {
    usage();
  }
}

main().catch((err) => {
  console.error(err.message || err);
  process.exitCode = 1;
});
