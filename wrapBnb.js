const { ethers } = require("ethers");
require("dotenv").config();

/**
 * 将钱包中的 BNB (原生代币) 存入 WBNB 合约，以获取等量的 WBNB (ERC20 代币)。
 * 这是与许多 DeFi 协议交互前的常见准备步骤。
 */
async function wrapBnb() {
    // 1. 设置环境
    const network = process.env.NETWORK_ENV || 'testnet';
    if (network !== 'testnet') {
        console.error("❌ 错误: 此脚本仅为 testnet 配置。请检查您的 .env 文件中的 NETWORK_ENV 设置。");
        return;
    }

    const rpcUrl = process.env.TESTNET_RPC_URL;
    const provider = new ethers.JsonRpcProvider(rpcUrl);

    // 2. 设置签名者 (Signer)
    const signer = new ethers.Wallet(process.env.DEPLOYER_PRIVATE_KEY, provider);
    console.log(`使用钱包地址: ${signer.address} 在 ${network} 网络上进行操作`);

    // 3. 定义 WBNB 合约地址和 ABI
    const WBNB_ADDRESS = process.env.TESTNET_WBNB;
    const WBNB_ABI = [
        "function deposit() public payable",
        "function balanceOf(address owner) public view returns (uint256)"
    ];

    // 4. 创建 WBNB 合约实例
    const wbnbContract = new ethers.Contract(WBNB_ADDRESS, WBNB_ABI, signer);

    // 5. 设置您想要存入的 BNB 数量
    // 我们存入 0.2 BNB，留下 0.1 BNB 用于支付 Gas 费用
    const amountToWrap = ethers.parseEther("0.2");

    console.log(`\n准备将 ${ethers.formatEther(amountToWrap)} BNB 存入 WBNB 合约...`);
    
    try {
        // 6. 调用 deposit 函数，并通过 `value` 字段发送真实 BNB
        const tx = await wbnbContract.deposit({ value: amountToWrap });

        console.log(`交易已发送, 哈希: ${tx.hash}`);
        console.log("正在等待交易确认...");

        await tx.wait();
        console.log("✅ BNB 存入成功!");

        // 7. 检查并打印新的 WBNB 余额
        const wbnbBalance = await wbnbContract.balanceOf(signer.address);
        console.log(`您钱包中现在的 WBNB 余额是: ${ethers.formatEther(wbnbBalance)} WBNB`);

    } catch (error) {
        console.error("❌ 操作失败:", error.message);
    }
}

wrapBnb()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error(error);
        process.exit(1);
    });