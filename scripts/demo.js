// End-to-end demo of the whole protocol, in one in-process Hardhat network.
//
//   npx hardhat run scripts/demo.js
//
// No node, no wallet, no keys needed. Every step is a real transaction.
const { ethers } = require("hardhat");
const enc = require("../lib/encoding");

const usd = (n) => ethers.parseUnits(String(n), 6);
const short = (h) => `${h.slice(0, 10)}…${h.slice(-6)}`;

async function main() {
  const [deployer, artist, verifier, arbiter, lab, auditor, collective] =
    await ethers.getSigners();

  console.log("=".repeat(72));
  console.log("OPEN AI LICENSING REGISTRY — end-to-end demo");
  console.log("=".repeat(72));

  // --- deploy -----------------------------------------------------------------
  const usdc = await (await ethers.getContractFactory("MockUSDC")).deploy();
  const usdcAddr = await usdc.getAddress();
  const workRegistry = await (
    await ethers.getContractFactory("WorkRegistry")
  ).deploy(deployer.address);
  const licenseRegistry = await (
    await ethers.getContractFactory("LicenseRegistry")
  ).deploy(deployer.address, await workRegistry.getAddress());
  const modelRegistry = await (
    await ethers.getContractFactory("ModelRegistry")
  ).deploy(deployer.address, await licenseRegistry.getAddress());
  const vault = await (
    await ethers.getContractFactory("RoyaltyVault")
  ).deploy(usdcAddr, await licenseRegistry.getAddress());

  // roles: distinct keys so the separation of duties is visible
  await workRegistry.grantRole(await workRegistry.VERIFIER_ROLE(), verifier.address);
  await workRegistry.grantRole(await workRegistry.ARBITER_ROLE(), arbiter.address);
  await licenseRegistry.grantRole(await licenseRegistry.DISPUTER_ROLE(), verifier.address);
  await licenseRegistry.grantRole(await licenseRegistry.ARBITER_ROLE(), arbiter.address);
  await modelRegistry.grantRole(await modelRegistry.AUDITOR_ROLE(), auditor.address);

  console.log("\n[deploy]");
  console.log("  WorkRegistry    ", await workRegistry.getAddress());
  console.log("  LicenseRegistry ", await licenseRegistry.getAddress());
  console.log("  ModelRegistry   ", await modelRegistry.getAddress());
  console.log("  RoyaltyVault    ", await vault.getAddress());
  console.log("  payment token   ", usdcAddr, "(MockUSDC, test only)");

  // --- 1. artist claims a work -------------------------------------------------
  const assetHash = enc.hashUtf8("voice-sample-set:aria-v1");
  await (
    await workRegistry
      .connect(artist)
      .claimWork(assetHash, "ipfs://bafy.../aria-metadata.json")
  ).wait();
  const workId = await workRegistry.totalClaims();
  console.log(`\n[1] artist claims work #${workId}  (soulbound Work NFT, status Claimed)`);

  // --- 2. verifier attests authorship ------------------------------------------
  await (
    await workRegistry
      .connect(verifier)
      .verifyWork(workId, enc.hashUtf8("attestation:aria-authorship-2026"))
  ).wait();
  console.log(`[2] verifier attests authorship -> work #${workId} is now licensable`);

  // --- 3. artist publishes a standing offer ------------------------------------
  const now = (await ethers.provider.getBlock("latest")).timestamp;
  const deedText =
    "VOICE REPLICATION LICENSE DEED v1 — full legal text is stored off-chain; only its hash is on-chain.";
  const scope = {
    uses: ["voice_replication", "audio_generation"],
    models: { class: ["tts", "character_ai"] },
    territory: ["US", "EU"],
    sublicensing: false,
    attributionRequired: true,
    meteringUnit: "character",
    ratePerUnit: { currency: "USDC", amount: "0.0004" },
    auditRights: { noticeDays: 5, frequencyPerYear: 1 },
  };
  const deedHash = enc.deedHash(deedText);
  const scopeHash = enc.scopeHash(scope);
  const upfront = usd(750);

  await (
    await licenseRegistry.connect(artist).createOffer({
      token: usdcAddr,
      workId,
      worksRoot: ethers.ZeroHash,
      deedHash,
      scopeHash,
      licenseValidFrom: now,
      licenseValidTo: now + 365 * 86400,
      offerExpiresAt: now + 30 * 86400,
      price: upfront,
      transferable: false,
      exclusive: false,
      beneficiary: collective.address, // e.g. the artist's collective treasury
    })
  ).wait();
  const offerId = await licenseRegistry.totalOffers();
  console.log(`\n[3] artist publishes offer #${offerId}`);
  console.log(`    deedHash  ${short(deedHash)}   (legal text lives off-chain)`);
  console.log(`    scopeHash ${short(scopeHash)}  (machine-readable terms)`);
  console.log(`    price     ${ethers.formatUnits(upfront, 6)} USDC upfront, 1-year term`);

  // --- 4. lab accepts the offer by paying --------------------------------------
  await (await usdc.mint(lab.address, upfront)).wait();
  await (await usdc.connect(lab).approve(await licenseRegistry.getAddress(), upfront)).wait();
  await (await licenseRegistry.connect(lab).acceptOffer(offerId)).wait();
  const licenseTokenId = await licenseRegistry.totalGrants();
  const grant = await licenseRegistry.grantOf(licenseTokenId);
  console.log(`\n[4] lab accepts offer #${offerId} -> grant token #${licenseTokenId}`);
  console.log(`    holder      ${await licenseRegistry.ownerOf(licenseTokenId)}  (lab)`);
  console.log(`    grantor     ${grant.grantor}`);
  console.log(`    beneficiary ${grant.beneficiary}  (collective)`);
  console.log(`    locked      ${await licenseRegistry.locked(licenseTokenId)}  (soulbound: not transferable)`);
  console.log(`    paid        ${ethers.formatUnits(await usdc.balanceOf(collective.address), 6)} USDC straight to beneficiary`);

  // --- 5. lab publishes its model manifest and declares the license ------------
  const manifest = {
    modelId: "acme-voice-3",
    version: "1.0.0",
    operator: lab.address,
    dataset: { summaryHash: enc.hashUtf8("dataset-summary:acme-voice-3") },
    licenses: [
      {
        chainId: 31337,
        contract: await licenseRegistry.getAddress(),
        tokenId: licenseTokenId.toString(),
      },
    ],
    metering: { unit: "character", reporter: lab.address },
  };
  const manifestHash = enc.manifestHash(manifest);
  await (
    await modelRegistry
      .connect(lab)
      .publish(manifestHash, "ipfs://bafy.../acme-voice-3.manifest.json")
  ).wait();
  const manifestId = await modelRegistry.totalManifests();
  await (
    await modelRegistry.connect(lab).declareLicenses(manifestId, [licenseTokenId])
  ).wait();
  console.log(`\n[5] lab publishes model manifest #${manifestId}`);
  console.log(`    manifestHash ${short(manifestHash)}`);
  console.log(`    depicts use of license token #${licenseTokenId}`);

  // --- 6. auditor attests license coverage -------------------------------------
  const coverageUid = enc.hashUtf8("attestation:license-coverage:acme-voice-3");
  await (
    await modelRegistry.connect(auditor).attestCoverage(manifestId, coverageUid)
  ).wait();
  console.log(`\n[6] auditor attests coverage for manifest #${manifestId}  (${short(coverageUid)})`);

  // --- 7. lab pays metered usage ------------------------------------------------
  const usageAmount = usd(800);
  const report = {
    licenseTokenId: licenseTokenId.toString(),
    periodStart: now - 30 * 86400,
    periodEnd: now,
    units: 2_000_000,
    amount: "800",
  };
  const reportHash = enc.reportHash(report);
  await (await usdc.mint(lab.address, usageAmount)).wait();
  await (await usdc.connect(lab).approve(await vault.getAddress(), usageAmount)).wait();
  await (
    await vault
      .connect(lab)
      .payLicense(licenseTokenId, usageAmount, now - 30 * 86400, now, 2_000_000, reportHash)
  ).wait();
  console.log(`\n[7] lab pays metered usage: 2,000,000 characters -> 800 USDC`);
  console.log(`    reportHash ${short(reportHash)}`);

  // --- 8. beneficiary withdraws -------------------------------------------------
  await (await vault.connect(collective).withdraw()).wait();
  console.log(`\n[8] collective withdraws; 100% of usage payment received, no protocol fee`);
  console.log(`    beneficiary balance: ${ethers.formatUnits(await usdc.balanceOf(collective.address), 6)} USDC`);

  // --- summary ------------------------------------------------------------------
  console.log("\n" + "=".repeat(72));
  console.log("STATE SUMMARY");
  console.log("=".repeat(72));
  console.log(`  work #${workId}            status=${(await workRegistry.getWork(workId)).status} (Verified)`);
  console.log(`  grant #${licenseTokenId}           active=${await licenseRegistry.isActive(licenseTokenId)}`);
  console.log(`  manifest #${manifestId}        coverage attestation anchored`);
  console.log(`  vault totals        paid=${ethers.formatUnits(await vault.totalPaid(licenseTokenId), 6)} USDC, units=${await vault.totalUnits(licenseTokenId)}`);
  console.log(`
Anyone can now verify, without trusting any website:
  - the grant terms (deedHash / scopeHash) and current holder;
  - the complete transfer / revoke / dispute history (events);
  - that the lab's manifest declares this license;
  - that an auditor attested coverage for that manifest.`);
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
