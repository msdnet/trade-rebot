const { ethers } = require("ethers");

/**
 * 创建一个新的随机测试钱包并打印其凭证。
 * 警告：此脚本仅用于开发和测试目的。
 * 切勿使用此方法生成的钱包存储真实资金。
 */
function createTestWallet() {
    // 创建一个随机钱包
    const wallet = ethers.Wallet.createRandom();

    console.log("=================================================================");
    console.log("✅ 新的测试钱包已生成"); 
    console.log("=================================================================");
    console.log("\n");

    console.log("🔑 地址 (Address):");
    console.log(`   ${wallet.address}`);
    console.log("\n");

    console.log("🔐 私钥 (Private Key):");
    console.log(`   ${wallet.privateKey}`);
    console.log("\n");

    console.log("📄 助记词 (Mnemonic Phrase):");
    console.log(`   ${wallet.mnemonic.phrase}`);
    console.log("\n");

    console.log("=================================================================");
    console.log("⚠️  警告: 这是一个测试钱包。请勿向其发送真实资金。 ⚠️");
    console.log("=================================================================");
}

createTestWallet();
