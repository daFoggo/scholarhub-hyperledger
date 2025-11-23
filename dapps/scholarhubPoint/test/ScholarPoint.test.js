const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("ScholarPoint", function () {
  let scholarPoint;
  let owner, addr1, addr2;

  beforeEach(async function () {
    [owner, addr1, addr2] = await ethers.getSigners();

    const ScholarPoint = await ethers.getContractFactory("ScholarPoint");
    scholarPoint = await ScholarPoint.deploy(
      ethers.utils.parseEther("1000000")
    );
  });

  it("should deploy correctly with initial parameters", async function () {
    expect(await scholarPoint.name()).to.equal("ScholarPoint");
    expect(await scholarPoint.symbol()).to.equal("SPT");
    expect(await scholarPoint.maxSupply()).to.equal(
      ethers.utils.parseEther("1000000")
    );
    expect(await scholarPoint.transfersRestricted()).to.equal(true);
  });

  it("owner can add and remove minter", async function () {
    await scholarPoint.addMinter(addr1.address);
    expect(await scholarPoint.isMinter(addr1.address)).to.equal(true);

    await scholarPoint.removeMinter(addr1.address);
    expect(await scholarPoint.isMinter(addr1.address)).to.equal(false);
  });

  it("non-owner cannot add minter", async function () {
    await expect(scholarPoint.connect(addr1).addMinter(addr2.address)).to.be
      .reverted;
  });

  it("owner can add and remove burner", async function () {
    await scholarPoint.addBurner(addr1.address);
    expect(await scholarPoint.isBurner(addr1.address)).to.equal(true);

    await scholarPoint.removeBurner(addr1.address);
    expect(await scholarPoint.isBurner(addr1.address)).to.equal(false);
  });

  it("authorized minter can mint within max supply", async function () {
    await scholarPoint.addMinter(addr1.address);

    await scholarPoint
      .connect(addr1)
      .mint(addr2.address, ethers.utils.parseEther("100"));
    expect(await scholarPoint.balanceOf(addr2.address)).to.equal(
      ethers.utils.parseEther("100")
    );
  });

  it("cannot mint beyond max supply", async function () {
    await scholarPoint.addMinter(addr1.address);

    await expect(
      scholarPoint
        .connect(addr1)
        .mint(addr2.address, ethers.utils.parseEther("2000000"))
    ).to.be.revertedWith("SPT: Exceeds max supply");
  });

  it("non-minter cannot mint", async function () {
    await expect(
      scholarPoint
        .connect(addr1)
        .mint(addr2.address, ethers.utils.parseEther("100"))
    ).to.be.revertedWith("SPT: Caller is not a minter");
  });

  it("authorized burner can burn from another account", async function () {
    await scholarPoint.addMinter(owner.address);
    await scholarPoint.mint(addr1.address, ethers.utils.parseEther("100"));

    await scholarPoint.addBurner(addr2.address);
    await scholarPoint
      .connect(addr2)
      .burnFrom(addr1.address, ethers.utils.parseEther("50"));

    expect(await scholarPoint.balanceOf(addr1.address)).to.equal(
      ethers.utils.parseEther("50")
    );
  });

  it("user can self-burn", async function () {
    await scholarPoint.addMinter(owner.address);
    await scholarPoint.mint(addr1.address, ethers.utils.parseEther("100"));

    await scholarPoint.connect(addr1).burn(ethers.utils.parseEther("30"));
    expect(await scholarPoint.balanceOf(addr1.address)).to.equal(
      ethers.utils.parseEther("70")
    );
  });

  it("should restrict transfers when enabled", async function () {
    await scholarPoint.addMinter(owner.address);
    await scholarPoint.mint(addr1.address, ethers.utils.parseEther("100"));

    await expect(
      scholarPoint
        .connect(addr1)
        .transfer(addr2.address, ethers.utils.parseEther("10"))
    ).to.be.revertedWith("SPT: Transfers restricted to whitelisted recipients");
  });

  it("owner can disable transfer restrictions", async function () {
    await scholarPoint.addMinter(owner.address);
    await scholarPoint.mint(addr1.address, ethers.utils.parseEther("100"));

    await scholarPoint.setTransfersRestricted(false);

    await scholarPoint
      .connect(addr1)
      .transfer(addr2.address, ethers.utils.parseEther("10"));
    expect(await scholarPoint.balanceOf(addr2.address)).to.equal(
      ethers.utils.parseEther("10")
    );
  });

  it("should allow updating max supply", async function () {
    await scholarPoint.setMaxSupply(ethers.utils.parseEther("2000000"));
    expect(await scholarPoint.maxSupply()).to.equal(
      ethers.utils.parseEther("2000000")
    );
  });

  it("remainingSupply() should reflect correctly", async function () {
    await scholarPoint.addMinter(owner.address);
    await scholarPoint.mint(addr1.address, ethers.utils.parseEther("100"));

    const remaining = await scholarPoint.remainingSupply();
    expect(remaining).to.equal(ethers.utils.parseEther("999900"));
  });
});
