// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC777/IERC777Recipient.sol";
import "@openzeppelin/contracts/utils/introspection/IERC1820Registry.sol";
import "@openzeppelin/contracts/utils/introspection/ERC1820Implementer.sol";

// Uniswap V2
interface IUniswapV2Pair {
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);

    function swap(uint amount0Out, uint amount1Out, address to, bytes calldata data) external;

    function token0() external view returns (address);

    function token1() external view returns (address);
}

// Uniswap V3
interface IUniswapV3Pool {
    struct Slot0 {
        uint160 sqrtPriceX96;
        int24 tick;
        uint16 observationIndex;
        uint16 observationCardinality;
        uint16 observationCardinalityNext;
        uint32 feeProtocol;
        bool unlocked;
    }
    function slot0() external view returns (Slot0 memory);

    function token0() external view returns (address);

    function token1() external view returns (address);
}

interface ISwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
}

// Uniswap V3 QuoterV2
interface IQuoterV2 {
    struct QuoteExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint256 amountIn;
        uint24 fee;
        uint160 sqrtPriceLimitX96;
    }

    function quoteExactInputSingle(QuoteExactInputSingleParams memory params)
    external
    returns (
        uint256 amountOut,
        uint160 sqrtPriceX96After,
        uint32 initializedTicksCrossed,
        uint256 gasEstimate
    );
}

// WBNB 接口
interface IWETH {
    function deposit() external payable;

    function withdraw(uint256) external;
}

library ArbitrageMath {
    uint256 internal constant Q96 = 0x1000000000000000000000000;
    uint160 internal constant MIN_SQRT_RATIO = 4295128739;
    uint160 internal constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970342;

    // V2 费率基数
    uint256 internal constant FEE_BASE_V2 = 10000;

    function calculateV2Output(
        uint256 amountIn,
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 fee // 费率基数，如 30 表示 0.3% (9970/10000)
    ) internal pure returns (uint256) {
        if (amountIn == 0 || reserveIn == 0 || reserveOut == 0 || fee >= FEE_BASE_V2) {
            return 0;
        }

        uint256 amountInWithFee = amountIn * (FEE_BASE_V2 - fee);
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = (reserveIn * FEE_BASE_V2) + amountInWithFee;

        return numerator / denominator;
    }
}

contract UniversalTriangularArbitrage is Ownable, ReentrancyGuard, IERC777Recipient, ERC1820Implementer {
    using SafeERC20 for IERC20;

    // ERC1820 注册表地址
    IERC1820Registry private constant _ERC1820_REGISTRY = IERC1820Registry(0x1820a4B7618BdE71Dce8cdc73aAB6C95905faD24);

    // ERC777 接收者接口哈希
    bytes32 private constant _TOKENS_RECIPIENT_INTERFACE_HASH = keccak256("ERC777TokensRecipient");

    // 基础常量
    uint256 private constant BPS_BASE = 10000;
    uint256 private constant SLIPPAGE_BPS = 500; // 默认滑点 5%

    // 可配置参数
    address public wbnbAddress = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c; // WBNB 地址
    address public quoterV2Address = 0xB048Bbc1Ee6b733FFfCFb9e9CeF7375518e25997; // QuoterV2 地址 (BSC 主网)

    uint256 public maxSwapSteps = 10;              // 最大交换步骤
    uint256 public swapDeadlineBuffer = 300;       // 交易截止时间缓冲（秒）

    // 滑点配置
    uint256 public finalProfitSlippageBPS = 10;    // 最终利润检查滑点 0.1%
    uint256 public v2StepSlippageBPS = 500;        // V2 单步滑点容忍 5%
    uint256 public v3StepSlippageBPS = 300;        // V3 单步滑点容忍 3%
    uint256 public emergencySlippageBPS = 2000;    // 紧急停止滑点 20%

    // 价格影响限制配置
    uint256 public defaultPriceImpactLimit = 100;  // 默认价格影响限制 1%

    // 最大交换步骤常量
    uint256 public constant MAX_SWAP_STEPS = 20;

    struct SwapStep {
        uint8 dexType; // 1: V2, 2: V3
        address router; // 对应 DEX 的 router 地址
        address pool;   // 交易池地址
        address tokenIn;
        address tokenOut;
        uint24 fee;     // 对于 V2: 费率基数 (如 30 = 0.3%)，对于 V3: 费率 (如 3000 = 0.3%)
        uint160 sqrtPriceLimitX96;
        uint16 priceImpactLimit; // 价格影响限制 (BPS)
    }

    struct ArbitragePath {
        address baseToken;
        uint256 amountIn;
        uint256 minProfit;
        SwapStep[] steps;
    }

    struct CalculationResult {
        uint256 profit;
        uint256 finalAmount;
        uint256 minFinalAmount;
        uint256[] stepOutputs;
        uint256[] stepMinOutputs;
        bool profitable;
        string error;
    }

    event ArbitrageExecuted(
        address indexed executor,
        uint256 profit,
        address profitToken,
        uint256 gasUsed
    );

    event TokensReceived(
        address indexed operator,
        address indexed from,
        address indexed to,
        uint256 amount,
        bytes userData,
        bytes operatorData
    );

    event SwapExecuted(
        uint8 indexed dexType,
        address indexed pool,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 amountOut
    );

    event SwapFailed(
        uint8 indexed dexType,
        address indexed pool,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        string reason
    );

    // 配置更新事件
    event ConfigUpdated(string configName, uint256 oldValue, uint256 newValue);
    event WBNBAddressUpdated(address oldAddress, address newAddress);
    event QuoterV2AddressUpdated(address oldAddress, address newAddress);
    event BNBWithdrawn(address indexed to, uint256 amount);
    event WBNBConvertedToBNB(address indexed to, uint256 amount);

    // 存储池子的当前 sqrtPriceX96
    mapping(address => uint160) public poolSqrtPrices;

    constructor() Ownable() {
        // ERC1820 注册
        _ERC1820_REGISTRY.setInterfaceImplementer(address(this), _TOKENS_RECIPIENT_INTERFACE_HASH, address(this));
    }

    // ========== 配置管理函数 ==========

    function setWBNBAddress(address _wbnbAddress) public onlyOwner {
        require(_wbnbAddress != address(0), "Invalid WBNB address");
        address oldAddress = wbnbAddress;
        wbnbAddress = _wbnbAddress;
        emit WBNBAddressUpdated(oldAddress, _wbnbAddress);
    }

    function setQuoterV2Address(address _quoterV2Address) public onlyOwner {
        require(_quoterV2Address != address(0), "Invalid QuoterV2 address");
        address oldAddress = quoterV2Address;
        quoterV2Address = _quoterV2Address;
        emit QuoterV2AddressUpdated(oldAddress, _quoterV2Address);
    }

    function setMaxSwapSteps(uint256 _maxSwapSteps) public onlyOwner {
        require(_maxSwapSteps > 1 && _maxSwapSteps <= MAX_SWAP_STEPS, "Invalid max steps");
        uint256 oldValue = maxSwapSteps;
        maxSwapSteps = _maxSwapSteps;
        emit ConfigUpdated("maxSwapSteps", oldValue, _maxSwapSteps);
    }

    function setSwapDeadlineBuffer(uint256 _buffer) public onlyOwner {
        require(_buffer >= 60 && _buffer <= 3600, "Invalid deadline buffer");
        uint256 oldValue = swapDeadlineBuffer;
        swapDeadlineBuffer = _buffer;
        emit ConfigUpdated("swapDeadlineBuffer", oldValue, _buffer);
    }

    function setFinalProfitSlippage(uint256 _slippageBPS) public onlyOwner {
        require(_slippageBPS <= 1000, "Slippage too high"); // 最大 10%
        uint256 oldValue = finalProfitSlippageBPS;
        finalProfitSlippageBPS = _slippageBPS;
        emit ConfigUpdated("finalProfitSlippageBPS", oldValue, _slippageBPS);
    }

    function setV2StepSlippage(uint256 _slippageBPS) public onlyOwner {
        require(_slippageBPS <= 5000, "Slippage too high"); // 最大 50%
        uint256 oldValue = v2StepSlippageBPS;
        v2StepSlippageBPS = _slippageBPS;
        emit ConfigUpdated("v2StepSlippageBPS", oldValue, _slippageBPS);
    }

    function setV3StepSlippage(uint256 _slippageBPS) public onlyOwner {
        require(_slippageBPS <= 3000, "Slippage too high"); // 最大 30%
        uint256 oldValue = v3StepSlippageBPS;
        v3StepSlippageBPS = _slippageBPS;
        emit ConfigUpdated("v3StepSlippageBPS", oldValue, _slippageBPS);
    }

    function setEmergencySlippage(uint256 _slippageBPS) public onlyOwner {
        require(_slippageBPS <= 8000, "Slippage too high"); // 最大 80%
        uint256 oldValue = emergencySlippageBPS;
        emergencySlippageBPS = _slippageBPS;
        emit ConfigUpdated("emergencySlippageBPS", oldValue, _slippageBPS);
    }

    function setDefaultPriceImpactLimit(uint256 _limitBPS) public onlyOwner {
        require(_limitBPS <= 1000, "Price impact too high"); // 最大 10%
        uint256 oldValue = defaultPriceImpactLimit;
        defaultPriceImpactLimit = _limitBPS;
        emit ConfigUpdated("defaultPriceImpactLimit", oldValue, _limitBPS);
    }

    // ERC777 接收函数
    function tokensReceived(
        address operator,
        address from,
        address to,
        uint256 amount,
        bytes calldata userData,
        bytes calldata operatorData
    ) external override {
        // 只有当 token 发送到这个合约时才处理
        if (to == address(this)) {
            emit TokensReceived(operator, from, to, amount, userData, operatorData);
        }
    }

    /**
     * @dev 使用静态调用估算 V3 输出
     */
    function _estimateV3OutputWithQuoter(SwapStep memory step, uint256 amountIn) internal returns (uint256) {
        if (amountIn == 0 || quoterV2Address == address(0)) {
            return 0;
        }

        // 准备调用参数
        IQuoterV2.QuoteExactInputSingleParams memory params = IQuoterV2.QuoteExactInputSingleParams({
            tokenIn: step.tokenIn,
            tokenOut: step.tokenOut,
            amountIn: amountIn,
            fee: step.fee,
            sqrtPriceLimitX96: step.sqrtPriceLimitX96
        });

        try IQuoterV2(quoterV2Address).quoteExactInputSingle(params) returns (
            uint256 amountOut,
            uint160,
            uint32,
            uint256
        ) {
            return amountOut;
        } catch {
            return 0;
        }
    }

    function calculateSingleSwap(
        SwapStep calldata step,
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 minAmountOut, string memory error) {
        if (amountIn == 0) {
            return (0, 0, "Invalid amount");
        }

        if (step.dexType == 0 || step.pool == address(0)) {
            return (0, 0, "Invalid swap step");
        }

        (amountOut, minAmountOut) = _calculateSwapOutput(step, amountIn);
        return (amountOut, minAmountOut, "");
    }


    // 测试版本1：包含字符串
    function calculateArbitrageProfitTest1(
        ArbitragePath memory path
    ) public returns (CalculationResult memory result) {
        result.error = "test error"; // 故意设置错误字符串
        return result;
    }

// 测试版本2：不包含字符串
    function calculateArbitrageProfitTest2(
        ArbitragePath memory path
    ) public returns (
        uint256 profit,
        uint256 finalAmount,
        uint256[] memory stepOutputs
    ) {
        // 只返回基本类型和数组
        return (100, 200, new uint256[](0));
    }


    function calculateArbitrageProfit(
        ArbitragePath memory path
    ) public returns (CalculationResult memory result) {
        // 检查输入参数有效性
        if (path.steps.length < 2 || path.amountIn == 0) {
            return _createErrorResult("Invalid path parameters");
        }

        // 验证路径
        if (!_isValidPath(path)) {
            return _createErrorResult("Invalid path structure");
        }

        result.stepOutputs = new uint256[](path.steps.length);
        result.stepMinOutputs = new uint256[](path.steps.length);

        uint256 currentAmount = path.amountIn; // 使用输入金额初始化

        for (uint256 i = 0; i < path.steps.length; i++) {
            SwapStep memory step = path.steps[i];

            // 对于第一步，amountIn 是 path.amountIn。对于后续步骤，它是前一步的输出。
            (uint256 output, uint256 minOutput) = _calculateSwapOutput(step, currentAmount);

            result.stepOutputs[i] = output;
            result.stepMinOutputs[i] = minOutput;
            currentAmount = output; // 始终使用当前步骤的输出更新 currentAmount
        }
        result.finalAmount = currentAmount;
        result.profit = currentAmount > path.amountIn ? currentAmount - path.amountIn : 0;
        result.minFinalAmount = (currentAmount * (BPS_BASE - finalProfitSlippageBPS)) / BPS_BASE;
        result.profitable = result.profit >= path.minProfit;

        return result;
    }

    function calculateMultiplePaths(
        ArbitragePath[] memory paths
    ) public returns (
        CalculationResult[] memory results,
        uint256 bestProfit,
        uint256 bestPathIndex
    ) {
        if (paths.length == 0) {
            return (new CalculationResult[](0), 0, 0);
        }

        results = new CalculationResult[](paths.length);
        bestProfit = 0;
        bestPathIndex = 0;

        for (uint256 i = 0; i < paths.length; i++) {
            results[i] = calculateArbitrageProfit(paths[i]);

            if (results[i].profitable && results[i].profit > bestProfit) {
                bestProfit = results[i].profit;
                bestPathIndex = i;
            }
        }
    }

    function depositERC777(address token, uint256 amount) external nonReentrant {
        require(token != address(0), "Invalid token address");
        require(amount > 0, "Invalid amount");

        // ERC777 转账会自动调用 tokensReceived
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        // 检查余额
        uint256 newBalance = IERC20(token).balanceOf(address(this));
        require(newBalance >= amount, "Deposit failed");
    }

    // 存款 BNB，自动转换为 WBNB
    function depositBNB() external payable nonReentrant {
        require(msg.value > 0, "Must send BNB");
        IWETH(wbnbAddress).deposit{value: msg.value}();
    }

    function supportsERC777() external pure returns (bool) {
        return true;
    }

    function getERC1820Registry() external pure returns (address) {
        return address(_ERC1820_REGISTRY);
    }

    function _executeSwap(SwapStep memory step, uint256 amountIn) internal returns (uint256) {
        if (step.dexType == 1) {
            return _executeV2Swap(step, amountIn);
        } else if (step.dexType == 2) {
            return _executeV3Swap(step, amountIn);
        } else {
            revert("Unsupported DEX type");
        }
    }

    function _calculateSwapOutput(
        SwapStep memory step,
        uint256 amountIn
    ) internal returns (uint256 amountOut, uint256 minAmountOut) {
        if (step.dexType == 1) {
            amountOut = _estimateV2Output(step, amountIn);
        } else if (step.dexType == 2) {
            amountOut = _estimateV3OutputWithQuoter(step, amountIn);
        } else {
            amountOut = 0;
        }

        // 根据 DEX 类型使用不同的滑点配置
        uint256 slippageBPS = step.dexType == 1 ? v2StepSlippageBPS : v3StepSlippageBPS;
        minAmountOut = (amountOut * (BPS_BASE - slippageBPS)) / BPS_BASE;
    }

    // ========== 核心业务函数（使用配置参数） ==========

    function executeArbitrage(
        ArbitragePath calldata path
    ) external payable nonReentrant returns (uint256 profit) {
        _validatePath(path);

        // 确保资金到位（处理转账）
        _ensureSufficientFunds(path.baseToken, path.amountIn);

        // 记录交易开始前的余额
        uint256 balanceBefore = IERC20(path.baseToken).balanceOf(address(this));

        // 执行套利交易
        uint256 currentAmount = path.amountIn;
        for (uint256 i = 0; i < path.steps.length; i++) {
            currentAmount = _executeSwap(path.steps[i], currentAmount);
        }

        // 记录交易结束后的余额
        uint256 balanceAfter = IERC20(path.baseToken).balanceOf(address(this));

        // 利润计算：交易后余额 - 交易前余额
    if (balanceAfter > balanceBefore) {
        profit = balanceAfter - balanceBefore;
    }

    // 在测试期间，我们不希望因为亏损而回滚交易,可以注释下面代码
    if (balanceAfter <= balanceBefore) {
        revert("No profit");
    }
    if (profit < path.minProfit) {
        revert("Insufficient profit");
    }

        return profit;
    }

    function balanceOf(address baseToken) public view returns(uint256){
        uint256 currentBalance = IERC20(baseToken).balanceOf(address(this));
        return currentBalance;
    }
    function _ensureSufficientFunds(address baseToken, uint256 amountNeeded) internal {
        uint256 currentBalance = IERC20(baseToken).balanceOf(address(this));

        if (currentBalance >= amountNeeded) {
            return; // 已有足够资金
        }

        uint256 shortage = amountNeeded - currentBalance;

        if (baseToken == wbnbAddress && msg.value > 0) {
            // 使用 BNB 支付
            if (msg.value < shortage) {
                revert("Insufficient BNB sent");
            }
            IWETH(wbnbAddress).deposit{value: shortage}();

            if (msg.value > shortage) {
                payable(msg.sender).transfer(msg.value - shortage);
            }
        } else {
            // 使用 ERC20 token 支付 - 只转入不足的部分
            _transferTokenToContract(baseToken, shortage);
        }

        // 最终检查确保资金足够
        uint256 finalBalance = IERC20(baseToken).balanceOf(address(this));
        if (finalBalance < amountNeeded) {
            revert("Insufficient funds after transfer");
        }
    }

    function _executeV2Swap(SwapStep memory step, uint256 amountIn) internal returns (uint256) {
        IUniswapV2Pair pair = IUniswapV2Pair(step.pool);

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        address token0 = pair.token0();

        uint256 amountOut;
        if (step.tokenIn == token0) {
            amountOut = ArbitrageMath.calculateV2Output(amountIn, reserve0, reserve1, step.fee);
        } else {
            amountOut = ArbitrageMath.calculateV2Output(amountIn, reserve1, reserve0, step.fee);
        }

        // 使用配置的 V2 滑点容忍
        uint256 minAmountOut = (amountOut * (BPS_BASE - v2StepSlippageBPS)) / BPS_BASE;
        uint256 emergencyStop = (amountOut * (BPS_BASE - emergencySlippageBPS)) / BPS_BASE;

        IERC20(step.tokenIn).safeTransfer(step.pool, amountIn);
        uint256 balanceBefore = IERC20(step.tokenOut).balanceOf(address(this));

        try pair.swap(
            step.tokenIn == token0 ? 0 : minAmountOut,
            step.tokenIn == token0 ? minAmountOut : 0,
            address(this),
            ""
        ) {
            uint256 balanceAfter = IERC20(step.tokenOut).balanceOf(address(this));
            uint256 actualOut = balanceAfter - balanceBefore;

            // 紧急停止检查
            if (actualOut < emergencyStop) {
                revert("Extreme slippage detected");
            }

            // 宽松滑点检查
            if (actualOut < minAmountOut) {
                revert("Slippage too high");
            }
            return actualOut;

        } catch Error(string memory reason) {
            emit SwapFailed(step.dexType, step.pool, step.tokenIn, step.tokenOut, amountIn, reason);
            revert(string(abi.encodePacked("V2 swap failed: ", reason)));
        } catch {
            string memory reason = "V2 swap failed with low level error";
            emit SwapFailed(step.dexType, step.pool, step.tokenIn, step.tokenOut, amountIn, reason);
            revert(reason);
        }
    }


    function _executeV3Swap(SwapStep memory step, uint256 amountIn) internal returns (uint256) {
        uint16 priceImpactLimit = step.priceImpactLimit == 0 ? uint16(defaultPriceImpactLimit) : step.priceImpactLimit;
        uint160 sqrtPriceLimitX96 = calculateSqrtPriceLimitX96(step.pool, step.tokenIn, priceImpactLimit);

        // ✅ 只设置绝对最小值，主要依赖 sqrtPriceLimitX96
        uint256 minAmountOut = 1; // 设置绝对最小值，避免零输出

        IERC20(step.tokenIn).safeApprove(step.router, amountIn);

        ISwapRouter.ExactInputSingleParams memory params = ISwapRouter.ExactInputSingleParams({
            tokenIn: step.tokenIn,
            tokenOut: step.tokenOut,
            fee: step.fee,
            recipient: address(this),
            deadline: block.timestamp + swapDeadlineBuffer,
            amountIn: amountIn,
            amountOutMinimum: minAmountOut,
            sqrtPriceLimitX96: sqrtPriceLimitX96 // 主要的价格保护在这里
        });

        uint256 balanceBefore = IERC20(step.tokenOut).balanceOf(address(this));

        try ISwapRouter(step.router).exactInputSingle(params) returns (uint256 returnedAmountOut) {
            uint256 balanceAfter = IERC20(step.tokenOut).balanceOf(address(this));
            uint256 actualOut = balanceAfter - balanceBefore;

            // ❌ 问题：没有检查 Router 返回的 returnedAmountOut
            // ✅ 修复：添加对返回值的检查
            if (returnedAmountOut == 0) {
                revert("Router returned zero output");
            }

            // 还可以检查返回值与实际余额增加是否一致
            if (returnedAmountOut != actualOut) {
                revert("Output mismatch between router and balance");
            }

            // ✅ 只检查零输出，不检查比例
            if (actualOut == 0) {
                revert("Zero output from swap");
            }

            emit SwapExecuted(step.dexType, step.pool, step.tokenIn, step.tokenOut, amountIn, actualOut);
            IERC20(step.tokenIn).safeApprove(step.router, 0);
            return actualOut;

        } catch Error(string memory reason) {
            IERC20(step.tokenIn).safeApprove(step.router, 0);
            emit SwapFailed(step.dexType, step.pool, step.tokenIn, step.tokenOut, amountIn, reason);
            revert(string(abi.encodePacked("V3 swap failed: ", reason)));
        } catch {
            IERC20(step.tokenIn).safeApprove(step.router, 0);
            revert("V3 swap execution failed");
        }
    }

    function _estimateV2Output(SwapStep memory step, uint256 amountIn) internal view returns (uint256) {
        if (amountIn == 0) return 0;

        try IUniswapV2Pair(step.pool).getReserves() returns (uint112 reserve0, uint112 reserve1, uint32) {
            address token0 = IUniswapV2Pair(step.pool).token0();

            if (step.tokenIn == token0) {
                return ArbitrageMath.calculateV2Output(amountIn, reserve0, reserve1, step.fee);
            } else {
                return ArbitrageMath.calculateV2Output(amountIn, reserve1, reserve0, step.fee);
            }
        } catch {
            return 0;
        }
    }

    function slot0(address pool) public view returns (uint160) {
        require(pool != address(0), "Invalid pool address");
        IUniswapV3Pool.Slot0 memory slot = IUniswapV3Pool(pool).slot0();
        require(slot.sqrtPriceX96 != 0, "Pool not initialized");
        return slot.sqrtPriceX96;
    }

    function calculateSqrtPriceLimitX96(address pool, address tokenIn, uint16 priceImpactLimit) public view returns (uint160) {
        uint160 sqrtPriceX96 = slot0(pool);
        // 根据交易方向和价格影响限制计算 sqrtPriceLimitX96
        address token0 = IUniswapV3Pool(pool).token0();
        bool zeroForOne = tokenIn == token0;

        if (zeroForOne) {
            // 卖出 token0，价格下降
            uint160 minSqrtRatio = uint160((sqrtPriceX96 * (BPS_BASE - priceImpactLimit)) / BPS_BASE);
            return minSqrtRatio > ArbitrageMath.MIN_SQRT_RATIO ? minSqrtRatio : ArbitrageMath.MIN_SQRT_RATIO;
        } else {
            // 卖出 token1，价格上升
            uint160 maxSqrtRatio = uint160((sqrtPriceX96 * (BPS_BASE + priceImpactLimit)) / BPS_BASE);
            return maxSqrtRatio < ArbitrageMath.MAX_SQRT_RATIO ? maxSqrtRatio : ArbitrageMath.MAX_SQRT_RATIO;
        }
    }

    function _validatePath(ArbitragePath memory path) internal view {
        if (path.steps.length < 2 || path.steps.length > maxSwapSteps) {
            revert("Invalid path length");
        }
        if (path.amountIn == 0) {
            revert("Invalid amount");
        }
        if (path.minProfit == 0) {
            revert("Invalid min profit");
        }

        for (uint256 i = 0; i < path.steps.length; i++) {
            if (i == 0) {
                if (path.steps[i].tokenIn != path.baseToken) {
                    revert("First step must start with base token");
                }
            } else {
                if (path.steps[i].tokenIn != path.steps[i - 1].tokenOut) {
                    revert("Token mismatch in path");
                }
            }

            if (path.steps[i].router == address(0)) {
                revert("Invalid router address");
            }
            if (path.steps[i].pool == address(0)) {
                revert("Invalid pool address");
            }

            // 只支持 V2 和 V3
            if (path.steps[i].dexType != 1 && path.steps[i].dexType != 2) {
                revert("Unsupported DEX type");
            }
        }

        if (path.steps[path.steps.length - 1].tokenOut != path.baseToken) {
            revert("Path must end with base token");
        }
    }

    function _isValidPath(ArbitragePath memory path) internal view returns (bool) {
        if (path.steps.length < 2 || path.steps.length > maxSwapSteps || path.amountIn == 0 || path.minProfit == 0) {
            return false;
        }

        for (uint256 i = 0; i < path.steps.length; i++) {
            if (i == 0) {
                if (path.steps[i].tokenIn != path.baseToken) return false;
            } else {
                if (path.steps[i].tokenIn != path.steps[i - 1].tokenOut) return false;
            }

            if (path.steps[i].router == address(0) || path.steps[i].pool == address(0)) {
                return false;
            }

            // 只支持 V2 和 V3
            if (path.steps[i].dexType != 1 && path.steps[i].dexType != 2) {
                return false;
            }
        }

        return path.steps[path.steps.length - 1].tokenOut == path.baseToken;
    }

    function _createErrorResult(string memory error) internal pure returns (CalculationResult memory) {
        return CalculationResult({
            profit: 0,
            finalAmount: 0,
            minFinalAmount: 0,
            stepOutputs: new uint256[](0),
            stepMinOutputs: new uint256[](0),
            profitable: false,
            error: error
        });
    }

    function _transferTokenToContract(address token, uint256 amount) internal {
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
    }

    // 提取 ETH/BNB
    function withdrawETH() external onlyOwner nonReentrant {
        uint256 balance = address(this).balance;
        if (balance == 0) {
            revert("No ETH balance");
        }

        (bool success,) = owner().call{value: balance}("");
        if (!success) {
            revert("ETH transfer failed");
        }

        emit BNBWithdrawn(owner(), balance);
    }

    // 提取代币，如果是 WBNB 可以选择转换为 BNB
    function withdrawToken(address token, uint256 amount, bool convertToBNB) external onlyOwner nonReentrant {
        if (token == address(0)) {
            revert("Invalid token address");
        }

        uint256 balance = IERC20(token).balanceOf(address(this));
        if (balance == 0) {
            revert("No balance to withdraw");
        }

        uint256 withdrawAmount = amount == 0 ? balance : amount;
        if (withdrawAmount > balance) {
            revert("Insufficient balance");
        }

        if (token == wbnbAddress && convertToBNB) {
            // 将 WBNB 转换为 BNB 再提取
            IWETH(wbnbAddress).withdraw(withdrawAmount);
            (bool success,) = owner().call{value: withdrawAmount}("");
            if (!success) {
                revert("BNB transfer failed");
            }
            emit WBNBConvertedToBNB(owner(), withdrawAmount);
        } else {
            // 直接提取代币
            IERC20(token).safeTransfer(owner(), withdrawAmount);
        }
    }

    // 接收 BNB
    receive() external payable {}
}
