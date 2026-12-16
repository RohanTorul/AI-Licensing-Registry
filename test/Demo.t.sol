// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {console2} from "forge-std/console2.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {Types} from "../contracts/Types.sol";

/// End-to-end walk-through of the whole protocol, printed as an annotated trace.
/// Run: forge test --match-test test_EndToEndDemo -vv
contract DemoTest is RegistryTestBase {
    uint256 internal constant UPFRONT = 750e6; // 750 mUSDC
    uint256 internal constant USAGE = 800e6; // 800 mUSDC

    uint64 internal demoNow;
    bytes32 internal deedHash;
    bytes32 internal scopeHash;

    function test_EndToEndDemo() public {
        _stepDeploy();
        uint256 workId = _step1Claim();
        _step2Verify(workId);
        // advance one month so the demo can settle a full metered period in arrears
        vm.warp(_nowTs() + 30 days);
        uint256 offerId = _step3Offer(workId);
        uint256 tokenId = _step4Accept(offerId);
        uint256 manifestId = _step5Manifest(tokenId);
        _step6Attest(manifestId);
        _step7Pay(tokenId);
        _step8WithdrawAndSummarize(workId, tokenId, manifestId);
    }

    function _stepDeploy() internal view {
        console2.log("============================================================");
        console2.log("OPEN AI LICENSING REGISTRY - end-to-end demo");
        console2.log("============================================================");
        console2.log("");
        console2.log("[deploy]");
        console2.log("  WorkRegistry   ", address(workRegistry));
        console2.log("  LicenseRegistry", address(licenseRegistry));
        console2.log("  ModelRegistry  ", address(modelRegistry));
        console2.log("  RoyaltyVault   ", address(vault));
        console2.log("  payment token  ", address(usdc), "MockUSDC, test only");
    }

    function _step1Claim() internal returns (uint256 workId) {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("voice-sample-set:aria-v1"), "ipfs://bafy.../aria-metadata.json");
        workId = workRegistry.totalClaims();
        console2.log("");
        console2.log("[1] artist claims work #", workId, "(soulbound Work NFT, status Claimed)");
    }

    function _step2Verify(uint256 workId) internal {
        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256("attestation:aria-authorship-2026"));
        console2.log("[2] verifier attests authorship -> work is now licensable");
    }

    function _step3Offer(uint256 workId) internal returns (uint256 offerId) {
        demoNow = _nowTs();
        deedHash = keccak256(
            "VOICE REPLICATION LICENSE DEED v1 - full legal text is stored off-chain; only its hash is on-chain."
        );
        scopeHash =
            keccak256("scope:voice_replication,audio_generation,tts,character_ai,US,EU,metered:character,0.0004USDC");

        LicenseRegistry.OfferParams memory o = _offerParams();
        o.token = address(usdc);
        o.workId = workId;
        o.deedHash = deedHash;
        o.scopeHash = scopeHash;
        o.licenseValidFrom = demoNow - 30 days; // covers the first metered period
        o.licenseValidTo = demoNow + 365 days;
        o.offerExpiresAt = demoNow + 30 days;
        o.price = UPFRONT;
        o.beneficiary = other; // e.g. the artist's collective treasury

        vm.prank(artist);
        licenseRegistry.createOffer(o);
        offerId = licenseRegistry.totalOffers();

        console2.log("");
        console2.log("[3] artist publishes offer #", offerId);
        console2.log("    deedHash  ", vm.toString(deedHash), "(legal text lives off-chain)");
        console2.log("    scopeHash ", vm.toString(scopeHash), "(machine-readable terms)");
        console2.log("    price      750 USDC upfront, 1-year term, beneficiary=collective");
    }

    function _step4Accept(uint256 offerId) internal returns (uint256 tokenId) {
        usdc.mint(lab, UPFRONT);
        _approveUsdc(lab, address(licenseRegistry), UPFRONT);
        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        tokenId = licenseRegistry.totalGrants();
        Types.Grant memory g = licenseRegistry.grantOf(tokenId);

        console2.log("");
        console2.log("[4] lab accepts offer -> grant token #", tokenId);
        console2.log("    holder     ", licenseRegistry.ownerOf(tokenId), "(lab)");
        console2.log("    grantor    ", g.grantor);
        console2.log("    beneficiary", g.beneficiary, "(collective)");
        console2.log("    locked     ", licenseRegistry.locked(tokenId), "(soulbound: not transferable)");
        console2.log("    paid       ", usdc.balanceOf(other) / 1e6, "USDC straight to beneficiary");
    }

    function _step5Manifest(uint256 tokenId) internal returns (uint256 manifestId) {
        bytes32 manifestHash = keccak256(abi.encode("acme-voice-3", "1.0.0", lab, address(licenseRegistry), tokenId));
        vm.prank(lab);
        modelRegistry.publish(manifestHash, "ipfs://bafy.../acme-voice-3.manifest.json");

        manifestId = modelRegistry.totalManifests();
        uint256[] memory ids = new uint256[](1);
        ids[0] = tokenId;
        vm.prank(lab);
        modelRegistry.declareLicenses(manifestId, ids);

        console2.log("");
        console2.log("[5] lab publishes model manifest #", manifestId);
        console2.log("    manifestHash", vm.toString(manifestHash));
        console2.log("    declares use of license token #", tokenId);
    }

    function _step6Attest(uint256 manifestId) internal {
        bytes32 coverageUid = keccak256("attestation:license-coverage:acme-voice-3");
        vm.prank(auditor);
        modelRegistry.attestCoverage(manifestId, coverageUid);

        console2.log("");
        console2.log("[6] auditor attests coverage for manifest #", manifestId);
        console2.log("    coverageUid", vm.toString(coverageUid));
    }

    function _step7Pay(uint256 tokenId) internal {
        usdc.mint(lab, USAGE);
        _approveUsdc(lab, address(vault), USAGE);
        bytes32 reportHash = keccak256("report:acme-voice-3:2,000,000 characters:800 USDC");
        vm.prank(lab);
        vault.payLicense(tokenId, USAGE, demoNow - 30 days, demoNow, 2_000_000, reportHash);

        console2.log("");
        console2.log("[7] lab pays metered usage: 2,000,000 characters -> 800 USDC");
        console2.log("    reportHash", vm.toString(reportHash));
    }

    function _step8WithdrawAndSummarize(uint256 workId, uint256 tokenId, uint256 manifestId) internal {
        vm.prank(other);
        vault.withdraw();

        console2.log("");
        console2.log("[8] collective withdraws; 100% of usage payment received, no protocol fee");
        console2.log("    beneficiary balance:", usdc.balanceOf(other) / 1e6, "USDC");

        // invariants
        assertTrue(workRegistry.isLicensable(workId));
        assertTrue(licenseRegistry.isActive(tokenId));
        assertTrue(licenseRegistry.locked(tokenId));
        assertEq(licenseRegistry.ownerOf(tokenId), lab);
        assertEq(licenseRegistry.grantOf(tokenId).beneficiary, other);
        assertEq(usdc.balanceOf(other), UPFRONT + USAGE);
        assertEq(
            modelRegistry.getManifest(manifestId).coverageUid, keccak256("attestation:license-coverage:acme-voice-3")
        );
        assertEq(vault.totalPaid(tokenId), USAGE);
        assertEq(vault.totalUnits(tokenId), 2_000_000);

        console2.log("");
        console2.log("============================================================");
        console2.log("STATE SUMMARY");
        console2.log("============================================================");
        console2.log("  work #1            status Verified, licensable");
        console2.log("  grant #1           active, soulbound, holder = lab");
        console2.log("  manifest #1        coverage attestation anchored");
        console2.log("  vault totals       paid 800 USDC, 2,000,000 characters");
        console2.log("");
        console2.log("Anyone can verify, without trusting any website:");
        console2.log("  - the grant terms (deedHash / scopeHash) and current holder;");
        console2.log("  - the full transfer / revoke / dispute history (events);");
        console2.log("  - that the lab's manifest declares this license;");
        console2.log("  - that an auditor attested coverage for that manifest.");
    }
}
