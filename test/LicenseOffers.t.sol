// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {Types} from "../contracts/Types.sol";

contract LicenseOffersTest is RegistryTestBase {
    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function test_publishesOfferAndAnyoneCanAcceptWithPayment() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();
        uint256 price = 500e6;

        LicenseRegistry.OfferParams memory o = _offerParams();
        o.token = address(usdc);
        o.workId = workId;
        o.price = price;
        o.beneficiary = other;
        o.licenseValidTo = nowTs + 1000;

        vm.expectEmit(true, true, true, true, address(licenseRegistry));
        emit OfferCreated(1, artist, workId, price);
        vm.prank(artist);
        licenseRegistry.createOffer(o);

        uint256 offerId = licenseRegistry.totalOffers();
        assertEq(offerId, 1);

        usdc.mint(lab, price);
        _approveUsdc(lab, address(licenseRegistry), price);

        vm.expectEmit(true, true, true, true, address(licenseRegistry));
        emit OfferAccepted(offerId, lab, 1, price);
        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        uint256 tokenId = 1;
        Types.Grant memory g = licenseRegistry.grantOf(tokenId);
        assertEq(g.workId, workId);
        assertEq(g.grantor, artist);
        assertEq(g.beneficiary, other);
        assertEq(g.deedHash, keccak256("deed-offer"));
        assertEq(g.scopeHash, keccak256("scope-offer"));
        assertEq(uint256(g.validTo), nowTs + 1000);
        assertEq(uint256(g.status), uint256(Types.GrantStatus.Active));
        assertEq(licenseRegistry.ownerOf(tokenId), lab);

        // upfront price went straight to the beneficiary
        assertEq(usdc.balanceOf(other), price);
        assertEq(usdc.balanceOf(lab), 0);
        assertEq(usdc.balanceOf(address(licenseRegistry)), 0);

        Types.Offer memory stored = licenseRegistry.offerOf(offerId);
        assertEq(uint256(stored.status), uint256(Types.OfferStatus.Accepted));
        assertEq(stored.acceptedBy, lab);
        assertEq(stored.acceptedGrantTokenId, tokenId);

        vm.prank(other);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.OfferNotOpen.selector, offerId, Types.OfferStatus.Accepted)
        );
        licenseRegistry.acceptOffer(offerId);
    }

    function test_beneficiaryCanAcceptOwnPaidOffer() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.token = address(usdc);
        o.price = 500e6;
        o.beneficiary = lab; // the acceptor is also the upfront beneficiary
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        // no balance/allowance needed: paying yourself is a no-op
        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        assertEq(licenseRegistry.ownerOf(1), lab);
        Types.Offer memory stored = licenseRegistry.offerOf(offerId);
        assertEq(uint256(stored.status), uint256(Types.OfferStatus.Accepted));
        assertEq(stored.acceptedBy, lab);
        assertEq(stored.acceptedGrantTokenId, 1);
    }

    function test_freeOfferNeedsNoPaymentAndDefaultsBeneficiaryToGrantor() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        Types.Grant memory g = licenseRegistry.grantOf(1);
        assertEq(g.beneficiary, artist);
        assertEq(licenseRegistry.ownerOf(1), lab);
    }

    function test_validatesOffersAtCreation() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();

        // only the verified claimant
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotClaimant.selector, workId, other));
        licenseRegistry.createOffer(o);

        vm.prank(artist);
        workRegistry.claimWork(keccak256("unverified"), "ipfs://u");
        uint256 unverifiedId = workRegistry.totalClaims();
        LicenseRegistry.OfferParams memory o2 = _offerParams();
        o2.workId = unverifiedId;
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.WorkNotLicensable.selector, unverifiedId));
        licenseRegistry.createOffer(o2);

        // neither work reference
        LicenseRegistry.OfferParams memory o3 = _offerParams();
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWorkReference.selector);
        licenseRegistry.createOffer(o3);

        // both work references
        LicenseRegistry.OfferParams memory o4 = _offerParams();
        o4.workId = workId;
        o4.worksRoot = keccak256("root");
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWorkReference.selector);
        licenseRegistry.createOffer(o4);

        // zero deed hash
        LicenseRegistry.OfferParams memory o5 = _offerParams();
        o5.workId = workId;
        o5.deedHash = bytes32(0);
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ZeroHash.selector);
        licenseRegistry.createOffer(o5);

        // exclusive must be non-transferable
        LicenseRegistry.OfferParams memory o6 = _offerParams();
        o6.workId = workId;
        o6.exclusive = true;
        o6.transferable = true;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ExclusiveMustBeNonTransferable.selector);
        licenseRegistry.createOffer(o6);

        // price without token
        LicenseRegistry.OfferParams memory o7 = _offerParams();
        o7.workId = workId;
        o7.price = 100;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidPrice.selector);
        licenseRegistry.createOffer(o7);

        // already expired at creation
        LicenseRegistry.OfferParams memory o8 = _offerParams();
        o8.workId = workId;
        o8.offerExpiresAt = nowTs - 1;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidExpiry.selector);
        licenseRegistry.createOffer(o8);

        // bad license window
        LicenseRegistry.OfferParams memory o9 = _offerParams();
        o9.workId = workId;
        o9.licenseValidFrom = nowTs + 100;
        o9.licenseValidTo = nowTs + 50;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.createOffer(o9);
    }

    function test_grantorCanCancelAndCancelledCannotBeAccepted() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotOfferGrantor.selector, offerId, other));
        licenseRegistry.cancelOffer(offerId);

        vm.expectEmit(true, true, false, true, address(licenseRegistry));
        emit OfferCancelled(offerId, artist);
        vm.prank(artist);
        licenseRegistry.cancelOffer(offerId);

        assertEq(uint256(licenseRegistry.offerOf(offerId).status), uint256(Types.OfferStatus.Cancelled));

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.OfferNotOpen.selector, offerId, Types.OfferStatus.Cancelled)
        );
        licenseRegistry.acceptOffer(offerId);
    }

    function test_expiredOfferCannotBeAccepted() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.offerExpiresAt = nowTs + 100;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.warp(nowTs + 200);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.OfferExpired.selector, offerId));
        licenseRegistry.acceptOffer(offerId);
    }

    function test_acceptanceFailsIfWorkWasVoidedAfterOfferPublished() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.prank(verifier);
        workRegistry.disputeWork(workId);
        vm.prank(arbiter);
        workRegistry.adjudicate(workId, true);

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.WorkNotLicensable.selector, workId));
        licenseRegistry.acceptOffer(offerId);
    }

    // ------------------------------------------------------------------
    // H5: offers cannot sell an already-expired license window
    // ------------------------------------------------------------------

    function test_offerWithExpiredWindowRejectedAndAcceptAfterWindowReverts() public {
        uint256 workId = _registerVerifiedWork();
        uint64 nowTs = _nowTs();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;

        // publishing an already-expired license window fails
        o.licenseValidFrom = nowTs - 100;
        o.licenseValidTo = nowTs - 10;
        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.createOffer(o);

        // valid at creation, but acceptance happens after the licence expired
        o.licenseValidFrom = nowTs;
        o.licenseValidTo = nowTs + 100;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.warp(nowTs + 200);
        vm.prank(lab);
        vm.expectRevert(LicenseRegistry.InvalidWindow.selector);
        licenseRegistry.acceptOffer(offerId);

        // the failed acceptance leaves the offer open and mints nothing
        assertEq(uint256(licenseRegistry.offerOf(offerId).status), uint256(Types.OfferStatus.Open));
        assertEq(licenseRegistry.totalGrants(), 0);
    }

    function test_supportsCollectiveMerkleRootOffers() public {
        bytes32 root = keccak256("collective-root");
        _registerVerifiedRoot(root);
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = 0;
        o.worksRoot = root;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        Types.Grant memory g = licenseRegistry.grantOf(1);
        assertEq(g.worksRoot, root);
        assertEq(g.workId, 0);
    }

    function test_collectiveOfferRequiresVerifiedRootOwnedByCreator() public {
        bytes32 root = keccak256("offer-root");
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = 0;
        o.worksRoot = root;

        // unregistered root
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(WorkRegistry.UnknownWorksRoot.selector, root));
        licenseRegistry.createOffer(o);

        // registered but not yet verified
        vm.prank(artist);
        workRegistry.registerWorksRoot(root, "ipfs://offer-root");
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.WorksRootNotLicensable.selector, root));
        licenseRegistry.createOffer(o);

        // verified, but someone else cannot create an offer over it
        vm.prank(verifier);
        workRegistry.verifyWorksRoot(root, keccak256("root-att"));
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.NotWorksRootOwner.selector, root, other));
        licenseRegistry.createOffer(o);

        vm.prank(artist);
        licenseRegistry.createOffer(o);
        assertEq(licenseRegistry.totalOffers(), 1);
    }

    function test_collectiveExclusiveOfferRejectedAtCreation() public {
        bytes32 root = keccak256("exclusive-collective-root");
        _registerVerifiedRoot(root);
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = 0;
        o.worksRoot = root;
        o.exclusive = true;

        vm.prank(artist);
        vm.expectRevert(LicenseRegistry.ExclusiveRequiresWork.selector);
        licenseRegistry.createOffer(o);
        assertEq(licenseRegistry.totalOffers(), 0);
    }

    function test_exclusiveOffersRespectSingleExclusiveRule() public {
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.exclusive = true;

        vm.prank(artist);
        licenseRegistry.createOffer(o);
        vm.prank(artist);
        licenseRegistry.createOffer(o);

        vm.prank(lab);
        licenseRegistry.acceptOffer(1);

        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(LicenseRegistry.ExclusiveConflict.selector, workId, 1));
        licenseRegistry.acceptOffer(2);
    }
}
