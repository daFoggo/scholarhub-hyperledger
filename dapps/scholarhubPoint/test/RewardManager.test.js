const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("RewardManager", function () {
  let rewardManager;
  let sptToken;
  let owner, operator, user1, user2;

  beforeEach(async () => {
    [owner, operator, user1, user2] = await ethers.getSigners();

    const Token = await ethers.getContractFactory("ScholarPoint");
    sptToken = await Token.deploy(ethers.utils.parseEther("1000000"));

    const RM = await ethers.getContractFactory("RewardManager");
    rewardManager = await RM.deploy(sptToken.address);

    await sptToken.addMinter(rewardManager.address);
    await rewardManager.addOperator(operator.address);
  });

  it("should set correct initial values", async () => {
    expect(await rewardManager.sptToken()).to.equal(sptToken.address);
    expect(await rewardManager.operators(operator.address)).to.equal(true);
    expect(await rewardManager.rewardAmounts(0)).to.equal(
      ethers.utils.parseEther("10")
    );
  });

  it("owner can add and remove operator", async () => {
    await rewardManager.addOperator(user1.address);
    expect(await rewardManager.operators(user1.address)).to.equal(true);

    await rewardManager.removeOperator(user1.address);
    expect(await rewardManager.operators(user1.address)).to.equal(false);
  });

  it("non-owner cannot add operator", async () => {
    await expect(rewardManager.connect(user1).addOperator(user2.address)).to.be
      .reverted;
  });

  it("operator can grant reward", async () => {
    const action = 0;
    const reward = await rewardManager.rewardAmounts(action);

    await rewardManager.connect(operator).grantReward(user1.address, action);

    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);
    expect(await rewardManager.totalRewardsClaimed(user1.address)).to.equal(
      reward
    );
  });

  it("non-operator cannot grant reward", async () => {
    await expect(
      rewardManager.connect(user1).grantReward(user2.address, 0)
    ).to.be.revertedWith("RM: Caller not authorized");
  });

  it("should enforce cooldown for daily login", async () => {
    const action = 4;

    await rewardManager.connect(operator).grantReward(user1.address, action);

    await expect(
      rewardManager.connect(operator).grantReward(user1.address, action)
    ).to.be.revertedWith("RM: Action in cooldown");
  });

  it("should enforce daily limit for RECEIVE_UPVOTE", async () => {
    const action = 1;
    const reward = await rewardManager.rewardAmounts(action);
    const dailyLimit = await rewardManager.dailyLimits(action);

    const numClaims = Number(dailyLimit / reward);
    for (let i = 0; i < numClaims; i++) {
      await rewardManager.connect(operator).grantReward(user1.address, action);
    }

    await expect(
      rewardManager.connect(operator).grantReward(user1.address, action)
    ).to.be.revertedWith("RM: Daily limit reached");
  });

  it("user can claim daily login", async () => {
    const reward = await rewardManager.rewardAmounts(4);

    await rewardManager.connect(user1).claimDailyLogin();

    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);

    await expect(
      rewardManager.connect(user1).claimDailyLogin()
    ).to.be.revertedWith("RM: Already claimed today");
  });

  it("operator can grant batch rewards", async () => {
    const users = [user1.address, user2.address];
    const actions = [0, 0];

    await rewardManager.connect(operator).grantBatchRewards(users, actions);

    const reward = await rewardManager.rewardAmounts(0);
    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);
    expect(await sptToken.balanceOf(user2.address)).to.equal(reward);
  });

  it("owner can set reward amount", async () => {
    const newAmount = ethers.utils.parseEther("99");
    await rewardManager.setRewardAmount(0, newAmount);
    expect(await rewardManager.rewardAmounts(0)).to.equal(newAmount);
  });

  it("owner can set cooldown and limit", async () => {
    await rewardManager.setCooldown(0, 100);
    await rewardManager.setDailyLimit(0, ethers.utils.parseEther("123"));

    expect(await rewardManager.actionCooldowns(0)).to.equal(100);
    expect(await rewardManager.dailyLimits(0)).to.equal(
      ethers.utils.parseEther("123")
    );
  });
});
