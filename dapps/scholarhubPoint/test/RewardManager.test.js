const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("RewardManager", function () {
  let rewardManager;
  let sptToken;
  let owner, operator, user1, user2;

  // ActionType enum
  const ActionType = {
    CREATE_POST: 0,
    CREATE_COMMENT: 1,
    RECEIVE_REACTION: 2,
    PUBLISH_SCHOLARSHIP: 3,
    SCHOLARSHIP_APPROVED: 4,
  };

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
    expect(await rewardManager.rewardAmounts(ActionType.CREATE_POST)).to.equal(
      ethers.utils.parseEther("10")
    );
    expect(
      await rewardManager.rewardAmounts(ActionType.CREATE_COMMENT)
    ).to.equal(ethers.utils.parseEther("2"));
    expect(
      await rewardManager.rewardAmounts(ActionType.PUBLISH_SCHOLARSHIP)
    ).to.equal(ethers.utils.parseEther("50"));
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

  it("operator can grant reward for CREATE_POST", async () => {
    const action = ActionType.CREATE_POST;
    const reward = await rewardManager.rewardAmounts(action);

    await rewardManager.connect(operator).grantReward(user1.address, action);

    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);
    expect(await rewardManager.totalRewardsClaimed(user1.address)).to.equal(
      reward
    );
  });

  it("operator can grant reward for PUBLISH_SCHOLARSHIP", async () => {
    const action = ActionType.PUBLISH_SCHOLARSHIP;
    const reward = await rewardManager.rewardAmounts(action);

    await rewardManager.connect(operator).grantReward(user1.address, action);

    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);
  });

  it("operator can grant reward for SCHOLARSHIP_APPROVED", async () => {
    const action = ActionType.SCHOLARSHIP_APPROVED;
    const reward = await rewardManager.rewardAmounts(action);

    await rewardManager.connect(operator).grantReward(user1.address, action);

    expect(await sptToken.balanceOf(user1.address)).to.equal(reward);
  });

  it("non-operator cannot grant reward", async () => {
    await expect(
      rewardManager
        .connect(user1)
        .grantReward(user2.address, ActionType.CREATE_POST)
    ).to.be.revertedWith("RM: Caller not authorized");
  });

  it("should enforce daily limit for RECEIVE_REACTION", async () => {
    const action = ActionType.RECEIVE_REACTION;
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

  it("should enforce daily limit for CREATE_COMMENT", async () => {
    const action = ActionType.CREATE_COMMENT;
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

  it("operator can grant batch rewards", async () => {
    const users = [user1.address, user2.address];
    const actions = [ActionType.CREATE_POST, ActionType.CREATE_COMMENT];

    await rewardManager.connect(operator).grantBatchRewards(users, actions);

    const rewardPost = await rewardManager.rewardAmounts(
      ActionType.CREATE_POST
    );
    const rewardComment = await rewardManager.rewardAmounts(
      ActionType.CREATE_COMMENT
    );

    expect(await sptToken.balanceOf(user1.address)).to.equal(rewardPost);
    expect(await sptToken.balanceOf(user2.address)).to.equal(rewardComment);
  });

  it("owner can set reward amount", async () => {
    const newAmount = ethers.utils.parseEther("99");
    await rewardManager.setRewardAmount(ActionType.CREATE_POST, newAmount);
    expect(await rewardManager.rewardAmounts(ActionType.CREATE_POST)).to.equal(
      newAmount
    );
  });

  it("owner can set cooldown and limit", async () => {
    await rewardManager.setCooldown(ActionType.CREATE_POST, 100);
    await rewardManager.setDailyLimit(
      ActionType.CREATE_POST,
      ethers.utils.parseEther("123")
    );

    expect(
      await rewardManager.actionCooldowns(ActionType.CREATE_POST)
    ).to.equal(100);
    expect(await rewardManager.dailyLimits(ActionType.CREATE_POST)).to.equal(
      ethers.utils.parseEther("123")
    );
  });

  it("should enforce cooldown if configured", async () => {
    const action = ActionType.CREATE_POST;
    await rewardManager.setCooldown(action, 3600); // 1 hour cooldown

    await rewardManager.connect(operator).grantReward(user1.address, action);

    await expect(
      rewardManager.connect(operator).grantReward(user1.address, action)
    ).to.be.revertedWith("RM: Action in cooldown");
  });

  it("can get remaining daily rewards", async () => {
    const action = ActionType.RECEIVE_REACTION;
    const dailyLimit = await rewardManager.dailyLimits(action);

    const remaining = await rewardManager.getRemainingDailyRewards(
      user1.address,
      action
    );
    expect(remaining).to.equal(dailyLimit);
  });

  it("can get user balance", async () => {
    await rewardManager
      .connect(operator)
      .grantReward(user1.address, ActionType.CREATE_POST);

    const balance = await rewardManager.getUserBalance(user1.address);
    expect(balance).to.equal(ethers.utils.parseEther("10"));
  });
});
