// 检查路径的盈利能力并持续监控，准备执行交易
const { ethers } = require('ethers');
const fs = require('fs');
require('dotenv').config();

// ###################################################################################
// # 在您成功部署 V2UniversalArbitrage 合约后，请将地址粘贴到下方                  #
// ###################################################################################
const ARB_CONTRACT_ADDRESS = "0x3D2507Dc2fB3265F3e2655F8fc495Af57e8b24E6"; // TODO: 确保这是您在正确网络上部署的地址
// const ARB_CONTRACT_ADDRESS = "0x97adAE180aB15094708ce2bbA2ebf28B89E1aA71"; // TODO: 确保这是您在正确网络上部署的地址
// ###################################################################################

// --- 动态配置加载 ---
const NETWORK_ENV = process.env.NETWORK_ENV || 'mainnet';
console.log(`[CONFIG] 当前运行环境: ${NETWORK_ENV.toUpperCase()}`);

function getConfigVariable(name, isAddress = false) {
    const rawValue = process.env[name];
    if (!rawValue) throw new Error(`错误: 在 .env 文件中找不到配置项 ${name}。`);
    if (isAddress) {
        try {
            return ethers.getAddress(rawValue);
        } catch (e) {
            throw new Error(`错误: .env 文件中的地址配置 ${name}="${rawValue}" 格式无效。`);
        }
    }
    return rawValue;
}

const RPC_URL = getConfigVariable(NETWORK_ENV === 'testnet' ? 'TESTNET_RPC_URL' : 'MAINNET_RPC_URL');
const ROUTER_ADDRESS = getConfigVariable(NETWORK_ENV === 'testnet' ? 'TESTNET_ROUTER_ADDRESS' : 'MAINNET_ROUTER_ADDRESS', true);
const PRIVATE_KEY = getConfigVariable('DEPLOYER_PRIVATE_KEY');

// --- ABI ---
// const ROUTER_ABI = require('./pancakeswap_v2_router_abi.json');
// const ARB_CONTRACT_ABI = require('./V2_ARBITRAGE_ABI.json');
const ARB_CONTRACT_ABI = require('./abi/Universal_ARBITRAGE_ABI.json');

// --- 监控配置 ---
const MIN_PROFIT_THRESHOLD = ethers.parseUnits("0.001", "ether"); // 最小利润门槛 (例如: 0.001 WBNB)
const GAS_LIMIT = 1500000; // 执行套利交易的 Gas Limit
const DELAY_SECONDS = 10; // 每轮检查之间的间隔时间（秒）
const PATHS_FILE = './paths/paths_v3.json';

let isExecuting = false;

/**
 * 执行套利交易
 * @param {ethers.Contract} arbitrageContract - 我们部署的套利合约实例
 * @param {object} path - 盈利的路径对象
 * @param {bigint} estimatedProfit - 预估利润
 */
async function executeTrade(arbitrageContract, path, estimatedProfit) {
    if (isExecuting) {
        console.log("   🟡 目前已有交易正在执行中，跳过此次机会。");
        return;
    }

    isExecuting = true;
    console.log(`   🔥🔥🔥 准备执行交易! 预估利润: ${ethers.formatEther(estimatedProfit)} WBNB 🔥🔥🔥`);

    try {
        console.log("   (功能待实现) 交易执行逻辑将在这里完成。");
    } catch (error) {
        console.error("   ❌ 交易执行失败:", error.reason || error.message);
    } finally {
        setTimeout(() => {
            isExecuting = false;
            console.log("   🟢 解除交易锁定，机器人准备好进行下一次捕捉。");
        }, 5000);
    }
}

/**
 * 验证单个路径的所有地址和值的格式是否正确
 * @param {object} path - 单个路径对象
 * @returns {boolean} - 如果路径有效则返回 true，否则返回 false
 */
function validatePathData(path) {
    if (!ethers.isAddress(path.baseToken)) {
        console.error(`   ❌ 路径 "${path.name}" 的 baseToken 地址格式无效: ${path.baseToken}`);
        return false;
    }
    for (let i = 0; i < path.steps.length; i++) {
        const step = path.steps[i];
        // 验证 pool 地址
        if (!ethers.isAddress(step.pool)) {
            console.error(`   ❌ 路径 "${path.name}" 的第 ${i+1} 步的 pool 地址格式无效: ${step.pool}`);
            return false;
        }
        // 验证 tokenIn 地址
        if (!ethers.isAddress(step.tokenIn)) {
            console.error(`   ❌ 路径 "${path.name}" 的第 ${i+1} 步的 tokenIn 地址格式无效: ${step.tokenIn}`);
            return false;
        }
        // 验证 tokenOut 地址
        if (!ethers.isAddress(step.tokenOut)) {
            console.error(`   ❌ 路径 "${path.name}" 的第 ${i+1} 步的 tokenOut 地址格式无效: ${step.tokenOut}`);
            return false;
        }
        // 验证 fee 是否为数字
        if (typeof step.fee !== 'number') {
            console.error(`   ❌ 路径 "${path.name}" 的第 ${i+1} 步的 fee 不是一个有效的数字: ${step.fee}`);
            return false;
        }
        // 如果是 V3 路径，验证 router 地址
        if (step.dexType === 2 && !ethers.isAddress(step.router)) {
            console.error(`   ❌ 路径 "${path.name}" 的第 ${i+1} 步 (V3) 的 router 地址格式无效: ${step.router}`);
            return false;
        }
    }
    return true;
}


/**
 * 检查所有路径的盈利能力
 * @param {ethers.Contract} arbitrageContract - 我们部署的套利合约实例
 * @param {Array} paths - 从paths.json加载的路径数组
 */
async function checkAllPaths(arbitrageContract, paths) {
    for (let i = 0; i < paths.length; i++) {
        const path = paths[i];
        // console.log(`--- [${i + 1}/${paths.length}] 正在检查路径: ${path.name} ---`);

        // 在调用合约前，先进行数据预检
        if (!validatePathData(path)) {
            console.log(`   跳过此条无效路径。`);
            continue;
        }

        try {
 
            // 使用 .staticCall 强制执行只读调用，以获取返回值，而不是发送交易
            const result = await arbitrageContract.calculateArbitrageProfit.staticCall(path);
            // console.log("result:",result)
            if (result.error) {
                console.log(`   路径计算出错: ${result.error}`);
                continue;
            }

            const profit = result.profit;
            const formattedAmountIn = ethers.formatUnits(path.amountIn || '1000000000000000000', 18); // 假设 amountIn 在步骤中定义或使用默认值
            const formattedFinalAmount = ethers.formatUnits(result.finalAmount, 18);
            const formattedProfit = ethers.formatUnits(profit, 18);

            // console.log(` ${path.name.split(' ')[0]}  投入: ${formattedAmountIn}  产出: ${formattedFinalAmount}`);

            if (profit > MIN_PROFIT_THRESHOLD) {
                console.log(`   利润: +${formattedProfit}`);
                console.log("   结果: ✅✅✅ 发现盈利机会！✅✅✅");
                await executeTrade(arbitrageContract, path, profit);
            } else {
                // console.log("   结果: ❌ 无利润");
            }

        } catch (e) {
            console.error(`   错误: 检查路径 "${path.name}" 失败。`, e.reason || e.message);
        }
    }
}

async function main() {
    if (ARB_CONTRACT_ADDRESS === "0x...请替换为您的合约地址" || !ethers.isAddress(ARB_CONTRACT_ADDRESS)) {
        console.error("错误: 请在 checkProfit.js 文件中设置您部署的有效 ARB_CONTRACT_ADDRESS。");
        return;
    }

    const provider = new ethers.JsonRpcProvider(RPC_URL);
    const signer = new ethers.Wallet(PRIVATE_KEY, provider);

    console.log("成功连接到节点...");
    console.log("操作钱包地址:", signer.address);

    const arbitrageContract = new ethers.Contract(ARB_CONTRACT_ADDRESS, ARB_CONTRACT_ABI, signer);

    let paths;
    try {
        paths = JSON.parse(fs.readFileSync(PATHS_FILE));
        // 为每个路径设置一个默认的 amountIn，如果它们没有的话
        paths.forEach(p => {
            if (!p.amountIn) p.amountIn = "1000000000000000000"; // 默认 1 WBNB
            if (!p.minProfit) p.minProfit = "1000000000000000"; // 默认 0.001 WBNB
        });
    } catch (e) {
        console.error(`错误: 无法读取或解析 ${PATHS_FILE}。`);
        return;
    }
    console.log(`成功加载 ${paths.length} 条路径，即将开始循环监控...`);

    while (true) {
        console.log(`\n--- [${new Date().toISOString()}] 开始新一轮检查 ---`);
        await checkAllPaths(arbitrageContract, paths);
        console.log(`--- 本轮检查结束，等待 ${DELAY_SECONDS} 秒... ---`);
        await new Promise(resolve => setTimeout(resolve, DELAY_SECONDS * 1000));
    }
}

main().catch(console.error);