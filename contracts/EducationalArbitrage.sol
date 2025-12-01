// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

interface IUniswapV2Pair {
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function token0() external view returns (address);
    function token1() external view returns (address);
    function swap(uint amount0Out, uint amount1Out, address to, bytes calldata data) external;
}

interface IUniswapV2Router {
    function getAmountsOut(uint amountIn, address[] memory path) external view returns (uint[] memory amounts);
    function swapExactTokensForTokens(
        uint amountIn,
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external returns (uint[] memory amounts);
}

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
}
 
contract EducationalArbitrageBot {
    address public owner;
    address public uniswapRouter;

    constructor(address _uniswapRouter) {
        owner = msg.sender;
        uniswapRouter = _uniswapRouter;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    // 优化后的套利执行函数
    function executeSimpleTriangularArbitrage(
        address _tokenIn,
        address _tokenMid,
        uint256 _amountIn,
        address _pair1,
        address _pair2
    ) external onlyOwner {
        // 第一步: 交换 tokenIn -> tokenMid
        (, uint midTokenBalance) = _swapTokenToToken(
            _tokenIn,
            _tokenMid,
            _amountIn,
            _pair1
        );

        // 第二步: 交换 tokenMid -> tokenOut
        address tokenOut = IUniswapV2Pair(_pair2).token1() == _tokenMid
            ? IUniswapV2Pair(_pair2).token0()
            : IUniswapV2Pair(_pair2).token1();

        // 获取 pair2 的储备
        (uint reserve0_p2, uint reserve1_p2,) = IUniswapV2Pair(_pair2).getReserves();
        uint finalAmountOut = _calculateOutputAmount(
            IUniswapV2Pair(_pair2).token0(),
            _tokenMid,
            midTokenBalance,
            reserve0_p2,
            reserve1_p2
        );

        // 执行第二次交换
        _executeSwap(
            _pair2,
            IUniswapV2Pair(_pair2).token0(),
            _tokenMid,
            finalAmountOut
        );

        // 第三步: 交换 tokenOut -> tokenIn (完成三角套利)
        address[] memory path = new address[](3);
        path[0] = tokenOut;
        path[1] = _tokenMid;
        path[2] = _tokenIn;

        uint[] memory amounts = IUniswapV2Router(uniswapRouter).getAmountsOut(
            IERC20(tokenOut).balanceOf(address(this)),
            path
        );

        IUniswapV2Router(uniswapRouter).swapExactTokensForTokens(
            amounts[0],
            amounts[2],
            path,
            msg.sender,
            block.timestamp + 300
        );
    }

    // 拆分的内部函数: 执行 tokenA -> tokenB 交换
    function _swapTokenToToken(
        address tokenA,
        address tokenB,
        uint256 amountIn,
        address pair
    ) internal returns (uint amountOut, uint tokenBBalance) {
        // 转移 tokenA 到合约
        IERC20(tokenA).transferFrom(msg.sender, address(this), amountIn);

        // 获取 pair 的储备
        (uint reserveA, uint reserveB,) = IUniswapV2Pair(pair).getReserves();
        address token0 = IUniswapV2Pair(pair).token0();

        // 计算输出量
        amountOut = token0 == tokenA
            ? (amountIn * 997 * reserveB) / (reserveA * 1000 + amountIn * 997)
            : (amountIn * 997 * reserveA) / (reserveB * 1000 + amountIn * 997);

        // 执行交换
        if (token0 == tokenA) {
            IUniswapV2Pair(pair).swap(0, amountOut, address(this), new bytes(0));
        } else {
            IUniswapV2Pair(pair).swap(amountOut, 0, address(this), new bytes(0));
        }

        // 返回输出量和 tokenB 余额
        tokenBBalance = IERC20(tokenB).balanceOf(address(this));
        return (amountOut, tokenBBalance);
    }

    // 拆分的内部函数: 计算输出量
    function _calculateOutputAmount(
        address token0,
        address tokenMid,
        uint midTokenBalance,
        uint reserve0,
        uint reserve1
    ) internal pure returns (uint) {
        uint256 FEE_NUMERATOR = 997;
        uint256 FEE_DENOMINATOR = 1000;
        uint feeAdjustedBalance = midTokenBalance * FEE_NUMERATOR;

        return token0 == tokenMid
            ? (feeAdjustedBalance * reserve1) / (FEE_DENOMINATOR + feeAdjustedBalance)
            : (feeAdjustedBalance * reserve0) / (FEE_DENOMINATOR + feeAdjustedBalance);
    }

    // 拆分的内部函数: 执行交换
    function _executeSwap(
        address pair,
        address token0,
        address tokenMid,
        uint amountOut
    ) internal {
        if (token0 == tokenMid) {
            IUniswapV2Pair(pair).swap(0, amountOut, address(this), new bytes(0));
        } else {
            IUniswapV2Pair(pair).swap(amountOut, 0, address(this), new bytes(0));
        }
    }

    // 提取利润
    function withdraw(address token) external onlyOwner {
        IERC20(token).transfer(owner, IERC20(token).balanceOf(address(this)));
    }
}