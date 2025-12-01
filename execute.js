const { ethers } = require("ethers");
require("dotenv").config();

async function execute() {
    // 1. 设置环境
    // 根据您的 .env 文件，选择 'mainnet' 或 'testnet'
    const network = process.env.NETWORK_ENV || 'testnet';
    const rpcUrl = network === 'mainnet' ? process.env.MAINNET_RPC_URL : process.env.TESTNET_RPC_URL;
    const provider = new ethers.JsonRpcProvider(rpcUrl);

    // 2. 设置签名者 (Signer)
    // 使用您的私钥创建一个钱包，它将用于签署和发送交易
    const signer = new ethers.Wallet(process.env.DEPLOYER_PRIVATE_KEY, provider);

    // 3. 获取合约实例
    // !!! 重要: 请将地址替换为您最新部署的合约地址 !!!
    const ARB_CONTRACT_ADDRESS = "0x289e7507bfa711E1B15a6090946C58d495209D4a"; // <---测试合约
    const ARB_CONTRACT_ABI = require("./abi/UniversalTriangularArbitrage.json").abi;

    // 将合约连接到签名者，这样我们就可以发送交易了
    const arbitrageContract = new ethers.Contract(ARB_CONTRACT_ADDRESS, ARB_CONTRACT_ABI, signer);

    // 4. 准备套利路径
    // 这只是一个示例路径，您需要替换为您的算法找到的真实路径
    const WBNB = network === 'mainnet' ? process.env.MAINNET_WBNB : process.env.TESTNET_WBNB;
    const BUSD = network === 'mainnet' ? process.env.MAINNET_BUSD : process.env.TESTNET_BUSD;
    const USDT = network === 'mainnet' ? process.env.MAINNET_USDT : process.env.TESTNET_USDT;
    const ROUTER = network === 'mainnet' ? process.env.MAINNET_ROUTER_ADDRESS : process.env.TESTNET_ROUTER_ADDRESS;
 
    const pathToExecute = {
        baseToken: WBNB,
        amountIn: ethers.parseUnits("0.001", 18), // 示例输入金额
        minProfit: ethers.parseUnits("0.0001", 18), // 示例最小利润  
        steps: [
            {
                dexType: 1,
                router: ROUTER,
                pool: "0xCbDEC1C48762b3551f723c67b1d0e6DF5D752834", // WBNB-USDT Pair (Testnet)
                tokenIn: WBNB,
                tokenOut: USDT,
                fee: 25,
                sqrtPriceLimitX96: 0,
                priceImpactLimit: 0
            },
            {
                dexType: 1,
                router: ROUTER,
                pool: "0xCbDEC1C48762b3551f723c67b1d0e6DF5D752834", // USDT-WBNB Pair (Testnet)
                tokenIn: USDT,
                tokenOut: WBNB,
                fee: 25,
                sqrtPriceLimitX96: 0,
                priceImpactLimit: 0
            }
        ],
    };

    console.log(`准备在 ${network} 网络上执行套利...`);
    console.log("路径:", pathToExecute.steps.map(s => `${s.tokenIn} -> ${s.tokenOut}`).join(' | '));

    try {
        // 5. 调用 executeArbitrage 并手动设置 Gas 上限
        console.log("正在发送交易...");
        const tx = await arbitrageContract.executeArbitrage(
            pathToExecute,
            {
                // 这就是您需要设置的地方！
                gasLimit: 1500000 // 手动设置一个较高的 Gas 上限，比如 150 万
                // 如果是需要发送 BNB（例如合约里没有 WBNB），可以在这里加 value
                // value: ethers.parseUnits("0.1", 18) 
            }
        );

        console.log(`交易已发送, 哈希: ${tx.hash}`);
        console.log("正在等待交易确认...");

        const receipt = await tx.wait();
        console.log("✅ 交易已确认!");
        console.log(`Gas 消耗: ${receipt.gasUsed.toString()}`);

    } catch (error) {
        console.error("❌ 交易执行失败:", error.message);
    }
}

execute()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error(error);
        process.exit(1);
    });
