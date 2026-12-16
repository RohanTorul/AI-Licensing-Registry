// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RegistryTestBase} from "./Base.t.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {Types} from "../contracts/Types.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev ERC-20 that tries to re-enter `LicenseRegistry.cancelOffer` during
///      `transferFrom` (armed by a grantor who is also an offer grantor).
contract CallbackToken is ERC20 {
    LicenseRegistry public immutable licenseRegistry;
    uint256 public hookOfferId;
    bool public hookEnabled;
    bool public reentrySucceeded;
    bool private _entered;

    constructor(LicenseRegistry licenseRegistry_) ERC20("Callback", "CB") {
        licenseRegistry = licenseRegistry_;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function onERC721Received(address, address, uint256, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        return this.onERC721Received.selector;
    }

    function arm(uint256 offerId) external {
        hookOfferId = offerId;
        hookEnabled = true;
    }

    function transferFrom(address from, address to, uint256 value)
        public
        override
        returns (bool)
    {
        bool ok = super.transferFrom(from, to, value);
        if (hookEnabled && !_entered) {
            _entered = true;
            try licenseRegistry.cancelOffer(hookOfferId) {
                reentrySucceeded = true;
            } catch {
                // expected after the fix: shared nonReentrant guard rejects it
            }
        }
        return ok;
    }
}

/// @dev ERC-20 that burns a 10% fee on every transfer.
contract FeeOnTransferToken is ERC20 {
    constructor() ERC20("Fee", "FEE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 10;
            super._update(from, to, value - fee);
            super._update(from, address(0xdead), fee);
        } else {
            super._update(from, to, value);
        }
    }
}

contract AcceptOfferTokenSafetyTest is RegistryTestBase {
    function test_maliciousTokenCallbackCannotReenterOtherMutators() public {
        CallbackToken token = new CallbackToken(licenseRegistry);

        // The token contract itself becomes a work claimant and publishes an offer
        // it can later try to cancel from inside transferFrom.
        vm.prank(address(token));
        workRegistry.claimWork(keccak256("token-work"), "ipfs://token");
        uint256 tokenWorkId = workRegistry.totalClaims();
        vm.prank(verifier);
        workRegistry.verifyWork(tokenWorkId, keccak256("att"));

        LicenseRegistry.OfferParams memory tokenOffer = _offerParams();
        tokenOffer.workId = tokenWorkId;
        vm.prank(address(token));
        licenseRegistry.createOffer(tokenOffer);
        uint256 hookOfferId = licenseRegistry.totalOffers();
        token.arm(hookOfferId);

        // Artist sells a license priced in the callback token.
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.token = address(token);
        o.price = 100;
        o.beneficiary = artist;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        token.mint(lab, 100);
        vm.prank(lab);
        token.approve(address(licenseRegistry), 100);

        vm.prank(lab);
        licenseRegistry.acceptOffer(offerId);

        assertFalse(token.reentrySucceeded());
        assertEq(
            uint256(licenseRegistry.offerOf(hookOfferId).status),
            uint256(Types.OfferStatus.Open)
        );
        assertEq(token.balanceOf(artist), 100);
        assertEq(licenseRegistry.ownerOf(1), lab);
    }

    function test_feeOnTransferTokenIsRejected() public {
        FeeOnTransferToken token = new FeeOnTransferToken();
        uint256 workId = _registerVerifiedWork();
        LicenseRegistry.OfferParams memory o = _offerParams();
        o.workId = workId;
        o.token = address(token);
        o.price = 1_000;
        o.beneficiary = artist;
        vm.prank(artist);
        licenseRegistry.createOffer(o);
        uint256 offerId = licenseRegistry.totalOffers();

        token.mint(lab, 1_000);
        vm.prank(lab);
        token.approve(address(licenseRegistry), 1_000);

        vm.prank(lab);
        vm.expectRevert(
            abi.encodeWithSelector(LicenseRegistry.PriceTransferMismatch.selector, 1_000, 900)
        );
        licenseRegistry.acceptOffer(offerId);

        // atomic revert: offer still open, nothing minted, no tokens moved
        assertEq(
            uint256(licenseRegistry.offerOf(offerId).status),
            uint256(Types.OfferStatus.Open)
        );
        assertEq(licenseRegistry.totalGrants(), 0);
        assertEq(token.balanceOf(lab), 1_000);
        assertEq(token.balanceOf(artist), 0);
    }
}
