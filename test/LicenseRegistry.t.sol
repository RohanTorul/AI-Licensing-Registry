// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {Vm} from "forge-std/Vm.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {Types} from "../contracts/Types.sol";

contract LicenseRegistryTest is RegistryTestBase {
    // Mirror the registry events we assert on.

    // ------------------------------------------------------------------
    // Issuance
    // ------------------------------------------------------------------

    function test_refusesToLicenseUnverifiedWork() public {
        vm.prank(artist);
        workRegistry.claimWork(keccak256("w1"), "ipfs://w1");
        uint256 workId = workRegistry.totalClaims();

        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.WorkNotLicensable.selector, workId));
        licenseRegistry.grant(p);
    }

    function test_onlyClaimantCanGrant() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;

        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotClaimant.selector, workId, other));
        licenseRegistry.grant(p);
    }

    function test_validatesReferencesAndWindow() public {
        uint256 workId = _registerVerifiedWork();

        // both or neither work reference
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.worksRoot = keccak256("root");
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWorkReference.selector);
        licenseRegistry.grant(p);

        p = _grantParams();
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWorkReference.selector);
        licenseRegistry.grant(p);

        // zero hashes
        p = _grantParams();
        p.workId = workId;
        p.deedHash = bytes32(0);
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ZeroHash.selector);
        licenseRegistry.grant(p);

        // bad window
        p = _grantParams();
        p.workId = workId;
        p.validFrom = _nowTs() + 100;
        p.validTo = _nowTs() + 50;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.grant(p);

        // exclusive must be non-transferable
        p = _grantParams();
        p.workId = workId;
        p.exclusive = true;
        p.transferable = true;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ExclusiveMustBeNonTransferable.selector);
        licenseRegistry.grant(p);
    }

    function test_mintsTheGrantAndStoresAnchoredTerms() public {
        uint64 nowTs = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = nowTs + 100;
        p.validTo = nowTs + 200;

        vm.expectEmit(true, true, true, true, address(licenseRegistry));
        emit GrantIssued(1, workId, artist, lab, DEED);
        vm.prank(artist);
        licenseRegistry.grant(p);

        uint256 tokenId = licenseRegistry.totalGrants();
        Types.Grant memory g = licenseRegistry.grantOf(tokenId);

        assertEq(tokenId, 1);
        assertEq(g.workId, workId);
        assertEq(g.grantor, artist);
        assertEq(g.beneficiary, artist);
        assertEq(g.deedHash, DEED);
        assertEq(g.scopeHash, SCOPE);
        assertEq(uint256(g.validFrom), nowTs + 100);
        assertEq(uint256(g.validTo), nowTs + 200);
        assertEq(uint256(g.mintedAt), nowTs);
        assertEq(uint256(g.status), uint256(Types.GrantStatus.Active));
        assertEq(licenseRegistry.ownerOf(tokenId), lab);
        assertTrue(licenseRegistry.exists(tokenId));
    }

    function test_nonTransferableGrantIsLockedAndCannotBeTransferred() public {
        (, uint256 tokenId) = _issueSimpleGrant();

        assertTrue(licenseRegistry.locked(tokenId));

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.TokenNotTransferable.selector, tokenId));
        licenseRegistry.transferFrom(lab, other, tokenId);
    }

    function test_transferableGrantCanBeAssignedAndHistoryIsKept() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        assertFalse(licenseRegistry.locked(tokenId));

        vm.expectEmit(true, true, true, true, address(licenseRegistry));
        emit GrantTransferred(tokenId, lab, other);
        vm.prank(lab);
        licenseRegistry.transferFrom(lab, other, tokenId);

        assertEq(licenseRegistry.ownerOf(tokenId), other);
        Types.Grant memory g = licenseRegistry.grantOf(tokenId);
        assertEq(g.grantor, artist);
        assertEq(g.beneficiary, artist);
    }

    // ------------------------------------------------------------------
    // L2: locked() reflects current transferability
    // ------------------------------------------------------------------

    function test_lockedIsPermanentSoulboundSemantics() public {
        uint256 workId = _registerVerifiedWork();

        // permanent soulbound grant
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = false;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 soulbound = licenseRegistry.totalGrants();
        assertTrue(licenseRegistry.locked(soulbound));

        // transferable grant: locked() stays false regardless of liveness
        p.transferable = true;
        p.validFrom = _nowTs() + 100;
        p.validTo = _nowTs() + 200;
        p.deedHash = keccak256("future-deed");
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 transferable = licenseRegistry.totalGrants();
        assertFalse(licenseRegistry.locked(transferable)); // future window
        assertFalse(licenseRegistry.isActive(transferable));

        vm.warp(_nowTs() + 100);
        assertFalse(licenseRegistry.locked(transferable)); // active window
        assertTrue(licenseRegistry.isActive(transferable));

        vm.warp(_nowTs() + 101);
        assertFalse(licenseRegistry.locked(transferable)); // expired window
        assertFalse(licenseRegistry.isActive(transferable));

        // even when revoked, a transferable token is unlocked (permanently transferable),
        // it is simply not currently active
        p.validFrom = 0;
        p.validTo = 0;
        p.deedHash = keccak256("perpetual-deed");
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 activeTransferable = licenseRegistry.totalGrants();
        assertTrue(licenseRegistry.isActive(activeTransferable));
        vm.prank(artist);
        licenseRegistry.revoke(activeTransferable);
        assertFalse(licenseRegistry.locked(activeTransferable));
        assertFalse(licenseRegistry.isActive(activeTransferable));
    }

    function test_exclusiveGrantsConflictUntilRevoked() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.exclusive = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, tokenId));
        licenseRegistry.grant(p);

        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        vm.prank(artist);
        licenseRegistry.grant(p);
        assertEq(licenseRegistry.totalGrants(), 2);
    }

    function test_supportsERC4907AndEIP5192Interfaces() public view {
        assertTrue(licenseRegistry.supportsInterface(0xad092b5c)); // IERC4907
        assertTrue(licenseRegistry.supportsInterface(0xb45a3c0e)); // IERC5192
        assertTrue(licenseRegistry.supportsInterface(0x80ac58cd)); // ERC721
    }

    // ------------------------------------------------------------------
    // Lifecycle
    // ------------------------------------------------------------------

    function test_revokeOnlyGrantorKeepsTokenAndClearsActive() public {
        (, uint256 tokenId) = _issueSimpleGrant();

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotGrantor.selector, tokenId, lab));
        licenseRegistry.revoke(tokenId);

        vm.expectEmit(true, true, false, true, address(licenseRegistry));
        emit GrantRevoked(tokenId, artist);
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        assertFalse(licenseRegistry.isActive(tokenId));
        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Revoked));
        assertEq(licenseRegistry.ownerOf(tokenId), lab);
    }

    function test_isActiveRespectsValidityWindow() public {
        uint64 nowTs = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = nowTs + 100;
        p.validTo = nowTs + 200;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        assertFalse(licenseRegistry.isActive(tokenId));
        vm.warp(nowTs + 150);
        assertTrue(licenseRegistry.isActive(tokenId));
        vm.warp(nowTs + 350);
        assertFalse(licenseRegistry.isActive(tokenId));
    }

    function test_wasValidAtAnswersHistoricalQuestions() public {
        uint64 nowTs = _nowTs();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = nowTs;
        p.validTo = nowTs + 1000;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        assertTrue(licenseRegistry.wasValidAt(tokenId, nowTs + 500));
        // validTo is exclusive (half-open [validFrom, validTo))
        assertTrue(licenseRegistry.wasValidAt(tokenId, nowTs + 999));
        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs + 1000));
        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs + 1001));

        vm.warp(nowTs + 50);
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        uint64 revokedTs = _nowTs();

        assertTrue(licenseRegistry.wasValidAt(tokenId, revokedTs - 1));
        assertFalse(licenseRegistry.wasValidAt(tokenId, revokedTs));
        assertFalse(licenseRegistry.wasValidAt(tokenId, revokedTs + 10));
    }

    // ------------------------------------------------------------------
    // R8: ERC-721 Transfer mint log precedes Locked / GrantIssued
    // ------------------------------------------------------------------

    function test_grantEmitsTransferBeforeBusinessEvents() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId; // non-transferable => Locked + GrantIssued

        vm.recordLogs();
        vm.prank(artist);
        licenseRegistry.grant(p);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 3);
        assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"));
        assertEq(logs[1].topics[0], keccak256("Locked(uint256)"));
        assertEq(logs[2].topics[0], keccak256("GrantIssued(uint256,uint256,address,address,bytes32)"));
    }

    // ------------------------------------------------------------------
    // R2: wasValidAt respects work/root dispute and void timelines
    // ------------------------------------------------------------------

    function test_wasValidAtRespectsWorkDisputeAndVoid() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        uint64 verifiedAt = _nowTs();

        vm.warp(verifiedAt + 10);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);

        assertTrue(licenseRegistry.wasValidAt(tokenId, verifiedAt + 5)); // before dispute
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 10)); // at dispute
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 1e9)); // after

        // reinstatement starts a new verified period but must NOT erase history
        vm.warp(verifiedAt + 20);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, false);
        assertTrue(licenseRegistry.wasValidAt(tokenId, verifiedAt + 5)); // pre-dispute history preserved
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 15)); // dispute gap stays invalid
        assertTrue(licenseRegistry.wasValidAt(tokenId, verifiedAt + 25)); // after reinstatement

        // a later void terminates the reinstated period; past answers remain unchanged
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.warp(verifiedAt + 30);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        assertTrue(licenseRegistry.wasValidAt(tokenId, verifiedAt + 5));
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 25));
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 1e9));
    }

    function test_wasValidAtRespectsRootDisputeAndVoid() public {
        bytes32 root = ROOT_7_9;
        _registerVerifiedRoot(root);
        uint64 verifiedAt = _nowTs();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = root;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        vm.warp(verifiedAt + 10);
        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);
        assertTrue(licenseRegistry.wasValidAt(tokenId, verifiedAt + 5));
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 10));
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 1e9));

        vm.warp(verifiedAt + 20);
        vm.prank(arbiter);
        workRegistry.adjudicateWorksRoot(root, true);
        assertFalse(licenseRegistry.wasValidAt(tokenId, verifiedAt + 25));
    }

    // ------------------------------------------------------------------
    // C6: wasValidAt for superseded / disputed / reinstated grants
    // ------------------------------------------------------------------

    function test_wasValidAtStopsAtSupersede() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 successor = licenseRegistry.totalGrants();

        uint64 nowTs = _nowTs();
        assertTrue(licenseRegistry.wasValidAt(tokenId, nowTs + 1e9));

        vm.prank(artist);
        licenseRegistry.supersede(tokenId, successor);

        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs + 1e9));
        assertFalse(licenseRegistry.wasValidAt(tokenId, _nowTs()));
        assertEq(licenseRegistry.totalGrants(), successor);
    }

    function test_wasValidAtStopsAtDisputeAndResumesOnReinstatement() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 nowTs = _nowTs();

        vm.warp(nowTs + 10);
        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        uint64 disputedAt = _nowTs();

        // valid up to the dispute timestamp, invalid from then on (incl. far future)
        assertTrue(licenseRegistry.wasValidAt(tokenId, disputedAt - 1));
        assertFalse(licenseRegistry.wasValidAt(tokenId, disputedAt));
        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs + 1e9));

        // reinstatement clears the termination timestamp
        vm.prank(arbiter);
        licenseRegistry.adjudicate(tokenId, false);
        assertTrue(licenseRegistry.wasValidAt(tokenId, nowTs + 1e9));

        // voiding marks the grant invalid for all timestamps
        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        vm.prank(arbiter);
        licenseRegistry.adjudicate(tokenId, true);
        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs));
        assertFalse(licenseRegistry.wasValidAt(tokenId, nowTs + 1e9));
    }

    function test_disputeToVoidInvalidatesAForcedGrant() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, lab));

        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Disputed));
        assertFalse(licenseRegistry.isActive(tokenId));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, lab));

        vm.expectEmit(true, true, false, true, address(licenseRegistry));
        emit GrantAdjudicated(tokenId, true, arbiter);
        vm.prank(arbiter);
        licenseRegistry.adjudicate(tokenId, true);

        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Voided));
        assertFalse(licenseRegistry.wasValidAt(tokenId, 1));
    }

    function test_disputeToReinstateReturnsGrantToActive() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(disputer);
        licenseRegistry.dispute(tokenId);
        vm.prank(arbiter);
        licenseRegistry.adjudicate(tokenId, false);

        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Active));
        assertTrue(licenseRegistry.isActive(tokenId));
    }

    function test_supersedeRejectsInactiveOrUnrelatedSuccessor() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();

        // revoked successor (same grantor, same work)
        LicenseRegistry.GrantParams memory revokedP = _grantParams();
        revokedP.workId = workId;
        revokedP.deedHash = keccak256("revoked-successor");
        vm.prank(artist);
        licenseRegistry.grant(revokedP);
        uint256 revokedSuccessor = licenseRegistry.totalGrants();
        vm.prank(artist);
        licenseRegistry.revoke(revokedSuccessor);
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, revokedSuccessor));
        licenseRegistry.supersede(tokenId, revokedSuccessor);

        // expired successor
        uint64 expStart = _nowTs();
        LicenseRegistry.GrantParams memory expP = _grantParams();
        expP.workId = workId;
        expP.deedHash = keccak256("expiring-successor");
        expP.validFrom = expStart;
        expP.validTo = expStart + 10;
        vm.prank(artist);
        licenseRegistry.grant(expP);
        uint256 expiredSuccessor = licenseRegistry.totalGrants();
        vm.warp(expStart + 20);
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, expiredSuccessor));
        licenseRegistry.supersede(tokenId, expiredSuccessor);

        // live successor for a different work
        uint256 otherOwnWork = _registerVerifiedWork(artist, "work-supersede-other");
        LicenseRegistry.GrantParams memory otherP = _grantParams();
        otherP.workId = otherOwnWork;
        otherP.deedHash = keccak256("other-work-successor");
        vm.prank(artist);
        licenseRegistry.grant(otherP);
        uint256 otherWorkSuccessor = licenseRegistry.totalGrants();
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, otherWorkSuccessor));
        licenseRegistry.supersede(tokenId, otherWorkSuccessor);

        // superseded successor
        LicenseRegistry.GrantParams memory succP = _grantParams();
        succP.workId = workId;
        succP.deedHash = keccak256("successor-a");
        vm.prank(artist);
        licenseRegistry.grant(succP);
        uint256 successorA = licenseRegistry.totalGrants();
        LicenseRegistry.GrantParams memory succB = _grantParams();
        succB.workId = workId;
        succB.deedHash = keccak256("successor-b");
        vm.prank(artist);
        licenseRegistry.grant(succB);
        uint256 successorB = licenseRegistry.totalGrants();
        vm.prank(artist);
        licenseRegistry.supersede(successorA, successorB);
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, successorA));
        licenseRegistry.supersede(tokenId, successorA);
    }

    function test_nonActiveGrantCannotBeTransferred() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Revoked)
        );
        licenseRegistry.transferFrom(lab, other, tokenId);
    }

    // ------------------------------------------------------------------
    // L4: transferable grants cannot move outside window / after work void
    // ------------------------------------------------------------------

    function test_transferableGrantCannotMoveOutsideWindowOrAfterWorkVoid() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        p.validFrom = nowTs + 100;
        p.validTo = nowTs + 200;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        // future-dated: status Active but not currently active
        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Active)
        );
        licenseRegistry.transferFrom(lab, other, tokenId);

        // inside window but work disputed: still blocked
        vm.warp(nowTs + 100);
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Active)
        );
        licenseRegistry.transferFrom(lab, other, tokenId);

        // reinstated: transfer succeeds
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, false);
        vm.prank(lab);
        licenseRegistry.transferFrom(lab, other, tokenId);
        assertEq(licenseRegistry.ownerOf(tokenId), other);

        // expired: transfer blocked
        vm.warp(nowTs + 201);
        vm.prank(other);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Active)
        );
        licenseRegistry.transferFrom(other, lab, tokenId);

        // active transferable grant whose work is voided: transfer blocked
        uint256 workId2 = _registerVerifiedWork(artist, "work-l4-void");
        p = _grantParams();
        p.workId = workId2;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 token2 = licenseRegistry.totalGrants();
        vm.prank(verifier);
        workRegistry.disputeWork(workId2);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId2, true);
        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, token2, Types.GrantStatus.Active)
        );
        licenseRegistry.transferFrom(lab, other, token2);
    }

    // ------------------------------------------------------------------
    // L10: voidGrant and fuzz coverage
    // ------------------------------------------------------------------

    function test_voidGrantByArbiterInvalidatesActiveGrant() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        assertTrue(licenseRegistry.isActive(tokenId));

        bytes32 arbiterRole = licenseRegistry.ARBITER_ROLE();
        vm.prank(other);
        _expectUnauthorized(other, arbiterRole);
        licenseRegistry.voidGrant(tokenId);

        vm.expectEmit(true, true, false, true, address(licenseRegistry));
        emit GrantAdjudicated(tokenId, true, arbiter);
        vm.prank(arbiter);
        licenseRegistry.voidGrant(tokenId);

        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Voided));
        assertFalse(licenseRegistry.isActive(tokenId));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, lab));

        // voiding again is rejected
        vm.prank(arbiter);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Voided)
        );
        licenseRegistry.voidGrant(tokenId);

        // a revoked grant cannot be voided either
        (uint256 workId2, uint256 token2) = _issueSimpleGrant();
        vm.prank(artist);
        licenseRegistry.revoke(token2);
        vm.prank(arbiter);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, token2, Types.GrantStatus.Revoked)
        );
        licenseRegistry.voidGrant(token2);
        assertEq(licenseRegistry.grantOf(token2).workId, workId2);
    }

    function testFuzz_soulboundGrantAlwaysLockedAndUntransferable(uint64 fromOffset, uint64 duration) public {
        uint64 nowTs = _nowTs();
        uint64 start = nowTs + (fromOffset % 30 days);
        uint64 end = start + 1 + (duration % 30 days);
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = false;
        p.validFrom = start;
        p.validTo = end;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        assertTrue(licenseRegistry.locked(tokenId));
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.TokenNotTransferable.selector, tokenId));
        licenseRegistry.transferFrom(lab, other, tokenId);
    }

    function testFuzz_wasValidAtMatchesWindowForActiveGrant(uint64 ts) public {
        uint64 nowTs = _nowTs();
        uint64 start = nowTs + 100;
        uint64 end = nowTs + 200;
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = start;
        p.validTo = end;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        bool expected = ts >= start && ts < end;
        assertEq(licenseRegistry.wasValidAt(tokenId, ts), expected);
    }

    function test_supersedeMarksGrantReplaced() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 successor = licenseRegistry.totalGrants();

        vm.expectEmit(true, true, true, true, address(licenseRegistry));
        emit GrantSuperseded(tokenId, artist, successor);
        vm.prank(artist);
        licenseRegistry.supersede(tokenId, successor);

        Types.Grant memory g = licenseRegistry.grantOf(tokenId);
        assertEq(uint256(g.status), uint256(Types.GrantStatus.Superseded));
        assertEq(g.supersededBy, successor);
    }

    function test_supersedeRejectsInvalidSuccessor() public {
        (, uint256 tokenId) = _issueSimpleGrant();

        // zero and self successor
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, 0));
        licenseRegistry.supersede(tokenId, 0);

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, tokenId));
        licenseRegistry.supersede(tokenId, tokenId);

        // unknown successor
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, 999));
        licenseRegistry.supersede(tokenId, 999);

        // successor owned by a different grantor (another artist's verified work)
        uint256 otherWorkId = _registerVerifiedWork(other, "work-other");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = otherWorkId;
        p.holder = other;
        vm.prank(other);
        licenseRegistry.grant(p);
        uint256 otherGrant = licenseRegistry.totalGrants();

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.InvalidSuccessor.selector, tokenId, otherGrant));
        licenseRegistry.supersede(tokenId, otherGrant);

        // original grant is still Active after all rejected attempts
        assertEq(uint256(licenseRegistry.grantOf(tokenId).status), uint256(Types.GrantStatus.Active));
        assertEq(licenseRegistry.grantOf(tokenId).supersededBy, 0);
    }

    // ------------------------------------------------------------------
    // ERC-4907 rental
    // ------------------------------------------------------------------

    function test_ownerCanRentOutRightUntilExpiry() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 nowTs = _nowTs();
        uint64 expires = nowTs + 500;

        vm.expectEmit(true, false, false, true, address(licenseRegistry));
        emit UpdateUser(tokenId, renter, expires);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, expires);

        assertEq(licenseRegistry.userOf(tokenId), renter);
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, renter));
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, lab));

        vm.warp(nowTs + 600);
        assertEq(licenseRegistry.userOf(tokenId), address(0));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, renter));
    }

    function test_onlyHolderCanSetUser() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 expires = _nowTs() + 500;

        // an unrelated address cannot rent
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotAuthorized.selector, tokenId, other));
        licenseRegistry.setUser(tokenId, renter, expires);

        // approval for all (e.g. a marketplace operator) cannot rent either
        vm.prank(lab);
        licenseRegistry.setApprovalForAll(other, true);
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotAuthorized.selector, tokenId, other));
        licenseRegistry.setUser(tokenId, renter, expires);

        // per-token approval cannot rent either
        vm.prank(lab);
        licenseRegistry.approve(other, tokenId);
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotAuthorized.selector, tokenId, other));
        licenseRegistry.setUser(tokenId, renter, expires);

        // the holder can
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, expires);
        assertEq(licenseRegistry.userOf(tokenId), renter);

        // the renter cannot re-rent
        vm.prank(renter);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotAuthorized.selector, tokenId, renter));
        licenseRegistry.setUser(tokenId, other, expires);
    }

    function test_userOfExpiresAtExactTimestamp() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 expires = _nowTs() + 500;
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, expires);

        // one second before expiry: still the user
        vm.warp(expires - 1);
        assertEq(licenseRegistry.userOf(tokenId), renter);
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, renter));

        // at expires: ERC-4907 says the user is expired
        vm.warp(expires);
        assertEq(licenseRegistry.userOf(tokenId), address(0));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, renter));
    }

    // ------------------------------------------------------------------
    // S7: extending the same active renter keeps the original rental start
    // ------------------------------------------------------------------

    function test_extendingSameRenterKeepsOriginalStart() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        uint64 start = _nowTs();
        vm.warp(start + 10);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(start + 50));

        vm.warp(start + 20);
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, uint64(start + 100));

        (address user, uint64 since, uint64 expires) = licenseRegistry.rentalOf(tokenId);
        assertEq(user, renter);
        assertEq(since, uint64(start + 10)); // original start preserved
        assertEq(expires, uint64(start + 100));

        // periods inside the pre-extension part remain covered for arrears
        assertTrue(licenseRegistry.wasAuthorizedUserFor(tokenId, renter, start + 15, start + 40));
        assertTrue(licenseRegistry.wasAuthorizedUserFor(tokenId, renter, start + 60, start + 90));
    }

    function test_transferClearsTheRenter() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.transferable = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        uint64 expires = _nowTs() + 500;
        vm.prank(lab);
        licenseRegistry.setUser(tokenId, renter, expires);
        assertEq(licenseRegistry.userOf(tokenId), renter);

        vm.prank(lab);
        licenseRegistry.transferFrom(lab, other, tokenId);
        assertEq(licenseRegistry.userOf(tokenId), address(0));
    }

    function test_cannotSetUserOnRevokedGrant() public {
        (, uint256 tokenId) = _issueSimpleGrant();
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.InvalidStatus.selector, tokenId, Types.GrantStatus.Revoked)
        );
        licenseRegistry.setUser(tokenId, renter, _nowTs() + 500);
    }

    // ------------------------------------------------------------------
    // Collective Merkle grants (golden vectors from the JS encoding lib)
    // ------------------------------------------------------------------

    bytes32 internal constant ROOT_7_9 = 0x9209c2c892c554573d0ff56f4be8f580f11daa6810845189f2d902267ba79693;
    bytes32 internal constant LEAF_7 = 0x607bca8f7c1c56da874da29cd62c3769b9880d38a258a91fc6dd1cfb6b4d1a8e;
    bytes32 internal constant LEAF_9 = 0xaef723aaf2a9471d0444688035cd22ee9e9408f4d3390ce0a2a80b76aeab390a;

    bytes32 internal constant ROOT_1_2_3 = 0x7bcaa162d2c015da3f7ae4897086d4012ed03a185c8ee8847ff74e236cf58412;
    bytes32 internal constant LEAF_1 = 0xb5d9d894133a730aa651ef62d26b0ffa846233c74177a591a4a896adfda97d22;
    bytes32 internal constant LEAF_2 = 0x1ab0c6948a275349ae45a06aad66a8bd65ac18074615d53676c09b67809099e0;
    bytes32 internal constant LEAF_3 = 0x2584db4a68aa8b172f70bc04e2e74541617c003374de6eb4b295e823e5beab01;

    function test_leafForMatchesGoldenVectors() public view {
        assertEq(licenseRegistry.leafFor(1), LEAF_1);
        assertEq(licenseRegistry.leafFor(2), LEAF_2);
        assertEq(licenseRegistry.leafFor(3), LEAF_3);
        assertEq(licenseRegistry.leafFor(7), LEAF_7);
        assertEq(licenseRegistry.leafFor(9), LEAF_9);
    }

    function test_merkleCoversWorkByProof() public {
        _registerVerifiedRoot(ROOT_7_9);
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = ROOT_7_9;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        bytes32[] memory proofFor7 = new bytes32[](1);
        proofFor7[0] = LEAF_9;

        assertTrue(licenseRegistry.isWorkCovered(tokenId, 7, proofFor7));
        assertFalse(licenseRegistry.isWorkCovered(tokenId, 8, proofFor7));

        Types.Grant memory g = licenseRegistry.grantOf(tokenId);
        assertEq(g.worksRoot, ROOT_7_9);
        assertEq(g.workId, 0);
    }

    function test_merkleOddTreePromotesLastNode() public {
        // [1, 2, 3] — the odd node (3) is promoted unchanged at level 1.
        _registerVerifiedRoot(ROOT_1_2_3);
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = ROOT_1_2_3;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        bytes32[] memory proof3 = new bytes32[](1);
        proof3[0] = 0xe685571b7e25a4a0391fb8daa09dc8d3fbb3382504525f89a2334fbbf8f8e92c;
        assertTrue(licenseRegistry.isWorkCovered(tokenId, 3, proof3));

        bytes32[] memory proof1 = new bytes32[](2);
        proof1[0] = LEAF_2;
        proof1[1] = LEAF_3;
        assertTrue(licenseRegistry.isWorkCovered(tokenId, 1, proof1));
        assertFalse(licenseRegistry.isWorkCovered(tokenId, 2, proof1));
    }

    // ------------------------------------------------------------------
    // M1: coverage queries reflect live status and validity windows
    // ------------------------------------------------------------------

    function test_isWorkCoveredRespectsInactiveAndWindow() public {
        bytes32[] memory empty = new bytes32[](0);
        uint64 nowTs = _nowTs();

        // revoked grant stops covering
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        assertTrue(licenseRegistry.isWorkCovered(tokenId, workId, empty));
        vm.prank(artist);
        licenseRegistry.revoke(tokenId);
        assertFalse(licenseRegistry.isWorkCovered(tokenId, workId, empty));

        // future-dated grant does not cover yet
        uint256 workId2 = _registerVerifiedWork(artist, "work-m1-future");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId2;
        p.validFrom = nowTs + 100;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 futureToken = licenseRegistry.totalGrants();
        assertFalse(licenseRegistry.isWorkCovered(futureToken, workId2, empty));
        vm.warp(nowTs + 100);
        assertTrue(licenseRegistry.isWorkCovered(futureToken, workId2, empty));

        // expired grant stops covering
        uint256 workId3 = _registerVerifiedWork(artist, "work-m1-expiring");
        p = _grantParams();
        p.workId = workId3;
        p.validFrom = uint64(T0 + 100);
        p.validTo = uint64(T0 + 150);
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 expiringToken = licenseRegistry.totalGrants();
        assertTrue(licenseRegistry.isWorkCovered(expiringToken, workId3, empty));
        vm.warp(T0 + 151);
        assertFalse(licenseRegistry.isWorkCovered(expiringToken, workId3, empty));

        // revoked collective grant stops covering too
        _registerVerifiedRoot(ROOT_7_9);
        p = _grantParams();
        p.worksRoot = ROOT_7_9;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 collectiveToken = licenseRegistry.totalGrants();
        bytes32[] memory proofFor7 = new bytes32[](1);
        proofFor7[0] = LEAF_9;
        assertTrue(licenseRegistry.isWorkCovered(collectiveToken, 7, proofFor7));
        vm.prank(artist);
        licenseRegistry.revoke(collectiveToken);
        assertFalse(licenseRegistry.isWorkCovered(collectiveToken, 7, proofFor7));
    }

    function test_singleWorkGrantCoversOnlyThatWork() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        bytes32[] memory empty = new bytes32[](0);
        assertTrue(licenseRegistry.isWorkCovered(tokenId, workId, empty));
        assertFalse(licenseRegistry.isWorkCovered(tokenId, workId + 1, empty));
    }

    // ------------------------------------------------------------------
    // H5: expired license windows cannot be minted
    // ------------------------------------------------------------------

    function test_grantRejectsAlreadyExpiredWindow() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;

        // validTo was in the past even though validTo > validFrom
        p.validFrom = nowTs - 100;
        p.validTo = nowTs - 10;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.grant(p);

        // default start (now) with validTo already passed
        p.validFrom = 0;
        p.validTo = nowTs - 1;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.grant(p);
    }

    // ------------------------------------------------------------------
    // H4: exclusive tracking is immune to future windows and marker drift
    // ------------------------------------------------------------------

    function test_futureDatedExclusiveBlocksAnotherExclusive() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.validFrom = uint64(T0 + 1_000);
        p.validTo = uint64(T0 + 2_000);
        p.exclusive = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 first = licenseRegistry.totalGrants();

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, first));
        licenseRegistry.grant(p);

        // revoking the future exclusive frees the slot
        vm.prank(artist);
        licenseRegistry.revoke(first);
        vm.prank(artist);
        licenseRegistry.grant(p);
        assertEq(licenseRegistry.totalGrants(), 2);
    }

    function test_expiredExclusiveDoesNotBlockAndMarkerFollowsNewExclusive() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();

        LicenseRegistry.GrantParams memory first = _grantParams();
        first.workId = workId;
        first.validTo = nowTs + 100;
        first.exclusive = true;
        vm.prank(artist);
        licenseRegistry.grant(first);

        LicenseRegistry.GrantParams memory second = _grantParams();
        second.workId = workId;
        second.exclusive = true;
        second.deedHash = keccak256("deed-2");

        // still live -> conflict
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, 1));
        licenseRegistry.grant(second);

        // after expiry a new exclusive is allowed (the old marker is replaced)
        vm.warp(nowTs + 200);
        vm.prank(artist);
        licenseRegistry.grant(second);
        assertEq(licenseRegistry.totalGrants(), 2);

        // revoking the old, expired grant must not clear the marker for token #2
        vm.prank(artist);
        licenseRegistry.revoke(1);
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, 2));
        licenseRegistry.grant(second);
    }

    function test_reinstatingExclusiveConflictsWithNewLiveExclusive() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.exclusive = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 first = licenseRegistry.totalGrants();

        // dispute makes the first non-live; a second exclusive can be issued
        vm.prank(disputer);
        licenseRegistry.dispute(first);
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 second = licenseRegistry.totalGrants();

        // reinstating the first while the second is live must revert
        vm.prank(arbiter);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, second));
        licenseRegistry.adjudicate(first, false);

        // once the second is revoked, reinstatement succeeds and re-arms the marker
        vm.prank(artist);
        licenseRegistry.revoke(second);
        vm.prank(arbiter);
        licenseRegistry.adjudicate(first, false);
        assertTrue(licenseRegistry.isActive(first));

        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, first));
        licenseRegistry.grant(p);
    }

    // ------------------------------------------------------------------
    // H3: exclusive grants cannot be rented out via ERC-4907
    // ------------------------------------------------------------------

    function test_exclusiveGrantCannotBeRented() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        p.exclusive = true;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();

        vm.prank(lab);
        vm.expectRevert(LicenseRegistry.ExclusiveNotRentable.selector);
        licenseRegistry.setUser(tokenId, renter, _nowTs() + 500);
        assertEq(licenseRegistry.userOf(tokenId), address(0));
    }

    function test_collectiveGrantCannotBeExclusive() public {
        _registerVerifiedRoot(ROOT_7_9);
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = ROOT_7_9;
        p.exclusive = true;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ExclusiveRequiresWork.selector);
        licenseRegistry.grant(p);
    }

    // ------------------------------------------------------------------
    // C1: collective roots must be registered and verifier-attested
    // ------------------------------------------------------------------

    function test_collectiveGrantRejectsUnregisteredOrUnverifiedRoot() public {
        bytes32 root = keccak256("attacker-root");
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = root;

        // unregistered root: WorkRegistry reverts UnknownWorksRoot
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWorksRoot.selector, root));
        licenseRegistry.grant(p);

        // attacker registers their own root: still not licensable until a verifier attests it
        vm.prank(other);
        workRegistry.registerWorksRoot(root, "ipfs://attacker-root");
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.WorksRootNotLicensable.selector, root));
        licenseRegistry.grant(p);
    }

    // ------------------------------------------------------------------
    // C3: a grant dies when its underlying work or root is disputed/voided
    // ------------------------------------------------------------------

    function test_workVoidAfterGrantInvalidatesGrant() public {
        (uint256 workId, uint256 tokenId) = _issueSimpleGrant();
        assertTrue(licenseRegistry.isActive(tokenId));
        assertTrue(licenseRegistry.isAuthorizedUser(tokenId, lab));

        // Suspended while disputed
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        assertFalse(licenseRegistry.isActive(tokenId));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, lab));

        // Reinstatement restores it
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, false);
        assertTrue(licenseRegistry.isActive(tokenId));

        // Permanent void kills it for good
        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);
        assertFalse(licenseRegistry.isActive(tokenId));
        assertFalse(licenseRegistry.isAuthorizedUser(tokenId, lab));

        // A manifest can no longer declare the dead grant
        vm.prank(lab);
        modelRegistry.publish(keccak256("manifest-void"), "ipfs://m");
        uint256 manifestId = modelRegistry.totalManifests();
        uint256[] memory ids = new uint256[](1);
        ids[0] = tokenId;
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(ModelRegistry.LicenseNotHeld.selector, tokenId, lab));
        modelRegistry.declareLicenses(manifestId, ids);
    }

    function test_collectiveRootVoidAfterGrantInvalidatesGrant() public {
        bytes32 root = ROOT_7_9;
        _registerVerifiedRoot(root);
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = root;
        vm.prank(artist);
        licenseRegistry.grant(p);
        uint256 tokenId = licenseRegistry.totalGrants();
        assertTrue(licenseRegistry.isActive(tokenId));

        vm.prank(verifier);
        workRegistry.disputeWorksRoot(root);
        assertFalse(licenseRegistry.isActive(tokenId));

        vm.prank(arbiter);
        workRegistry.adjudicateWorksRoot(root, true);
        assertFalse(licenseRegistry.isActive(tokenId));
    }

    function test_verifiedRootCanOnlyBeUsedByItsOwner() public {
        bytes32 root = keccak256("artist-root");
        _registerVerifiedRoot(root, artist);

        LicenseRegistry.GrantParams memory p = _grantParams();
        p.worksRoot = root;
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotWorksRootOwner.selector, root, other));
        licenseRegistry.grant(p);

        vm.prank(artist);
        licenseRegistry.grant(p);
        assertEq(licenseRegistry.totalGrants(), 1);
    }
}
