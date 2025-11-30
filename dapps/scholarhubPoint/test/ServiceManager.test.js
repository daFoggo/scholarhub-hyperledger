const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("ServiceManager", function () {
  let serviceManager;
  let sptToken;
  let owner, provider, user1, user2;

  // ServiceType enum
  const ServiceType = {
    AI_RECOMMENDATION: 0,
    AI_PROFILE_MATCHING: 1
  };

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
    expect(await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION)).to.equal(
      ethers.utils.parseEther("3")
    );
    expect(await serviceManager.serviceCosts(ServiceType.AI_PROFILE_MATCHING)).to.equal(
      ethers.utils.parseEther("5")
    );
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
  it("user can purchase AI_RECOMMENDATION with sufficient balance", async () => {
    const serviceType = ServiceType.AI_RECOMMENDATION;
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

  it("user can purchase AI_PROFILE_MATCHING with sufficient balance", async () => {
    const serviceType = ServiceType.AI_PROFILE_MATCHING;
    const cost = await serviceManager.serviceCosts(serviceType);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager.connect(user1).purchaseService(serviceType, 30);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(await serviceManager.totalBurned(user1.address)).to.equal(cost);
  });

  it("cannot purchase service with insufficient balance", async () => {
    await sptToken
      .connect(user2)
      .transfer(owner.address, ethers.utils.parseEther("500"));

    await expect(
      serviceManager.connect(user2).purchaseService(ServiceType.AI_RECOMMENDATION, 30)
    ).to.be.revertedWith("SM: Insufficient SPT balance");
  });

  it("permanent service purchase works correctly", async () => {
    await serviceManager.connect(user1).purchaseService(ServiceType.AI_RECOMMENDATION, 0);

    const expiry = await serviceManager.getServiceExpiry(
      user1.address, 
      ServiceType.AI_RECOMMENDATION
    );
    expect(expiry).to.equal(ethers.constants.MaxUint256);
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_RECOMMENDATION)
    ).to.equal(true);
  });

  it("time-limited service purchase works correctly", async () => {
    const durationDays = 30;
    await serviceManager.connect(user1).purchaseService(
      ServiceType.AI_PROFILE_MATCHING, 
      durationDays
    );

    const expiry = await serviceManager.getServiceExpiry(
      user1.address, 
      ServiceType.AI_PROFILE_MATCHING
    );
    const expectedExpiry =
      (await ethers.provider.getBlock("latest")).timestamp +
      durationDays * 86400;

    expect(expiry).to.be.closeTo(expectedExpiry, 10);
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_PROFILE_MATCHING)
    ).to.equal(true);
  });

  // ============================
  // SERVICE PROVIDER ACTIONS
  // ============================
  it("provider can grant service without burning", async () => {
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager
      .connect(provider)
      .grantService(user1.address, ServiceType.AI_RECOMMENDATION, 30, false);

    expect(await sptToken.balanceOf(user1.address)).to.equal(initialBalance);
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_RECOMMENDATION)
    ).to.equal(true);
  });

  it("provider can grant service with burning", async () => {
    const cost = await serviceManager.serviceCosts(ServiceType.AI_PROFILE_MATCHING);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager
      .connect(provider)
      .grantService(user1.address, ServiceType.AI_PROFILE_MATCHING, 30, true);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_PROFILE_MATCHING)
    ).to.equal(true);
  });

  it("provider can consume one-time service", async () => {
    const cost = await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION);
    const initialBalance = await sptToken.balanceOf(user1.address);

    await serviceManager
      .connect(provider)
      .consumeService(user1.address, ServiceType.AI_RECOMMENDATION);

    expect(await sptToken.balanceOf(user1.address)).to.equal(
      initialBalance.sub(cost)
    );
    expect(await serviceManager.serviceBurnTotals(ServiceType.AI_RECOMMENDATION)).to.equal(
      cost
    );
  });

  it("non-provider cannot grant service", async () => {
    await expect(
      serviceManager
        .connect(user1)
        .grantService(user2.address, ServiceType.AI_RECOMMENDATION, 30, false)
    ).to.be.revertedWith("SM: Caller not authorized");
  });

  // ============================
  // ADMIN FUNCTIONS
  // ============================
  it("owner can update service cost", async () => {
    const newCost = ethers.utils.parseEther("99");
    await serviceManager.setServiceCost(ServiceType.AI_RECOMMENDATION, newCost);
    expect(await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION)).to.equal(
      newCost
    );
  });

  it("owner can batch update service costs", async () => {
    const serviceTypes = [ServiceType.AI_RECOMMENDATION, ServiceType.AI_PROFILE_MATCHING];
    const newCosts = [
      ethers.utils.parseEther("10"),
      ethers.utils.parseEther("20")
    ];

    await serviceManager.batchSetServiceCosts(serviceTypes, newCosts);

    expect(await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION)).to.equal(
      newCosts[0]
    );
    expect(await serviceManager.serviceCosts(ServiceType.AI_PROFILE_MATCHING)).to.equal(
      newCosts[1]
    );
  });

  it("owner can extend service", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    const initialExpiry = await serviceManager.getServiceExpiry(
      user1.address,
      ServiceType.AI_RECOMMENDATION
    );

    await serviceManager.extendService(
      user1.address, 
      ServiceType.AI_RECOMMENDATION, 
      30
    );

    const newExpiry = await serviceManager.getServiceExpiry(
      user1.address, 
      ServiceType.AI_RECOMMENDATION
    );
    expect(newExpiry).to.be.gt(initialExpiry);
  });

  it("owner can revoke service", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_RECOMMENDATION)
    ).to.equal(true);

    await serviceManager.revokeService(user1.address, ServiceType.AI_RECOMMENDATION);
    expect(
      await serviceManager.hasActiveService(user1.address, ServiceType.AI_RECOMMENDATION)
    ).to.equal(false);
  });

  // ============================
  // VIEW FUNCTIONS
  // ============================
  it("getRemainingDays returns correct value", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    const remaining = await serviceManager.getRemainingDays(
      user1.address, 
      ServiceType.AI_RECOMMENDATION
    );
    expect(remaining).to.be.closeTo(30, 1);
  });

  it("getUserActiveServices returns correct services", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_PROFILE_MATCHING, 30);

    const [activeServices, expiries] =
      await serviceManager.getUserActiveServices(user1.address);
    expect(activeServices.length).to.equal(2);
    expect(activeServices[0]).to.equal(ServiceType.AI_RECOMMENDATION);
    expect(activeServices[1]).to.equal(ServiceType.AI_PROFILE_MATCHING);
  });

  it("getTotalPurchases returns correct count", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_PROFILE_MATCHING, 30);

    expect(await serviceManager.getTotalPurchases()).to.equal(2);
  });

  it("getUserPurchases returns user's purchase history", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_PROFILE_MATCHING, 30);

    const purchases = await serviceManager.getUserPurchases(user1.address, 10);
    expect(purchases.length).to.equal(2);
    expect(purchases[0].user).to.equal(user1.address);
  });

  it("getBurnStats returns correct statistics", async () => {
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);

    const [totalGlobal, serviceTypeBurns] = await serviceManager.getBurnStats();
    const cost = await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION);

    expect(totalGlobal).to.equal(cost);
    expect(serviceTypeBurns.length).to.equal(2);
  });

  it("canAffordService returns correct value", async () => {
    expect(
      await serviceManager.canAffordService(user1.address, ServiceType.AI_RECOMMENDATION)
    ).to.equal(true);
    expect(
      await serviceManager.canAffordService(user2.address, ServiceType.AI_PROFILE_MATCHING)
    ).to.equal(true);

    await sptToken
      .connect(user2)
      .transfer(owner.address, ethers.utils.parseEther("500"));
    expect(
      await serviceManager.canAffordService(user2.address, ServiceType.AI_PROFILE_MATCHING)
    ).to.equal(false);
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
    const cost1 = await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION);
    const cost2 = await serviceManager.serviceCosts(ServiceType.AI_PROFILE_MATCHING);

    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_PROFILE_MATCHING, 30);

    expect(await serviceManager.globalTotalBurned()).to.equal(cost1.add(cost2));
  });

  it("tracks user burn correctly", async () => {
    const cost = await serviceManager.serviceCosts(ServiceType.AI_RECOMMENDATION);

    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);
    await serviceManager
      .connect(user1)
      .purchaseService(ServiceType.AI_RECOMMENDATION, 30);

    expect(await serviceManager.totalBurned(user1.address)).to.equal(
      cost.mul(2)
    );
  });
});