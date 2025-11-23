const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("ServiceManager", function () {
  let serviceManager;
  let sptToken;
  let owner, provider, user1, user2;

  beforeEach(async () => {
    [owner, provider, user1, user2] = await ethers.getSigners();

    // Deploy ScholarPoint
    const Token = await ethers.getContractFactory("ScholarPoint");
    sptToken = await Token.deploy(ethers.utils.parseEther("1000000"));

    // Deploy ServiceManager
    const SM = await ethers.getContractFactory("ServiceManager");
    serviceManager = await SM.deploy(sptToken.address);

    // Add ServiceManager as burner
    await sptToken.addBurner(serviceManager.address);

    // Add service provider
    await serviceManager.addServiceProvider(provider.address);

    // Mint tokens to users for testing
    await sptToken.addMinter(owner.address);
    await sptToken.mint(user1.address, ethers.utils.parseEther("1000"));
    await sptToken.mint(user2.address, ethers.utils.parseEther("500"));
  });

  // ============================
  // DEPLOYMENT
  // ============================
  it("should deploy with correct initial values", async () => {
    expect(await serviceManager.sptToken()).to.equal(sptToken.address);
    expect(await serviceManager.serviceCosts(0)).to.equal(
      ethers.utils.parseEther("5")
    ); // AI_FEEDBACK
    expect(await serviceManager.serviceCosts(6)).to.equal(
      ethers.utils.parseEther("30")
    ); // AD_FREE_MONTH
  });

  // ============================
  // SERVICE PROVIDER MANAGEMENT
  // ============================
  it("owner can add and remove service provider", async () => {
    await serviceManager.addServiceProvider(user1.address);
    expect(await serviceManager.serviceProviders(user1.address)).to.equal(true);

    await serviceManager.removeServiceProvider(user1.address);
    expect(await serviceManager.serviceProviders(user1.address)).to.equal(
      false
    );
  });

  it("non-owner cannot add service provider", async () => {
    await expect(
      serviceManager.connect(user1).addServiceProvider(user2.address)
    ).to.be.reverted;
  });

  // ============================
  // SERVICE PURCHASE
  // ============================
  it("user can purchase service with sufficient balance", async () => {
    const serviceType = 0; // AI_FEEDBACK
    const cost = await serviceManager.serviceCosts(serviceType);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager.connect(user1).purchaseService(serviceType, 30);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(await serviceManager.totalBurned(user1.address)).to.equal(cost);
    expect(
      await serviceManager.hasActiveService(user1.address, serviceType)
    ).to.equal(true);
  });

  it("cannot purchase service with insufficient balance", async () => {
    // User2 has 500 SPT, but let's try to buy something more expensive
    // First, drain user2's balance
    await sptToken
      .connect(user2)
      .transfer(owner.address, ethers.utils.parseEther("500"));

    await expect(
      serviceManager.connect(user2).purchaseService(0, 30) // Even cheapest service
    ).to.be.revertedWith("SM: Insufficient SPT balance");
  });

  it("permanent service purchase works correctly", async () => {
    await serviceManager.connect(user1).purchaseService(5, 0); // CUSTOM_BADGE, permanent

    const expiry = await serviceManager.getServiceExpiry(user1.address, 5);
    expect(expiry).to.equal(ethers.constants.MaxUint256);
    expect(await serviceManager.hasActiveService(user1.address, 5)).to.equal(
      true
    );
  });

  it("time-limited service purchase works correctly", async () => {
    const durationDays = 30;
    await serviceManager.connect(user1).purchaseService(6, durationDays); // AD_FREE_MONTH

    const expiry = await serviceManager.getServiceExpiry(user1.address, 6);
    const expectedExpiry =
      (await ethers.provider.getBlock("latest")).timestamp +
      durationDays * 86400;

    expect(expiry).to.be.closeTo(expectedExpiry, 10); // Allow 10 second variance
    expect(await serviceManager.hasActiveService(user1.address, 6)).to.equal(
      true
    );
  });

  // ============================
  // SERVICE PROVIDER ACTIONS
  // ============================
  it("provider can grant service without burning", async () => {
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager
      .connect(provider)
      .grantService(user1.address, 0, 30, false);

    expect(await sptToken.balanceOf(user1.address)).to.equal(initialBalance);
    expect(await serviceManager.hasActiveService(user1.address, 0)).to.equal(
      true
    );
  });

  it("provider can grant service with burning", async () => {
    const cost = await serviceManager.serviceCosts(1);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager
      .connect(provider)
      .grantService(user1.address, 1, 30, true);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(await serviceManager.hasActiveService(user1.address, 1)).to.equal(
      true
    );
  });

  it("provider can consume one-time service", async () => {
    const cost = await serviceManager.serviceCosts(0);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager.connect(provider).consumeService(user1.address, 0);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(await serviceManager.serviceBurnTotals(0)).to.equal(cost);
  });

  it("non-provider cannot grant service", async () => {
    await expect(
      serviceManager.connect(user1).grantService(user2.address, 0, 30, false)
    ).to.be.revertedWith("SM: Caller not authorized");
  });

  // ============================
  // ADMIN FUNCTIONS
  // ============================
  it("owner can update service cost", async () => {
    const newCost = ethers.utils.parseEther("99");
    await serviceManager.setServiceCost(0, newCost);
    expect(await serviceManager.serviceCosts(0)).to.equal(newCost);
  });

  it("owner can batch update service costs", async () => {
    const serviceTypes = [0, 1, 2];
    const newCosts = [
      ethers.utils.parseEther("10"),
      ethers.utils.parseEther("20"),
      ethers.utils.parseEther("30"),
    ];

    await serviceManager.batchSetServiceCosts(serviceTypes, newCosts);

    expect(await serviceManager.serviceCosts(0)).to.equal(newCosts[0]);
    expect(await serviceManager.serviceCosts(1)).to.equal(newCosts[1]);
    expect(await serviceManager.serviceCosts(2)).to.equal(newCosts[2]);
  });

  it("owner can extend service", async () => {
    await serviceManager.connect(user1).purchaseService(6, 30);
    const initialExpiry = await serviceManager.getServiceExpiry(
      user1.address,
      6
    );

    await serviceManager.extendService(user1.address, 6, 30);

    const newExpiry = await serviceManager.getServiceExpiry(user1.address, 6);
    expect(newExpiry).to.be.gt(initialExpiry);
  });

  it("owner can revoke service", async () => {
    await serviceManager.connect(user1).purchaseService(0, 30);
    expect(await serviceManager.hasActiveService(user1.address, 0)).to.equal(
      true
    );

    await serviceManager.revokeService(user1.address, 0);
    expect(await serviceManager.hasActiveService(user1.address, 0)).to.equal(
      false
    );
  });

  // ============================
  // VIEW FUNCTIONS
  // ============================
  it("getRemainingDays returns correct value", async () => {
    await serviceManager.connect(user1).purchaseService(6, 30);
    const remaining = await serviceManager.getRemainingDays(user1.address, 6);
    expect(remaining).to.be.closeTo(30, 1); // Allow 1 day variance
  });

  it("getUserActiveServices returns correct services", async () => {
    await serviceManager.connect(user1).purchaseService(0, 30);
    await serviceManager.connect(user1).purchaseService(1, 30);

    const [activeServices, expiries] =
      await serviceManager.getUserActiveServices(user1.address);
    expect(activeServices.length).to.equal(2);
    expect(activeServices[0]).to.equal(0);
    expect(activeServices[1]).to.equal(1);
  });

  it("getTotalPurchases returns correct count", async () => {
    await serviceManager.connect(user1).purchaseService(0, 30);
    await serviceManager.connect(user1).purchaseService(1, 30);

    expect(await serviceManager.getTotalPurchases()).to.equal(2);
  });

  it("getUserPurchases returns user's purchase history", async () => {
    await serviceManager.connect(user1).purchaseService(0, 30);
    await serviceManager.connect(user1).purchaseService(1, 30);

    const purchases = await serviceManager.getUserPurchases(user1.address, 10);
    expect(purchases.length).to.equal(2);
    expect(purchases[0].user).to.equal(user1.address);
  });

  it("getBurnStats returns correct statistics", async () => {
    await serviceManager.connect(user1).purchaseService(0, 30);

    const [totalGlobal, serviceTypeBurns] = await serviceManager.getBurnStats();
    const cost = await serviceManager.serviceCosts(0);

    expect(totalGlobal).to.equal(cost);
    expect(serviceTypeBurns[0]).to.equal(0); // Not tracked in purchaseService
  });

  it("canAffordService returns correct value", async () => {
    expect(await serviceManager.canAffordService(user1.address, 0)).to.equal(
      true
    );

    // User2 has 500 SPT, CUSTOM_BADGE costs 50 SPT, so user2 CAN afford it
    expect(await serviceManager.canAffordService(user2.address, 5)).to.equal(
      true
    );

    // Drain user2's balance to test false case
    await sptToken
      .connect(user2)
      .transfer(owner.address, ethers.utils.parseEther("500"));
    expect(await serviceManager.canAffordService(user2.address, 5)).to.equal(
      false
    );
  });

  it("getUserBalance returns correct balance", async () => {
    expect(await serviceManager.getUserBalance(user1.address)).to.equal(
      ethers.utils.parseEther("1000")
    );
  });

  // ============================
  // BURN TRACKING
  // ============================
  it("tracks global burn correctly", async () => {
    const cost1 = await serviceManager.serviceCosts(0);
    const cost2 = await serviceManager.serviceCosts(1);

    await serviceManager.connect(user1).purchaseService(0, 30);
    await serviceManager.connect(user1).purchaseService(1, 30);

    expect(await serviceManager.globalTotalBurned()).to.equal(cost1.add(cost2));
  });

  it("tracks user burn correctly", async () => {
    const cost = await serviceManager.serviceCosts(0);

    await serviceManager.connect(user1).purchaseService(0, 30);
    await serviceManager.connect(user1).purchaseService(0, 30);

    expect(await serviceManager.totalBurned(user1.address)).to.equal(
      cost.mul(2)
    );
  });
});
