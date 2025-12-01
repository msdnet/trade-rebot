const { ethers } = require("ethers");
require("dotenv").config();

/**
 * 从套利合约中提取指定代币的全部余额到合约所有者的钱包。
 */
async function withdraw() {
    // 1. 设置环境
    const network = process.env.NETWORK_ENV || 'testnet';
    const rpcUrl = network === 'mainnet' ? process.env.MAINNET_RPC_URL : process.env.TESTNET_RPC_URL;
    const provider = new ethers.JsonRpcProvider(rpcUrl);

    // 2. 设置签名者 (Signer)
    const signer = new ethers.Wallet(process.env.DEPLOYER_PRIVATE_KEY, provider);
    console.log(`使用钱包地址: ${signer.address} 在 ${network} 网络上进行操作`);

    // 3. 定义地址和 ABI
    // !!! 重要: 请确保这是您最新部署的套利合约地址 !!!
    const ARB_CONTRACT_ADDRESS = "0x289e7507bfa711E1B15a6090946C58d495209D4a";

    // 您想要提取的代币地址 (WBNB)
    const TOKEN_TO_WITHDRAW_ADDRESS = network === 'mainnet' ? process.env.MAINNET_WBNB : process.env.TESTNET_WBNB;

    const ARB_CONTRACT_ABI = require("./abi/UniversalTriangularArbitrage.json").abi;
    const ERC20_ABI = ["function balanceOf(address owner) view returns (uint256)"];

    // 4. 创建合约实例
    const arbitrageContract = new ethers.Contract(ARB_CONTRACT_ADDRESS, ARB_CONTRACT_ABI, signer);
    const tokenContract = new ethers.Contract(TOKEN_TO_WITHDRAW_ADDRESS, ERC20_ABI, provider);

    console.log(`\n准备从套利合约 (${ARB_CONTRACT_ADDRESS}) 提取 WBNB...`);

    try {
        // 5. 检查初始余额
        let contractWbnbBalance = await tokenContract.balanceOf(ARB_CONTRACT_ADDRESS);
        let walletWbnbBalance = await tokenContract.balanceOf(signer.address);
        console.log(`--- 提款前 ---`);
        console.log(`合约 WBNB 余额: ${ethers.formatEther(contractWbnbBalance)}`);
        console.log(`钱包 WBNB 余额: ${ethers.formatEther(walletWbnbBalance)}`);

        if (contractWbnbBalance === 0n) {
            console.log("\nℹ️ 合约余额为零，无需提款。");
            return;
        }

        // 6. 调用 withdrawToken 函数
        // 参数1: 要提取的代币地址 (WBNB)
        // 参数2: 数量 (传 0 代表提取全部)
        // 参数3: 是否转换为原生 BNB (这里我们选 false，直接提取 WBNB)
        console.log("\n正在发送提款交易...");
        const tx = await arbitrageContract.withdrawToken(TOKEN_TO_WITHDRAW_ADDRESS, 0, false, {
            gasLimit: 300000 // 为提款交易设置一个合理的 gas limit
        });

        console.log(`交易已发送, 哈希: ${tx.hash}`);
        console.log("正在等待交易确认...");

        await tx.wait();
        console.log("✅ 提款成功!");

        // 7. 检查并打印最终余额
        contractWbnbBalance = await tokenContract.balanceOf(ARB_CONTRACT_ADDRESS);
        walletWbnbBalance = await tokenContract.balanceOf(signer.address);
        console.log(`\n--- 提款后 ---`);
        console.log(`合约 WBNB 余额: ${ethers.formatEther(contractWbnbBalance)}`);
        console.log(`钱包 WBNB 余额: ${ethers.formatEther(walletWbnbBalance)}`);

    } catch (error) {
        console.error("❌ 操作失败:", error.message);
    }
}

withdraw()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error(error);
        process.exit(1);
    });