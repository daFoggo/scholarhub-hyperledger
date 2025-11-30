const { ethers } = require("ethers");

const RPC_URL = "http://localhost:8545";
const SCHOLAR_POINT_ADDRESS = "0x6468751F5D94540338058254D8F9BD1AcEa498Fe";
const SERVICE_MANAGER_ADDRESS = "0x0C66Ce3b115507fFFF6eDC75116044675ABbc2c1";
const USER_ADDRESS = "0x3A10eE8Ab80875678447D12d00EF7CC07E10f737";

const ABI = [
  "function allowance(address owner, address spender) view returns (uint256)",
  "function balanceOf(address owner) view returns (uint256)",
];

async function main() {
  const provider = new ethers.providers.JsonRpcProvider(RPC_URL);
  const contract = new ethers.Contract(SCHOLAR_POINT_ADDRESS, ABI, provider);

  try {
    const blockNumber = await provider.getBlockNumber();
    console.log("Current Block Number:", blockNumber);

    const balance = await contract.balanceOf(USER_ADDRESS);
    console.log(`Balance of ${USER_ADDRESS}:`, balance.toString());

    const allowance = await contract.allowance(
      USER_ADDRESS,
      SERVICE_MANAGER_ADDRESS
    );
    console.log(`Allowance for ServiceManager:`, allowance.toString());

    if (allowance.gt(0)) {
      console.log("SUCCESS: Allowance is set. Transaction confirmed on-chain.");
    } else {
      console.log("FAILURE: Allowance is 0. Transaction NOT found or failed.");
    }
  } catch (error) {
    console.error("Error:", error);
  }
}

main();
