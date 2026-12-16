// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {WorkRegistry} from "../contracts/WorkRegistry.sol";
import {LicenseRegistry} from "../contracts/LicenseRegistry.sol";
import {ModelRegistry} from "../contracts/ModelRegistry.sol";
import {RoyaltyVault} from "../contracts/RoyaltyVault.sol";
import {MockUSDC} from "../contracts/mocks/MockUSDC.sol";

abstract contract RegistryTestBase is Test {
    WorkRegistry internal workRegistry;
    LicenseRegistry internal licenseRegistry;
    ModelRegistry internal modelRegistry;
    RoyaltyVault internal vault;
    MockUSDC internal usdc;

    address internal artist;
    address internal verifier;
    address internal arbiter;
    address internal lab;
    address internal other;
    address internal renter;
    address internal auditor;
    address internal disputer;

    uint64 internal constant T0 = 1_700_000_000;

    bytes32 internal constant DEED = keccak256("deed-1");
    bytes32 internal constant SCOPE = keccak256("scope-1");

    // Mirrored events so tests can `vm.expectEmit` without importing duplicates.
    event WorkClaimed(uint256 indexed workId, address indexed claimant, bytes32 contentHash, string metadataURI);
    event WorkVerified(uint256 indexed workId, bytes32 attestationUid);
    event WorkDisputed(uint256 indexed workId, address indexed by);
    event WorkAdjudicated(uint256 indexed workId, bool voided, address indexed arbiter);

    event GrantIssued(
        uint256 indexed tokenId, uint256 indexed workId, address indexed grantor, address holder, bytes32 deedHash
    );
    event GrantTransferred(uint256 indexed tokenId, address indexed from, address indexed to);
    event GrantRevoked(uint256 indexed tokenId, address indexed by);
    event GrantSuperseded(uint256 indexed tokenId, address indexed by, uint256 indexed supersededBy);
    event GrantAdjudicated(uint256 indexed tokenId, bool voided, address indexed arbiter);

    event OfferCreated(uint256 indexed offerId, address indexed grantor, uint256 indexed workId, uint256 price);
    event OfferCancelled(uint256 indexed offerId, address indexed by);
    event OfferAccepted(uint256 indexed offerId, address indexed acceptedBy, uint256 indexed tokenId, uint256 price);

    event UpdateUser(uint256 indexed tokenId, address indexed user, uint64 expires);

    event UsagePaid(
        uint256 indexed licenseTokenId,
        address indexed payer,
        address indexed beneficiary,
        uint256 amount,
        uint64 periodStart,
        uint64 periodEnd,
        uint256 units,
        bytes32 reportHash
    );
    event Withdrawn(address indexed account, uint256 amount);

    event ManifestPublished(
        uint256 indexed manifestId, address indexed operator, bytes32 manifestHash, string manifestURI
    );
    event LicenseDeclared(uint256 indexed manifestId, uint256 indexed licenseTokenId);
    event CoverageAttested(uint256 indexed manifestId, bytes32 attestationUid);

    function setUp() public virtual {
        vm.warp(T0);

        artist = makeAddr("artist");
        verifier = makeAddr("verifier");
        arbiter = makeAddr("arbiter");
        lab = makeAddr("lab");
        other = makeAddr("other");
        renter = makeAddr("renter");
        auditor = makeAddr("auditor");
        disputer = makeAddr("disputer");

        workRegistry = new WorkRegistry(address(this));
        licenseRegistry = new LicenseRegistry(address(this), workRegistry);
        modelRegistry = new ModelRegistry(address(this), licenseRegistry);
        usdc = new MockUSDC();
        vault = new RoyaltyVault(IERC20(address(usdc)), licenseRegistry);

        workRegistry.grantRole(workRegistry.VERIFIER_ROLE(), verifier);
        workRegistry.grantRole(workRegistry.ARBITER_ROLE(), arbiter);

        licenseRegistry.grantRole(licenseRegistry.DISPUTER_ROLE(), disputer);
        licenseRegistry.grantRole(licenseRegistry.ARBITER_ROLE(), arbiter);

        modelRegistry.grantRole(modelRegistry.AUDITOR_ROLE(), auditor);
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    function _registerVerifiedWork(address signer, string memory tag) internal returns (uint256 workId) {
        vm.prank(signer);
        workRegistry.claimWork(keccak256(bytes(tag)), string.concat("ipfs://", tag));
        workId = workRegistry.totalClaims();
        vm.prank(verifier);
        workRegistry.verifyWork(workId, keccak256(bytes(string.concat("att-", tag))));
    }

    function _registerVerifiedWork() internal returns (uint256) {
        return _registerVerifiedWork(artist, "work-1");
    }

    function _registerVerifiedRoot(bytes32 root, address owner) internal {
        vm.prank(owner);
        workRegistry.registerWorksRoot(root, "ipfs://works-root");
        vm.prank(verifier);
        workRegistry.verifyWorksRoot(root, keccak256(abi.encode("root-att", root)));
    }

    function _registerVerifiedRoot(bytes32 root) internal {
        _registerVerifiedRoot(root, artist);
    }

    function _grantParams() internal view returns (LicenseRegistry.GrantParams memory p) {
        p = LicenseRegistry.GrantParams({
            workId: 0,
            worksRoot: bytes32(0),
            deedHash: DEED,
            scopeHash: SCOPE,
            validFrom: 0,
            validTo: 0,
            transferable: false,
            exclusive: false,
            holder: lab,
            beneficiary: artist
        });
    }

    function _offerParams() internal view returns (LicenseRegistry.OfferParams memory p) {
        p = LicenseRegistry.OfferParams({
            token: address(0),
            workId: 0,
            worksRoot: bytes32(0),
            deedHash: keccak256("deed-offer"),
            scopeHash: keccak256("scope-offer"),
            licenseValidFrom: 0,
            licenseValidTo: 0,
            offerExpiresAt: 0,
            price: 0,
            transferable: false,
            exclusive: false,
            beneficiary: address(0)
        });
    }

    function _issueSimpleGrant() internal returns (uint256 workId, uint256 tokenId) {
        workId = _registerVerifiedWork();
        LicenseRegistry.GrantParams memory p = _grantParams();
        p.workId = workId;
        vm.prank(artist);
        licenseRegistry.grant(p);
        tokenId = licenseRegistry.totalGrants();
    }

    /// @dev Test-side timestamp helper (safe uint64 cast, lint-clean).
    function _nowTs() internal view returns (uint64) {
        // casting to 'uint64' is safe because unix timestamps fit for millennia.
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(vm.getBlockTimestamp());
    }

    function _expectUnauthorized(address account, bytes32 role) internal {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, account, role));
    }

    function _approveUsdc(address owner, address spender, uint256 amount) internal {
        vm.prank(owner);
        usdc.approve(spender, amount);
    }
}
