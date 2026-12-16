// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {Vm} from "forge-std/Vm.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {Types} from "../contracts/Types.sol";

/// @dev Malicious claimant contract that tries to re-enter claimWork from the mint callback.
contract ClaimReenterer {
    WorkRegistry internal immutable workRegistry;
    bool public reentrySucceeded;
    uint256 public reentryAttempts;

    constructor(WorkRegistry workRegistry_) {
        workRegistry = workRegistry_;
    }

    function claim(bytes32 contentHash, string calldata uri) external {
        workRegistry.claimWork(contentHash, uri);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        reentryAttempts += 1;
        try workRegistry.claimWork(keccak256("inner-claim"), "ipfs://inner") returns (uint256) {
            reentrySucceeded = true;
        } catch {}
        return this.onERC721Received.selector;
    }
}

contract WorkRegistryTest is RegistryTestBase {
    function test_claimsWorkAndIsNotLicensableUntilVerified() public {
        vm.expectEmit(true, true, false, true, address(workRegistry));
        emit WorkClaimed(1, artist, keccak256("w1"), "ipfs://w1");

        vm.prank(artist);
        workRegistry.claimWork(keccak256("w1"), "ipfs://w1");
        uint256 workId = workRegistry.totalClaims();

        assertEq(workId, 1);
        assertEq(workRegistry.claimantOf(workId), artist);
        assertEq(workRegistry.ownerOf(workId), artist);
        assertFalse(workRegistry.isLicensable(workId));

        vm.expectEmit(true, false, false, true, address(workRegistry));
        emit WorkVerified(workId, keccak256("att"));
        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256("att"));

        assertTrue(workRegistry.isLicensable(workId));
        Types.Work memory w = workRegistry.getWork(workId);
        assertEq(uint256(w.status), uint256(Types.WorkStatus.Verified));
    }

    function test_workTokenIsSoulbound() public {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w1"), "ipfs://w1");
        uint256 workId = workRegistry.totalClaims();

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.WorkNotTransferable.selector, workId));
        workRegistry.transferFrom(artist, other, workId);
    }

    function test_disputeAdjudicateVoidAndReinstate() public {
        uint256 workId = _registerVerifiedWork();

        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        assertFalse(workRegistry.isLicensable(workId));

        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        assertEq(uint256(workRegistry.getWork(workId).status), uint256(Types.WorkStatus.Voided));
        assertFalse(workRegistry.isLicensable(workId));

        // A fresh claim can be verified, disputed and reinstated.
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w2"), "ipfs://w2");
        uint256 workId2 = workRegistry.totalClaims();
        vm.prank(verifier);
        workRegistry.verifyWork(workId2, keccak256("att2"));
        vm.prank(verifier);
        workRegistry.disputeWork(workId2);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId2, false);
        assertTrue(workRegistry.isLicensable(workId2));
    }

    function test_onlyVerifierVerifies_onlyArbiterAdjudicates() public {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w1"), "ipfs://w1");
        uint256 workId = workRegistry.totalClaims();

        bytes32 verifierRole = workRegistry.VERIFIER_ROLE();
        vm.prank(other);
        _expectUnauthorized(other, verifierRole);
        workRegistry.verifyWork(workId, keccak256("att"));

        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256("att"));
        vm.prank(verifier);
        workRegistry.disputeWork(workId);

        bytes32 arbiterRole = workRegistry.ARBITER_ROLE();
        vm.prank(other);
        _expectUnauthorized(other, arbiterRole);
        workRegistry.adjudicate(workId, true);
    }

    // ------------------------------------------------------------------
    // M8: unknown work views revert instead of silently returning defaults
    // ------------------------------------------------------------------

    function test_unknownWorkViewsRevert() public {
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWork.selector, 0));
        workRegistry.claimantOf(0);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWork.selector, 0));
        workRegistry.isLicensable(0);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWork.selector, 999));
        workRegistry.claimantOf(999);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWork.selector, 999));
        workRegistry.isLicensable(999);

        assertFalse(workRegistry.exists(0));
        assertFalse(workRegistry.exists(999));
    }

    // ------------------------------------------------------------------
    // C5: a verifier cannot silently overturn an arbiter dispute
    // ------------------------------------------------------------------

    function test_verifierCannotOverturnDispute() public {
        uint256 workId = _registerVerifiedWork();
        bytes32 originalUid = workRegistry.getWork(workId).verificationUid;

        vm.prank(verifier);
        workRegistry.disputeWork(workId);

        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Disputed)
        );
        workRegistry.verifyWork(workId, keccak256("new-att"));

        // still disputed and the original attestation is untouched
        assertEq(uint256(workRegistry.getWork(workId).status), uint256(Types.WorkStatus.Disputed));
        assertEq(workRegistry.getWork(workId).verificationUid, originalUid);
        assertFalse(workRegistry.isLicensable(workId));

        // only the arbiter can reinstate it
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, false);
        assertTrue(workRegistry.isLicensable(workId));
    }

    // ------------------------------------------------------------------
    // L3: metadata can only be edited while the claim is Claimed
    // ------------------------------------------------------------------

    function test_updateMetadataOnlyWhileClaimed() public {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w-meta"), "ipfs://initial");
        uint256 workId = workRegistry.totalClaims();

        // claimant can update while Claimed
        vm.prank(artist);
        workRegistry.updateMetadata(workId, "ipfs://updated");
        assertEq(workRegistry.getWork(workId).metadataURI, "ipfs://updated");

        // non-claimant cannot
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.NotClaimant.selector, workId, other));
        workRegistry.updateMetadata(workId, "ipfs://hacked");

        // frozen once Verified
        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256("att"));
        vm.prank(artist);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Verified)
        );
        workRegistry.updateMetadata(workId, "ipfs://after-verify");

        // frozen once Disputed
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(artist);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Disputed)
        );
        workRegistry.updateMetadata(workId, "ipfs://during-dispute");

        // frozen once Voided
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.prank(artist);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Voided)
        );
        workRegistry.updateMetadata(workId, "ipfs://voided");

        assertEq(workRegistry.getWork(workId).metadataURI, "ipfs://updated");
    }

    // ------------------------------------------------------------------
    // S5: claimWork is nonReentrant; reentrant claimant cannot interleave logs
    // ------------------------------------------------------------------

    function test_claimWorkRejectsReentrantClaim() public {
        ClaimReenterer reenterer = new ClaimReenterer(workRegistry);

        vm.recordLogs();
        reenterer.claim(keccak256("outer-claim"), "ipfs://outer");
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertFalse(reenterer.reentrySucceeded());
        assertEq(reenterer.reentryAttempts(), 1);
        assertEq(workRegistry.totalClaims(), 1);
        // exactly one mint: Transfer then WorkClaimed, no interleaved inner logs
        assertEq(logs.length, 2);
        assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"));
        assertEq(logs[1].topics[0], keccak256("WorkClaimed(uint256,address,bytes32,string)"));
    }

    // ------------------------------------------------------------------
    // R8: ERC-721 Transfer mint log precedes WorkClaimed
    // ------------------------------------------------------------------

    function test_claimWorkEmitsTransferBeforeWorkClaimed() public {
        vm.recordLogs();
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w-order"), "ipfs://order");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2);
        assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"));
        assertEq(logs[1].topics[0], keccak256("WorkClaimed(uint256,address,bytes32,string)"));
    }

    // ------------------------------------------------------------------
    // R4: a Verified claim/root's attestation UID can be rotated by the verifier
    // ------------------------------------------------------------------

    function test_verifierCanRotateAttestationUid() public {
        uint256 workId = _registerVerifiedWork();
        bytes32 oldUid = workRegistry.getWork(workId).verificationUid;
        uint64 verifiedAt = workRegistry.getWork(workId).verifiedAt;
        bytes32 newUid = keccak256("rotated-att");

        bytes32 verifierRole = workRegistry.VERIFIER_ROLE();
        vm.prank(other);
        _expectUnauthorized(other, verifierRole);
        workRegistry.updateWorkAttestation(workId, newUid);

        vm.prank(verifier);
        vm.expectRevert(WorkRegistry.ZeroHash.selector);
        workRegistry.updateWorkAttestation(workId, bytes32(0));

        vm.prank(verifier);
        workRegistry.updateWorkAttestation(workId, newUid);
        assertEq(workRegistry.getWork(workId).verificationUid, newUid);
        assertTrue(workRegistry.getWork(workId).verificationUid != oldUid);
        assertEq(uint256(workRegistry.getWork(workId).status), uint256(Types.WorkStatus.Verified));
        assertEq(workRegistry.getWork(workId).verifiedAt, verifiedAt);
        assertTrue(workRegistry.isLicensable(workId));

        // only Verified claims can rotate: Claimed / Disputed / Voided revert
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w-rotate-claimed"), "ipfs://c");
        uint256 claimedId = workRegistry.totalClaims();
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, claimedId, Types.WorkStatus.Claimed)
        );
        workRegistry.updateWorkAttestation(claimedId, newUid);

        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Disputed)
        );
        workRegistry.updateWorkAttestation(workId, keccak256("disputed-att"));

        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Voided)
        );
        workRegistry.updateWorkAttestation(workId, keccak256("voided-att"));
    }

    function test_worksRootAttestationRotationAndGuards() public {
        bytes32 root = keccak256("root-rotate");
        vm.prank(artist);
        workRegistry.registerWorksRoot(root, "ipfs://root");

        // cannot rotate while Claimed
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorksRootStatus.selector, root, Types.WorkStatus.Claimed)
        );
        workRegistry.updateWorksRootAttestation(root, keccak256("too-early"));

        vm.prank(verifier);
        workRegistry.verifyWorksRoot(root, keccak256("root-att"));
        bytes32 newAtt = keccak256("new-root-att");

        vm.prank(verifier);
        vm.expectRevert(WorkRegistry.ZeroHash.selector);
        workRegistry.updateWorksRootAttestation(root, bytes32(0));

        vm.prank(verifier);
        workRegistry.updateWorksRootAttestation(root, newAtt);
        assertEq(workRegistry.getWorksRoot(root).attestationUid, newAtt);
        assertTrue(workRegistry.isWorksRootLicensable(root));

        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorksRootStatus.selector, root, Types.WorkStatus.Disputed)
        );
        workRegistry.updateWorksRootAttestation(root, keccak256("disputed-root-att"));
    }

    // ------------------------------------------------------------------
    // M13: verification cannot overwrite an existing/previous attestation
    // ------------------------------------------------------------------

    function test_verifyWorkCannotOverwriteExistingAttestation() public {
        uint256 workId = _registerVerifiedWork();
        bytes32 originalUid = workRegistry.getWork(workId).verificationUid;

        // Verified claims cannot be re-verified
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Verified)
        );
        workRegistry.verifyWork(workId, keccak256("overwrite"));
        assertEq(workRegistry.getWork(workId).verificationUid, originalUid);

        // Disputed claims cannot be verified either (see C5)
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Disputed)
        );
        workRegistry.verifyWork(workId, keccak256("overwrite-2"));
        assertEq(workRegistry.getWork(workId).verificationUid, originalUid);

        // Voided claims cannot be verified
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        vm.prank(verifier);
        vm.expectRevert(
            abi.encodeWithSelector(WorkRegistry.InvalidWorkStatus.selector, workId, Types.WorkStatus.Voided)
        );
        workRegistry.verifyWork(workId, keccak256("overwrite-3"));
        assertEq(workRegistry.getWork(workId).verificationUid, originalUid);
    }

    // ------------------------------------------------------------------
    // C4: an unverified claim cannot be adjudicated to Verified
    // ------------------------------------------------------------------

    function test_unverifiedClaimCannotBeReinstated() public {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w1"), "ipfs://w1");
        uint256 workId = workRegistry.totalClaims();

        vm.prank(verifier);
        workRegistry.disputeWork(workId);

        vm.prank(arbiter);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.CannotReinstateUnverifiedWork.selector, workId));
        workRegistry.adjudicate(workId, false);

        // still Disputed and not licensable
        assertEq(uint256(workRegistry.getWork(workId).status), uint256(Types.WorkStatus.Disputed));
        assertFalse(workRegistry.isLicensable(workId));

        // voiding is still allowed
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        assertEq(uint256(workRegistry.getWork(workId).status), uint256(Types.WorkStatus.Voided));
    }

    // ------------------------------------------------------------------
    // C1: collective works roots lifecycle
    // ------------------------------------------------------------------

    function test_worksRootLifecycle() public {
        bytes32 root = keccak256("root-1");

        vm.prank(artist);
        workRegistry.registerWorksRoot(root, "ipfs://root");
        assertEq(workRegistry.worksRootOwner(root), artist);
        assertFalse(workRegistry.isWorksRootLicensable(root));

        // cannot register the same root twice
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.WorksRootAlreadyRegistered.selector, root));
        workRegistry.registerWorksRoot(root, "ipfs://other");

        vm.prank(verifier);
        workRegistry.verifyWorksRoot(root, keccak256("root-att"));
        assertTrue(workRegistry.isWorksRootLicensable(root));

        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);
        assertFalse(workRegistry.isWorksRootLicensable(root));

        vm.prank(arbiter);
        workRegistry.adjudicateWorksRoot(root, true);
        assertFalse(workRegistry.isWorksRootLicensable(root));
        assertEq(uint256(workRegistry.getWorksRoot(root).status), uint256(Types.WorkStatus.Voided));
    }

    function test_unverifiedWorksRootCannotBeReinstated() public {
        bytes32 root = keccak256("root-unverified");
        vm.prank(artist);
        workRegistry.registerWorksRoot(root, "ipfs://root");
        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);

        vm.prank(arbiter);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.CannotReinstateUnverifiedWorksRoot.selector, root));
        workRegistry.adjudicateWorksRoot(root, false);
    }
}
