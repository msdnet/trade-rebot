// scripts/deploy.js
const hre = require("hardhat");
// const ethers = require('ethers'); // 导入整个 ethers 库 - Hardhat 已经提供了 hre.ethers

async function main() {
  // 获取要部署的合约
  const UniversalTriangularArbitrage = await hre.ethers.getContractFactory("UniversalTriangularArbitrage");

  console.log("正在部署 UniversalTriangularArbitrage 合约...");

  // 部署合约
  const arbitrageContract = await UniversalTriangularArbitrage.deploy({ gasLimit: 12000000 });

  // 等待部署完成 (使用 Hardhat 推荐的 waitForDeployment())
  await arbitrageContract.waitForDeployment();

  // 检查部署交易的收据状态
  const deployReceipt = await arbitrageContract.deploymentTransaction().wait();
  if (deployReceipt.status === 1) {
    console.log("✅ 部署交易成功确认!");
  } else {
    console.error("❌ 部署交易失败，Receipt Status 为 0。");
    process.exit(1); // 部署失败，直接退出
  }

  const contractAddress = deployReceipt.contractAddress; // 从收据中获取合约地址
  console.log("✅ 合约部署成功!");
  console.log("   - 合约地址:", contractAddress);
  console.log("   - 部署者地址:", (await hre.ethers.getSigners())[0].address);

  console.log("\n正在等待 Etherscan 的索引...");
  // 等待足够的时间让 Etherscan 索引新的合约
  await new Promise(resolve => setTimeout(resolve, 60000)); // 等待 60 秒

  try {
    console.log("\n正在尝试自动验证合约...");
    await hre.run("verify:verify", {
      address: contractAddress, // 使用从收据中获取的地址
      constructorArguments: [], // 这个合约没有构造函数参数
      contract: "contracts/UniversalTriangularArbitrage.sol:UniversalTriangularArbitrage" // 明确指定合约路径和名称
    });
    console.log("✅ 合约已在 BscScan 上成功验证！");
  } catch (error) {
    console.error("自动验证失败。原因:", error.message);
    console.log("您可以稍后手动运行以下命令进行验证:");
    console.log(`npx hardhat verify --network <your-network> ${contractAddress} --contract contracts/UniversalTriangularArbitrage.sol:UniversalTriangularArbitrage`);
  }
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
