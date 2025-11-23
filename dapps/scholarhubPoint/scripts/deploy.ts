const { ethers } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying with account:", deployer.address);

  // Deploy ScholarPoint with maxSupply (0 = unlimited)
  const SPT = await ethers.getContractFactory("ScholarPoint");
  const spt = await SPT.deploy(0); // 0 for unlimited supply
  await spt.deployed();
  console.log("ScholarPoint deployed at:", spt.address);

  // Deploy ServiceManager
  const SM = await ethers.getContractFactory("ServiceManager");
  const sm = await SM.deploy(spt.address);
  await sm.deployed();
  console.log("ServiceManager deployed at:", sm.address);

  // Deploy RewardManager
  const RM = await ethers.getContractFactory("RewardManager");
  const rm = await RM.deploy(spt.address);
  await rm.deployed();
  console.log("RewardManager deployed at:", rm.address);

  // Setup roles
  console.log("\nSetting up roles...");
  await spt.addMinter(rm.address);
  await spt.addBurner(sm.address);
  console.log("✓ Roles configured");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
