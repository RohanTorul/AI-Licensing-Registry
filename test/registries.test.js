const { expect } = require("chai");
const { ethers, network } = require("hardhat");

const h = (s) => ethers.id(s);

async function increaseTime(seconds) {
  await network.provider.send("evm_increaseTime", [seconds]);
  await network.provider.send("evm_mine");
}

const ZERO32 = ethers.ZeroHash;

describe("AI licensing registry", function () {
  let admin, artist, verifier, arbiter, lab, other, renter;
  let workRegistry, licenseRegistry, modelRegistry, usdc, vault, usdcAddr;

  beforeEach(async function () {
    [admin, artist, verifier, arbiter, lab, other, renter] =
      await ethers.getSigners();

    workRegistry = await (await ethers.getContractFactory("WorkRegistry")).deploy(
      admin.address
    );
    licenseRegistry = await (
      await ethers.getContractFactory("LicenseRegistry")
    ).deploy(admin.address, await workRegistry.getAddress());
    modelRegistry = await (await ethers.getContractFactory("ModelRegistry")).deploy(
      admin.address,
      await licenseRegistry.getAddress()
    );
    usdc = await (await ethers.getContractFactory("MockUSDC")).deploy();
    usdcAddr = await usdc.getAddress();
    vault = await (
      await ethers.getContractFactory("RoyaltyVault")
    ).deploy(usdcAddr, await licenseRegistry.getAddress());

    await workRegistry.grantRole(await workRegistry.VERIFIER_ROLE(), verifier.address);
    await workRegistry.grantRole(await workRegistry.ARBITER_ROLE(), arbiter.address);

    await licenseRegistry.grantRole(
      await licenseRegistry.DISPUTER_ROLE(),
      verifier.address
    );
    await licenseRegistry.grantRole(
      await licenseRegistry.ARBITER_ROLE(),
      arbiter.address
    );

    await modelRegistry.grantRole(await modelRegistry.AUDITOR_ROLE(), verifier.address);
  });

  // -------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------

  async function registerVerifiedWork(signer = artist, tag = "work-1") {
    const tx = await workRegistry
      .connect(signer)
      .claimWork(h(tag), `ipfs://${tag}`);
    await tx.wait();
    const workId = await workRegistry.totalClaims();
    await workRegistry
      .connect(verifier)
      .verifyWork(workId, h(`att-${tag}`));
    return workId;
  }

  function grantParams(overrides = {}) {
    return {
      workId: 0,
      worksRoot: ZERO32,
      deedHash: h("deed-1"),
      scopeHash: h("scope-1"),
      validFrom: 0,
      validTo: 0,
      transferable: false,
      exclusive: false,
      holder: lab.address,
      beneficiary: artist.address,
      ...overrides,
    };
  }

  async function issueSimpleGrant(overrides = {}) {
    const workId = await registerVerifiedWork();
    const tx = await licenseRegistry
      .connect(artist)
      .grant(grantParams({ workId, ...overrides }));
    await tx.wait();
    const tokenId = await licenseRegistry.totalGrants();
    return { workId, tokenId };
  }

  function offerParams(overrides = {}) {
    return {
      token: ethers.ZeroAddress,
      workId: 0,
      worksRoot: ZERO32,
      deedHash: h("deed-offer"),
      scopeHash: h("scope-offer"),
      licenseValidFrom: 0,
      licenseValidTo: 0,
      offerExpiresAt: 0,
      price: 0,
      transferable: false,
      exclusive: false,
      beneficiary: ethers.ZeroAddress,
      ...overrides,
    };
  }

  // -------------------------------------------------------------------
  // WorkRegistry
  // -------------------------------------------------------------------

  describe("WorkRegistry", function () {
    it("claims a work and is not licensable until verified", async function () {
      await workRegistry.connect(artist).claimWork(h("w1"), "ipfs://w1");
      const workId = await workRegistry.totalClaims();

      expect(await workRegistry.claimantOf(workId)).to.equal(artist.address);
      expect(await workRegistry.ownerOf(workId)).to.equal(artist.address);
      expect(await workRegistry.isLicensable(workId)).to.equal(false);

      await workRegistry.connect(verifier).verifyWork(workId, h("att"));
      expect(await workRegistry.isLicensable(workId)).to.equal(true);
      expect((await workRegistry.getWork(workId)).status).to.equal(2); // Verified
    });

    it("work token is soulbound", async function () {
      await workRegistry.connect(artist).claimWork(h("w1"), "ipfs://w1");
      const workId = await workRegistry.totalClaims();
      await expect(
        workRegistry
          .connect(artist)
          .transferFrom(artist.address, other.address, workId)
      ).to.be.revertedWithCustomError(workRegistry, "WorkNotTransferable");
    });

    it("dispute -> adjudicate void / reinstate", async function () {
      const workId = await registerVerifiedWork();

      await workRegistry.connect(verifier).disputeWork(workId);
      expect(await workRegistry.isLicensable(workId)).to.equal(false);

      await workRegistry.connect(arbiter).adjudicate(workId, true);
      expect((await workRegistry.getWork(workId)).status).to.equal(4); // Voided
      expect(await workRegistry.isLicensable(workId)).to.equal(false);

      // Reinstatement on a fresh verified claim
      await workRegistry.connect(artist).claimWork(h("w2"), "ipfs://w2");
      const workId2 = await workRegistry.totalClaims();
      await workRegistry.connect(verifier).verifyWork(workId2, h("att2"));
      await workRegistry.connect(verifier).disputeWork(workId2);
      await workRegistry.connect(arbiter).adjudicate(workId2, false);
      expect(await workRegistry.isLicensable(workId2)).to.equal(true);
    });

    it("only verifier can verify, only arbiter can adjudicate", async function () {
      await workRegistry.connect(artist).claimWork(h("w1"), "ipfs://w1");
      const workId = await workRegistry.totalClaims();

      await expect(
        workRegistry.connect(other).verifyWork(workId, h("att"))
      ).to.be.revertedWithCustomError(
        workRegistry,
        "AccessControlUnauthorizedAccount"
      );

      await workRegistry.connect(verifier).verifyWork(workId, h("att"));
      await workRegistry.connect(verifier).disputeWork(workId);
      await expect(
        workRegistry.connect(other).adjudicate(workId, true)
      ).to.be.revertedWithCustomError(
        workRegistry,
        "AccessControlUnauthorizedAccount"
      );
    });
  });

  // -------------------------------------------------------------------
  // LicenseRegistry - issuance rules
  // -------------------------------------------------------------------

  describe("LicenseRegistry - issuance", function () {
    it("refuses to license an unverified work", async function () {
      await workRegistry.connect(artist).claimWork(h("w1"), "ipfs://w1");
      const workId = await workRegistry.totalClaims();

      await expect(
        licenseRegistry.connect(artist).grant(grantParams({ workId }))
      ).to.be.revertedWithCustomError(licenseRegistry, "WorkNotLicensable");
    });

    it("only the claimant can grant", async function () {
      const workId = await registerVerifiedWork();
      await expect(
        licenseRegistry.connect(other).grant(grantParams({ workId }))
      ).to.be.revertedWithCustomError(licenseRegistry, "NotClaimant");
    });

    it("validates references and window", async function () {
      const workId = await registerVerifiedWork();

      // both or neither work reference
      await expect(
        licenseRegistry.connect(artist).grant(grantParams({ workId, worksRoot: h("root") }))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWorkReference");
      await expect(
        licenseRegistry.connect(artist).grant(grantParams({}))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWorkReference");

      // zero hashes
      await expect(
        licenseRegistry.connect(artist).grant(grantParams({ workId, deedHash: ZERO32 }))
      ).to.be.revertedWithCustomError(licenseRegistry, "ZeroHash");

      // bad window
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await expect(
        licenseRegistry
          .connect(artist)
          .grant(grantParams({ workId, validFrom: now + 100, validTo: now + 50 }))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWindow");

      // exclusive must be non-transferable
      await expect(
        licenseRegistry
          .connect(artist)
          .grant(grantParams({ workId, exclusive: true, transferable: true }))
      ).to.be.revertedWithCustomError(
        licenseRegistry,
        "ExclusiveMustBeNonTransferable"
      );
    });

    it("mints the grant and stores the anchored terms", async function () {
      const { workId, tokenId } = await issueSimpleGrant({
        validFrom: 100,
        validTo: 200,
      });

      const g = await licenseRegistry.grantOf(tokenId);
      expect(g.workId).to.equal(workId);
      expect(g.grantor).to.equal(artist.address);
      expect(g.beneficiary).to.equal(artist.address);
      expect(g.deedHash).to.equal(h("deed-1"));
      expect(g.scopeHash).to.equal(h("scope-1"));
      expect(g.holder ?? (await licenseRegistry.ownerOf(tokenId))).to.equal(
        lab.address
      );
      expect(await licenseRegistry.ownerOf(tokenId)).to.equal(lab.address);
      expect(g.status).to.equal(1); // Active
      expect(await licenseRegistry.exists(tokenId)).to.equal(true);
    });

    it("non-transferable grant is locked (EIP-5192) and cannot be transferred", async function () {
      const { tokenId } = await issueSimpleGrant({ transferable: false });

      expect(await licenseRegistry.locked(tokenId)).to.equal(true);

      await expect(
        licenseRegistry
          .connect(lab)
          .transferFrom(lab.address, other.address, tokenId)
      ).to.be.revertedWithCustomError(licenseRegistry, "TokenNotTransferable");
    });

    it("transferable grant can be assigned and history is kept", async function () {
      const { tokenId } = await issueSimpleGrant({ transferable: true });

      expect(await licenseRegistry.locked(tokenId)).to.equal(false);
      await expect(
        licenseRegistry
          .connect(lab)
          .transferFrom(lab.address, other.address, tokenId)
      )
        .to.emit(licenseRegistry, "GrantTransferred")
        .withArgs(tokenId, lab.address, other.address);

      expect(await licenseRegistry.ownerOf(tokenId)).to.equal(other.address);
      // grantor and beneficiary do not change on assignment
      const g = await licenseRegistry.grantOf(tokenId);
      expect(g.grantor).to.equal(artist.address);
      expect(g.beneficiary).to.equal(artist.address);
    });

    it("exclusive grants conflict until revoked", async function () {
      const { workId, tokenId } = await issueSimpleGrant({ exclusive: true });

      await expect(
        licenseRegistry
          .connect(artist)
          .grant(grantParams({ workId, exclusive: true }))
      ).to.be.revertedWithCustomError(licenseRegistry, "ExclusiveConflict");

      await licenseRegistry.connect(artist).revoke(tokenId);
      await expect(
        licenseRegistry.connect(artist).grant(grantParams({ workId, exclusive: true }))
      ).to.not.be.reverted;
    });

    it("supports ERC-4907 and EIP-5192 interfaces", async function () {
      expect(await licenseRegistry.supportsInterface("0xad092b5c")).to.equal(true);
      expect(await licenseRegistry.supportsInterface("0xb45a3c0e")).to.equal(true);
      expect(await licenseRegistry.supportsInterface("0x80ac58cd")).to.equal(true);
    });
  });

  // -------------------------------------------------------------------
  // LicenseRegistry - lifecycle
  // -------------------------------------------------------------------

  describe("LicenseRegistry - lifecycle", function () {
    it("revoke: only grantor, clears active status but keeps the token", async function () {
      const { tokenId } = await issueSimpleGrant();

      await expect(
        licenseRegistry.connect(lab).revoke(tokenId)
      ).to.be.revertedWithCustomError(licenseRegistry, "NotGrantor");

      await expect(licenseRegistry.connect(artist).revoke(tokenId))
        .to.emit(licenseRegistry, "GrantRevoked")
        .withArgs(tokenId, artist.address);

      expect(await licenseRegistry.isActive(tokenId)).to.equal(false);
      expect((await licenseRegistry.grantOf(tokenId)).status).to.equal(2); // Revoked
      expect(await licenseRegistry.ownerOf(tokenId)).to.equal(lab.address);
    });

    it("isActive respects the validity window", async function () {
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      const { tokenId } = await issueSimpleGrant({
        validFrom: now + 100,
        validTo: now + 200,
      });

      expect(await licenseRegistry.isActive(tokenId)).to.equal(false);

      await increaseTime(150);
      expect(await licenseRegistry.isActive(tokenId)).to.equal(true);

      await increaseTime(200);
      expect(await licenseRegistry.isActive(tokenId)).to.equal(false);
    });

    it("wasValidAt answers historical questions", async function () {
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      const { tokenId } = await issueSimpleGrant({
        validFrom: now,
        validTo: now + 1000,
      });

      expect(await licenseRegistry.wasValidAt(tokenId, now + 500)).to.equal(true);
      // validTo is inclusive
      expect(await licenseRegistry.wasValidAt(tokenId, now + 1000)).to.equal(true);
      expect(await licenseRegistry.wasValidAt(tokenId, now + 1001)).to.equal(false);

      await licenseRegistry.connect(artist).revoke(tokenId);
      const revokedTs = (await ethers.provider.getBlock("latest")).timestamp;
      expect(await licenseRegistry.wasValidAt(tokenId, revokedTs - 1)).to.equal(true);
      expect(await licenseRegistry.wasValidAt(tokenId, revokedTs)).to.equal(false);
      // a revoked grant never becomes valid again
      expect(await licenseRegistry.wasValidAt(tokenId, revokedTs + 10)).to.equal(false);
    });

    it("dispute -> void: a forged grant can be invalidated by the arbiter", async function () {
      const { tokenId } = await issueSimpleGrant();
      expect(await licenseRegistry.isAuthorizedUser(tokenId, lab.address)).to.equal(true);

      await licenseRegistry.connect(verifier).dispute(tokenId);
      expect((await licenseRegistry.grantOf(tokenId)).status).to.equal(3); // Disputed
      expect(await licenseRegistry.isActive(tokenId)).to.equal(false);
      expect(await licenseRegistry.isAuthorizedUser(tokenId, lab.address)).to.equal(false);

      await expect(licenseRegistry.connect(arbiter).adjudicate(tokenId, true))
        .to.emit(licenseRegistry, "GrantAdjudicated")
        .withArgs(tokenId, true, arbiter.address);

      expect((await licenseRegistry.grantOf(tokenId)).status).to.equal(4); // Voided
      expect(await licenseRegistry.wasValidAt(tokenId, 1)).to.equal(false);
    });

    it("dispute -> reinstate returns the grant to active", async function () {
      const { tokenId } = await issueSimpleGrant();
      await licenseRegistry.connect(verifier).dispute(tokenId);
      await licenseRegistry.connect(arbiter).adjudicate(tokenId, false);
      expect((await licenseRegistry.grantOf(tokenId)).status).to.equal(1); // Active
      expect(await licenseRegistry.isActive(tokenId)).to.equal(true);
    });

    it("non-active grant cannot be transferred", async function () {
      const { tokenId } = await issueSimpleGrant({ transferable: true });
      await licenseRegistry.connect(artist).revoke(tokenId);
      await expect(
        licenseRegistry
          .connect(lab)
          .transferFrom(lab.address, other.address, tokenId)
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidStatus");
    });

    it("supersede marks the grant replaced", async function () {
      const { tokenId } = await issueSimpleGrant();
      await expect(licenseRegistry.connect(artist).supersede(tokenId))
        .to.emit(licenseRegistry, "GrantSuperseded")
        .withArgs(tokenId, artist.address);
      expect((await licenseRegistry.grantOf(tokenId)).status).to.equal(5); // Superseded
    });
  });

  // -------------------------------------------------------------------
  // ERC-4907 rental
  // -------------------------------------------------------------------

  describe("LicenseRegistry - ERC-4907 rental", function () {
    it("owner can rent out the right until expiry", async function () {
      const { tokenId } = await issueSimpleGrant();
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      const expires = now + 500;

      await expect(licenseRegistry.connect(lab).setUser(tokenId, renter.address, expires))
        .to.emit(licenseRegistry, "UpdateUser")
        .withArgs(tokenId, renter.address, expires);

      expect(await licenseRegistry.userOf(tokenId)).to.equal(renter.address);
      expect(await licenseRegistry.isAuthorizedUser(tokenId, renter.address)).to.equal(true);
      expect(await licenseRegistry.isAuthorizedUser(tokenId, lab.address)).to.equal(true);

      await increaseTime(600);
      expect(await licenseRegistry.userOf(tokenId)).to.equal(ethers.ZeroAddress);
      expect(await licenseRegistry.isAuthorizedUser(tokenId, renter.address)).to.equal(false);
    });

    it("only the holder or approved can set the user", async function () {
      const { tokenId } = await issueSimpleGrant();
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await expect(
        licenseRegistry.connect(other).setUser(tokenId, renter.address, now + 500)
      ).to.be.revertedWithCustomError(licenseRegistry, "NotAuthorized");
    });

    it("transfer clears the renter", async function () {
      const { tokenId } = await issueSimpleGrant({ transferable: true });
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await licenseRegistry.connect(lab).setUser(tokenId, renter.address, now + 500);
      expect(await licenseRegistry.userOf(tokenId)).to.equal(renter.address);

      await licenseRegistry
        .connect(lab)
        .transferFrom(lab.address, other.address, tokenId);
      expect(await licenseRegistry.userOf(tokenId)).to.equal(ethers.ZeroAddress);
    });

    it("cannot set a user on a revoked grant", async function () {
      const { tokenId } = await issueSimpleGrant();
      await licenseRegistry.connect(artist).revoke(tokenId);
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await expect(
        licenseRegistry.connect(lab).setUser(tokenId, renter.address, now + 500)
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidStatus");
    });
  });

  // -------------------------------------------------------------------
  // Collective Merkle grants
  // -------------------------------------------------------------------

  describe("LicenseRegistry - collective Merkle grants", function () {
    const leafFor = (id) =>
      ethers.keccak256(
        ethers.keccak256(
          ethers.AbiCoder.defaultAbiCoder().encode(["uint256"], [id])
        )
      );

    function buildTree(ids) {
      const leaves = ids.map(leafFor);
      const sorted = [...leaves].sort((a, b) => (a < b ? -1 : 1));
      const root = ethers.keccak256(
        ethers.concat([sorted[0], sorted[1]])
      );
      return { root, leaves };
    }

    it("covers a work by Merkle proof", async function () {
      const { root, leaves } = buildTree([7, 9]);

      await licenseRegistry.connect(artist).grant(
        grantParams({
          workId: 0,
          worksRoot: root,
          holder: lab.address,
          beneficiary: artist.address,
        })
      );
      const tokenId = await licenseRegistry.totalGrants();

      const proofFor7 = [leaves[1]];
      expect(await licenseRegistry.isWorkCovered(tokenId, 7, proofFor7)).to.equal(true);
      expect(await licenseRegistry.isWorkCovered(tokenId, 8, proofFor7)).to.equal(false);

      const g = await licenseRegistry.grantOf(tokenId);
      expect(g.worksRoot).to.equal(root);
      expect(g.workId).to.equal(0);
    });

    it("single-work grant covers only that work", async function () {
      const { workId, tokenId } = await issueSimpleGrant();
      expect(await licenseRegistry.isWorkCovered(tokenId, workId, [])).to.equal(true);
      expect(await licenseRegistry.isWorkCovered(tokenId, workId + 1n, [])).to.equal(false);
    });

    it("collective grant cannot be exclusive", async function () {
      const { root } = buildTree([7, 9]);
      await expect(
        licenseRegistry.connect(artist).grant(
          grantParams({
            workId: 0,
            worksRoot: root,
            exclusive: true,
          })
        )
      ).to.be.revertedWithCustomError(licenseRegistry, "ExclusiveRequiresWork");
    });
  });

  // -------------------------------------------------------------------
  // ModelRegistry
  // -------------------------------------------------------------------

  describe("ModelRegistry", function () {
    it("publishes a manifest and declares held licenses", async function () {
      const { tokenId } = await issueSimpleGrant();

      await expect(modelRegistry.connect(lab).publish(h("manifest-1"), "ipfs://m1"))
        .to.emit(modelRegistry, "ManifestPublished")
        .withArgs(1, lab.address, h("manifest-1"), "ipfs://m1");

      const manifestId = await modelRegistry.totalManifests();
      const m = await modelRegistry.getManifest(manifestId);
      expect(m.operator).to.equal(lab.address);
      expect(m.active).to.equal(true);

      await expect(modelRegistry.connect(lab).declareLicenses(manifestId, [tokenId]))
        .to.emit(modelRegistry, "LicenseDeclared")
        .withArgs(manifestId, tokenId);

      expect(await modelRegistry.linkedLicenses(manifestId)).to.deep.equal([tokenId]);

      await expect(
        modelRegistry.connect(lab).declareLicenses(manifestId, [tokenId])
      ).to.be.revertedWithCustomError(modelRegistry, "AlreadyDeclared");
    });

    it("rejects declaring a license the operator does not hold", async function () {
      const { tokenId } = await issueSimpleGrant();
      await modelRegistry.connect(lab).publish(h("manifest-1"), "ipfs://m1");
      const manifestId = await modelRegistry.totalManifests();

      await expect(
        modelRegistry.connect(other).declareLicenses(manifestId, [tokenId])
      ).to.be.revertedWithCustomError(modelRegistry, "NotOperator");
    });

    it("rejects declaring someone else's license even from the operator", async function () {
      // grant held by `other`, manifest owned by `lab` -> declared by lab is not held
      const workId = await registerVerifiedWork();
      await licenseRegistry
        .connect(artist)
        .grant(grantParams({ workId, holder: other.address }));
      const tokenId = await licenseRegistry.totalGrants();

      await modelRegistry.connect(lab).publish(h("manifest-1"), "ipfs://m1");
      const manifestId = await modelRegistry.totalManifests();
      await expect(
        modelRegistry.connect(lab).declareLicenses(manifestId, [tokenId])
      ).to.be.revertedWithCustomError(modelRegistry, "LicenseNotHeld");
    });

    it("declaring a revoked license is rejected", async function () {
      const { tokenId } = await issueSimpleGrant();
      await licenseRegistry.connect(artist).revoke(tokenId);

      await modelRegistry.connect(lab).publish(h("manifest-1"), "ipfs://m1");
      const manifestId = await modelRegistry.totalManifests();
      await expect(
        modelRegistry.connect(lab).declareLicenses(manifestId, [tokenId])
      ).to.be.revertedWithCustomError(modelRegistry, "LicenseNotHeld");
    });

    it("auditor attests coverage; update invalidates the previous opinion", async function () {
      const { tokenId } = await issueSimpleGrant();
      await modelRegistry.connect(lab).publish(h("manifest-1"), "ipfs://m1");
      const manifestId = await modelRegistry.totalManifests();
      await modelRegistry.connect(lab).declareLicenses(manifestId, [tokenId]);

      await expect(
        modelRegistry.connect(other).attestCoverage(manifestId, h("coverage-1"))
      ).to.be.revertedWithCustomError(
        modelRegistry,
        "AccessControlUnauthorizedAccount"
      );

      await modelRegistry.connect(verifier).attestCoverage(manifestId, h("coverage-1"));
      expect((await modelRegistry.getManifest(manifestId)).coverageUid).to.equal(
        h("coverage-1")
      );

      await modelRegistry.connect(lab).update(manifestId, h("manifest-2"), "ipfs://m2");
      expect((await modelRegistry.getManifest(manifestId)).coverageUid).to.equal(ZERO32);
    });
  });

  // -------------------------------------------------------------------
  // Standing offers (LicenseRegistry)
  // -------------------------------------------------------------------

  describe("LicenseRegistry - standing offers", function () {
    it("publishes an offer; anyone can accept and pay the beneficiary to mint a grant", async function () {
      const workId = await registerVerifiedWork();
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      const price = 500n * 10n ** 6n;

      await expect(
        licenseRegistry.connect(artist).createOffer(
          offerParams({
            token: usdcAddr,
            workId,
            price,
            beneficiary: other.address,
            licenseValidTo: now + 1000,
          })
        )
      )
        .to.emit(licenseRegistry, "OfferCreated")
        .withArgs(1, artist.address, workId, price);

      const offerId = await licenseRegistry.totalOffers();
      expect(offerId).to.equal(1n);

      await usdc.mint(lab.address, price);
      await usdc
        .connect(lab)
        .approve(await licenseRegistry.getAddress(), price);

      await expect(licenseRegistry.connect(lab).acceptOffer(offerId))
        .to.emit(licenseRegistry, "OfferAccepted")
        .withArgs(offerId, lab.address, 1, price);

      const tokenId = 1n;
      const g = await licenseRegistry.grantOf(tokenId);
      expect(g.workId).to.equal(workId);
      expect(g.grantor).to.equal(artist.address);
      expect(g.beneficiary).to.equal(other.address);
      expect(g.deedHash).to.equal(h("deed-offer"));
      expect(g.scopeHash).to.equal(h("scope-offer"));
      expect(g.validTo).to.equal(now + 1000);
      expect(g.status).to.equal(1); // Active
      expect(await licenseRegistry.ownerOf(tokenId)).to.equal(lab.address);

      // upfront price went straight to the beneficiary
      expect(await usdc.balanceOf(other.address)).to.equal(price);
      expect(await usdc.balanceOf(lab.address)).to.equal(0n);
      expect(await usdc.balanceOf(await licenseRegistry.getAddress())).to.equal(0n);

      const o = await licenseRegistry.offerOf(offerId);
      expect(o.status).to.equal(2); // Accepted
      expect(o.acceptedBy).to.equal(lab.address);
      expect(o.acceptedGrantTokenId).to.equal(tokenId);

      await expect(
        licenseRegistry.connect(other).acceptOffer(offerId)
      ).to.be.revertedWithCustomError(licenseRegistry, "OfferNotOpen");
    });

    it("a free offer needs no payment and defaults the beneficiary to the grantor", async function () {
      const workId = await registerVerifiedWork();
      await licenseRegistry.connect(artist).createOffer(offerParams({ workId }));
      const offerId = await licenseRegistry.totalOffers();

      await licenseRegistry.connect(lab).acceptOffer(offerId);
      const g = await licenseRegistry.grantOf(1);
      expect(g.beneficiary).to.equal(artist.address);
      expect(await licenseRegistry.ownerOf(1)).to.equal(lab.address);
    });

    it("validates offers at creation", async function () {
      const workId = await registerVerifiedWork();
      const now = (await ethers.provider.getBlock("latest")).timestamp;

      // only the verified claimant
      await expect(
        licenseRegistry.connect(other).createOffer(offerParams({ workId }))
      ).to.be.revertedWithCustomError(licenseRegistry, "NotClaimant");

      await workRegistry.connect(artist).claimWork(h("unverified"), "ipfs://u");
      const unverifiedId = await workRegistry.totalClaims();
      await expect(
        licenseRegistry.connect(artist).createOffer(offerParams({ workId: unverifiedId }))
      ).to.be.revertedWithCustomError(licenseRegistry, "WorkNotLicensable");

      await expect(
        licenseRegistry.connect(artist).createOffer(offerParams({}))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWorkReference");

      await expect(
        licenseRegistry
          .connect(artist)
          .createOffer(offerParams({ workId, worksRoot: h("root") }))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWorkReference");

      await expect(
        licenseRegistry.connect(artist).createOffer(offerParams({ workId, deedHash: ZERO32 }))
      ).to.be.revertedWithCustomError(licenseRegistry, "ZeroHash");

      await expect(
        licenseRegistry
          .connect(artist)
          .createOffer(offerParams({ workId, exclusive: true, transferable: true }))
      ).to.be.revertedWithCustomError(
        licenseRegistry,
        "ExclusiveMustBeNonTransferable"
      );

      await expect(
        licenseRegistry
          .connect(artist)
          .createOffer(offerParams({ workId, price: 100, token: ethers.ZeroAddress }))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidPrice");

      await expect(
        licenseRegistry
          .connect(artist)
          .createOffer(offerParams({ workId, offerExpiresAt: now - 1 }))
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidExpiry");

      await expect(
        licenseRegistry
          .connect(artist)
          .createOffer(
            offerParams({ workId, licenseValidFrom: now + 100, licenseValidTo: now + 50 })
          )
      ).to.be.revertedWithCustomError(licenseRegistry, "InvalidWindow");
    });

    it("grantor can cancel, and a cancelled offer cannot be accepted", async function () {
      const workId = await registerVerifiedWork();
      await licenseRegistry.connect(artist).createOffer(offerParams({ workId }));
      const offerId = await licenseRegistry.totalOffers();

      await expect(
        licenseRegistry.connect(other).cancelOffer(offerId)
      ).to.be.revertedWithCustomError(licenseRegistry, "NotOfferGrantor");

      await expect(licenseRegistry.connect(artist).cancelOffer(offerId))
        .to.emit(licenseRegistry, "OfferCancelled")
        .withArgs(offerId, artist.address);

      expect((await licenseRegistry.offerOf(offerId)).status).to.equal(3); // Cancelled
      await expect(
        licenseRegistry.connect(lab).acceptOffer(offerId)
      ).to.be.revertedWithCustomError(licenseRegistry, "OfferNotOpen");
    });

    it("an expired offer cannot be accepted", async function () {
      const workId = await registerVerifiedWork();
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await licenseRegistry
        .connect(artist)
        .createOffer(offerParams({ workId, offerExpiresAt: now + 100 }));
      const offerId = await licenseRegistry.totalOffers();

      await increaseTime(200);
      await expect(
        licenseRegistry.connect(lab).acceptOffer(offerId)
      ).to.be.revertedWithCustomError(licenseRegistry, "OfferExpired");
    });

    it("acceptance fails if the work was voided after the offer was published", async function () {
      const workId = await registerVerifiedWork();
      await licenseRegistry.connect(artist).createOffer(offerParams({ workId }));
      const offerId = await licenseRegistry.totalOffers();

      await workRegistry.connect(verifier).disputeWork(workId);
      await workRegistry.connect(arbiter).adjudicate(workId, true);

      await expect(
        licenseRegistry.connect(lab).acceptOffer(offerId)
      ).to.be.revertedWithCustomError(licenseRegistry, "WorkNotLicensable");
    });

    it("supports collective (Merkle-root) offers", async function () {
      await licenseRegistry.connect(artist).createOffer(
        offerParams({ workId: 0, worksRoot: h("collective-root") })
      );
      const offerId = await licenseRegistry.totalOffers();

      await licenseRegistry.connect(lab).acceptOffer(offerId);
      const g = await licenseRegistry.grantOf(1);
      expect(g.worksRoot).to.equal(h("collective-root"));
      expect(g.workId).to.equal(0);
    });

    it("exclusive offers respect the single-exclusive rule", async function () {
      const workId = await registerVerifiedWork();
      await licenseRegistry
        .connect(artist)
        .createOffer(offerParams({ workId, exclusive: true }));
      await licenseRegistry
        .connect(artist)
        .createOffer(offerParams({ workId, exclusive: true }));
      const [offerA, offerB] = [1n, 2n];

      await licenseRegistry.connect(lab).acceptOffer(offerA);
      await expect(
        licenseRegistry.connect(other).acceptOffer(offerB)
      ).to.be.revertedWithCustomError(licenseRegistry, "ExclusiveConflict");
    });
  });

  // -------------------------------------------------------------------
  // RoyaltyVault
  // -------------------------------------------------------------------

  describe("RoyaltyVault", function () {
    it("credits 100% of a metered payment to the beneficiary and lets them withdraw", async function () {
      const { tokenId } = await issueSimpleGrant();

      const amount = 1_000n * 10n ** 6n; // 1000 mUSDC

      await usdc.mint(lab.address, amount);
      await usdc.connect(lab).approve(await vault.getAddress(), amount);

      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await expect(
        vault
          .connect(lab)
          .payLicense(tokenId, amount, now - 30 * 86400, now, 1_000_000, h("report-1"))
      )
        .to.emit(vault, "UsagePaid")
        .withArgs(
          tokenId,
          lab.address,
          artist.address,
          amount,
          now - 30 * 86400,
          now,
          1_000_000,
          h("report-1")
        );

      expect(await vault.accrued(artist.address)).to.equal(amount);
      expect(await vault.totalPaid(tokenId)).to.equal(amount);
      expect(await vault.totalUnits(tokenId)).to.equal(1_000_000);
      expect(await vault.reportCount(tokenId)).to.equal(1);

      await expect(vault.connect(artist).withdraw())
        .to.emit(vault, "Withdrawn")
        .withArgs(artist.address, amount);
      expect(await usdc.balanceOf(artist.address)).to.equal(amount);
      expect(await vault.accrued(artist.address)).to.equal(0);
    });

    it("rejects zero amounts, bad periods and unknown licenses", async function () {
      const { tokenId } = await issueSimpleGrant();
      const now = (await ethers.provider.getBlock("latest")).timestamp;

      await expect(
        vault.connect(lab).payLicense(tokenId, 0, now - 10, now, 1, h("r"))
      ).to.be.revertedWithCustomError(vault, "ZeroAmount");

      await expect(
        vault.connect(lab).payLicense(tokenId, 100, now, now - 1, 1, h("r"))
      ).to.be.revertedWithCustomError(vault, "InvalidPeriod");

      await expect(
        vault.connect(lab).payLicense(999, 100, now - 10, now, 1, h("r"))
      ).to.be.revertedWithCustomError(vault, "UnknownLicense");
    });

    it("pays the beneficiary, not the grantor (e.g. a collective payout address)", async function () {
      const workId = await registerVerifiedWork();
      await licenseRegistry.connect(artist).grant(
        grantParams({
          workId,
          beneficiary: other.address,
        })
      );
      const tokenId = await licenseRegistry.totalGrants();

      await usdc.mint(lab.address, 10_000n);
      await usdc.connect(lab).approve(await vault.getAddress(), 10_000n);
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await vault.connect(lab).payLicense(tokenId, 10_000n, now - 100, now, 50, h("r"));

      expect(await vault.accrued(other.address)).to.equal(10_000n);
      expect(await vault.accrued(artist.address)).to.equal(0);
    });

    it("has no protocol fee and no admin", async function () {
      expect(vault.feeBps).to.equal(undefined);
      const { tokenId } = await issueSimpleGrant();
      await usdc.mint(lab.address, 1_000n);
      await usdc.connect(lab).approve(await vault.getAddress(), 1_000n);
      const now = (await ethers.provider.getBlock("latest")).timestamp;
      await vault.connect(lab).payLicense(tokenId, 1_000n, now - 1, now, 10, h("r"));
      expect(await vault.accrued(artist.address)).to.equal(1_000n);
    });
  });
});
