const { ethers } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying with account:", deployer.address);

  // Deploy ScholarPoint with maxSupply (0 = unlimited)
  const SPT = await ethers.getContractFactory("ScholarPoint");
  const spt = await SPT.deploy(0);
  await spt.deployed();
  console.log("ScholarPoint deployed at:", spt.address);

  // Deploy RewardManager
  const RM = await ethers.getContractFactory("RewardManager");
  const rm = await RM.deploy(spt.address);
  await rm.deployed();
  console.log("RewardManager deployed at:", rm.address);

  // Deploy ServiceManager
  const SM = await ethers.getContractFactory("ServiceManager");
  const sm = await SM.deploy(spt.address);
  await sm.deployed();
  console.log("ServiceManager deployed at:", sm.address);

  // Deploy ScholarshipRegistry
  const SR = await ethers.getContractFactory("ScholarshipRegistry");
  const sr = await SR.deploy(rm.address);
  await sr.deployed();
  console.log("ScholarshipRegistry deployed at:", sr.address);

  // Setup roles
  console.log("\nSetting up roles...");
  await spt.addMinter(rm.address);
  await spt.addBurner(sm.address);
  await rm.addOperator(sr.address);
  console.log("✓ Roles configured");

  console.log("\nDeployment Summary:");
  console.log("====================");
  console.log("ScholarPoint:", spt.address);
  console.log("RewardManager:", rm.address);
  console.log("ServiceManager:", sm.address);
  console.log("ScholarshipRegistry:", sr.address);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});