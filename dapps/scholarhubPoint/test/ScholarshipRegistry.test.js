const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("ScholarshipRegistry", function () {
  let scholarshipRegistry;
  let rewardManager;
  let sptToken;
  let owner, user1, user2, operator;

  const ScholarshipStatus = {
    PENDING: 0,
    APPROVED: 1,
    REJECTED: 2,
  };

  beforeEach(async () => {
    [owner, user1, user2, operator] = await ethers.getSigners();

    // Deploy ScholarPoint
    const Token = await ethers.getContractFactory("ScholarPoint");
    sptToken = await Token.deploy(ethers.utils.parseEther("1000000"));

    // Deploy RewardManager
    const RM = await ethers.getContractFactory("RewardManager");
    rewardManager = await RM.deploy(sptToken.address);

    // Deploy ScholarshipRegistry
    const SR = await ethers.getContractFactory("ScholarshipRegistry");
    scholarshipRegistry = await SR.deploy(rewardManager.address);

    // Setup: Add RewardManager as minter, add ScholarshipRegistry as operator
    await sptToken.addMinter(rewardManager.address);
    await rewardManager.addOperator(scholarshipRegistry.address);
  });

  // ============================
  // DEPLOYMENT
  // ============================
  it("should deploy with correct initial values", async () => {
    expect(await scholarshipRegistry.rewardManager()).to.equal(
      rewardManager.address
    );
    expect(await scholarshipRegistry.scholarshipCount()).to.equal(0);
  });

  // ============================
  // SCHOLARSHIP PUBLICATION
  // ============================
  it("user can publish scholarship", async () => {
    const ipfsHash = "QmTest123";
    const title = "Chevening Scholarship 2025";

    const tx = await scholarshipRegistry
      .connect(user1)
      .publishScholarship(ipfsHash, title);

    const scholarship = await scholarshipRegistry.getScholarship(1);
    expect(scholarship.id).to.equal(1);
    expect(scholarship.publisher).to.equal(user1.address);
    expect(scholarship.ipfsHash).to.equal(ipfsHash);
    expect(scholarship.title).to.equal(title);
    expect(scholarship.status).to.equal(ScholarshipStatus.PENDING);

    // Check rewards auto-granted
    const balance = await sptToken.balanceOf(user1.address);
    expect(balance).to.equal(ethers.utils.parseEther("50")); // PUBLISH_SCHOLARSHIP reward
  });

  it("cannot publish with empty IPFS hash", async () => {
    await expect(
      scholarshipRegistry.connect(user1).publishScholarship("", "Test")
    ).to.be.revertedWith("SR: Empty IPFS hash");
  });

  it("cannot publish with empty title", async () => {
    await expect(
      scholarshipRegistry.connect(user1).publishScholarship("QmTest", "")
    ).to.be.revertedWith("SR: Empty title");
  });

  it("tracks publisher statistics on publish", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest1", "Scholarship 1");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest2", "Scholarship 2");

    expect(
      await scholarshipRegistry.publisherScholarshipCount(user1.address)
    ).to.equal(2);
  });

  // ============================
  // APPROVAL/REJECTION
  // ============================
  it("owner can approve scholarship", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test Scholarship");

    const initialBalance = await sptToken.balanceOf(user1.address);

    await scholarshipRegistry.approveScholarship(1);

    const scholarship = await scholarshipRegistry.getScholarship(1);
    expect(scholarship.status).to.equal(ScholarshipStatus.APPROVED);

    // Check bonus reward granted
    const newBalance = await sptToken.balanceOf(user1.address);
    expect(newBalance).to.equal(
      initialBalance.add(ethers.utils.parseEther("100"))
    ); // SCHOLARSHIP_APPROVED bonus

    expect(
      await scholarshipRegistry.publisherApprovedCount(user1.address)
    ).to.equal(1);
  });

  it("owner can reject scholarship", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test Scholarship");

    await scholarshipRegistry.rejectScholarship(1);

    const scholarship = await scholarshipRegistry.getScholarship(1);
    expect(scholarship.status).to.equal(ScholarshipStatus.REJECTED);
  });

  it("non-owner cannot approve scholarship", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");

    await expect(scholarshipRegistry.connect(user2).approveScholarship(1)).to.be
      .reverted;
  });

  it("cannot approve non-existent scholarship", async () => {
    await expect(
      scholarshipRegistry.approveScholarship(999)
    ).to.be.revertedWith("SR: Scholarship does not exist");
  });

  it("cannot approve non-pending scholarship", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");
    await scholarshipRegistry.approveScholarship(1);

    await expect(scholarshipRegistry.approveScholarship(1)).to.be.revertedWith(
      "SR: Not pending"
    );
  });

  it("owner can batch approve scholarships", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest1", "Scholarship 1");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest2", "Scholarship 2");
    await scholarshipRegistry
      .connect(user2)
      .publishScholarship("QmTest3", "Scholarship 3");

    await scholarshipRegistry.batchApproveScholarships([1, 2, 3]);

    expect((await scholarshipRegistry.getScholarship(1)).status).to.equal(
      ScholarshipStatus.APPROVED
    );
    expect((await scholarshipRegistry.getScholarship(2)).status).to.equal(
      ScholarshipStatus.APPROVED
    );
    expect((await scholarshipRegistry.getScholarship(3)).status).to.equal(
      ScholarshipStatus.APPROVED
    );

    expect(
      await scholarshipRegistry.publisherApprovedCount(user1.address)
    ).to.equal(2);
    expect(
      await scholarshipRegistry.publisherApprovedCount(user2.address)
    ).to.equal(1);
  });

  // ============================
  // ADMIN FUNCTIONS
  // ============================
  it("owner can update reward manager", async () => {
    const newRM = await (
      await ethers.getContractFactory("RewardManager")
    ).deploy(sptToken.address);

    await scholarshipRegistry.setRewardManager(newRM.address);
    expect(await scholarshipRegistry.rewardManager()).to.equal(newRM.address);
  });

  it("cannot set invalid reward manager", async () => {
    await expect(
      scholarshipRegistry.setRewardManager(ethers.constants.AddressZero)
    ).to.be.revertedWith("SR: Invalid address");
  });

  // ============================
  // VIEW FUNCTIONS
  // ============================
  it("getPublisherStats returns correct data", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest1", "Scholarship 1");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest2", "Scholarship 2");
    await scholarshipRegistry.approveScholarship(1);

    const [totalPublished, totalApproved] =
      await scholarshipRegistry.getPublisherStats(user1.address);

    expect(totalPublished).to.equal(2);
    expect(totalApproved).to.equal(1);
  });

  it("getScholarshipsByStatus returns filtered results", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest1", "Scholarship 1");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest2", "Scholarship 2");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest3", "Scholarship 3");

    await scholarshipRegistry.approveScholarship(1);
    await scholarshipRegistry.rejectScholarship(2);

    const pending = await scholarshipRegistry.getScholarshipsByStatus(
      ScholarshipStatus.PENDING,
      10
    );
    const approved = await scholarshipRegistry.getScholarshipsByStatus(
      ScholarshipStatus.APPROVED,
      10
    );
    const rejected = await scholarshipRegistry.getScholarshipsByStatus(
      ScholarshipStatus.REJECTED,
      10
    );

    expect(pending.length).to.equal(1);
    expect(approved.length).to.equal(1);
    expect(rejected.length).to.equal(1);
    expect(pending[0]).to.equal(3);
    expect(approved[0]).to.equal(1);
    expect(rejected[0]).to.equal(2);
  });

  it("getScholarshipsByPublisher returns user scholarships", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest1", "Scholarship 1");
    await scholarshipRegistry
      .connect(user2)
      .publishScholarship("QmTest2", "Scholarship 2");
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest3", "Scholarship 3");

    const user1Scholarships =
      await scholarshipRegistry.getScholarshipsByPublisher(user1.address, 10);

    expect(user1Scholarships.length).to.equal(2);
    // Should be reverse chronological
    expect(user1Scholarships[0]).to.equal(3);
    expect(user1Scholarships[1]).to.equal(1);
  });

  it("scholarshipExists checks correctly", async () => {
    expect(await scholarshipRegistry.scholarshipExists(1)).to.equal(false);

    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");

    expect(await scholarshipRegistry.scholarshipExists(1)).to.equal(true);
    expect(await scholarshipRegistry.scholarshipExists(2)).to.equal(false);
  });

  it("getScholarshipStatus returns correct status", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");

    expect(await scholarshipRegistry.getScholarshipStatus(1)).to.equal(
      ScholarshipStatus.PENDING
    );

    await scholarshipRegistry.approveScholarship(1);

    expect(await scholarshipRegistry.getScholarshipStatus(1)).to.equal(
      ScholarshipStatus.APPROVED
    );
  });

  it("cannot get non-existent scholarship", async () => {
    await expect(scholarshipRegistry.getScholarship(999)).to.be.revertedWith(
      "SR: Does not exist"
    );
  });

  // ============================
  // EVENTS
  // ============================
  it("emits ScholarshipPublished event", async () => {
    await expect(
      scholarshipRegistry
        .connect(user1)
        .publishScholarship("QmTest", "Test Scholarship")
    )
      .to.emit(scholarshipRegistry, "ScholarshipPublished")
      .withArgs(1, user1.address, "QmTest", "Test Scholarship");
  });

  it("emits ScholarshipApproved event", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");

    await expect(scholarshipRegistry.approveScholarship(1))
      .to.emit(scholarshipRegistry, "ScholarshipApproved")
      .withArgs(1);
  });

  it("emits ScholarshipRejected event", async () => {
    await scholarshipRegistry
      .connect(user1)
      .publishScholarship("QmTest", "Test");

    await expect(scholarshipRegistry.rejectScholarship(1))
      .to.emit(scholarshipRegistry, "ScholarshipRejected")
      .withArgs(1);
  });
});
