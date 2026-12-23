// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title MiniAMM — a constant-product market maker (Uniswap V2 idea) for ONE pair of tokens
/// @notice x * y = k. Liquidity providers deposit both tokens and receive LP shares (this contract IS the LP token).
///         Traders swap one token for the other and pay a 0.3% fee that stays in the pool.
contract MiniAMM is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============================================================
    //  PROVIDED PART (identical to the student starter file)
    // ============================================================
    uint256 public constant MINIMUM_LIQUIDITY = 1000;   // shares locked forever at the first deposit
    address public constant DEAD = address(0xdEaD);     // where the locked shares live
    uint256 public constant FEE_NUMERATOR = 997;        // 0.3% fee  ->  trader keeps 997/1000 of the input
    uint256 public constant FEE_DENOMINATOR = 1000;

    IERC20 public immutable tokenA;
    IERC20 public immutable tokenB;
    uint256 public reserveA;    // the pool's INTERNAL accounting of tokenA (not balanceOf!)
    uint256 public reserveB;

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event Swap(address indexed sender, address indexed tokenIn, uint256 amountIn, uint256 amountOut, address indexed to);

    constructor(IERC20 a, IERC20 b) ERC20("MiniAMM LP", "MLP") {
        require(address(a) != address(0) && address(b) != address(0), "zero token");
        require(address(a) != address(b), "identical tokens");
        tokenA = a;
        tokenB = b;
    }

    // ============================================================
    //  IMPLEMENTATION
    // ============================================================

    // ------------------------------------------------------------
    // Pure math
    // ------------------------------------------------------------

    /// @notice Amount of the other token that matches `amountIn` at the current pool ratio (no fee).
    /// @param amountIn Amount of the input-side token.
    /// @param reserveIn Reserve of the input-side token.
    /// @param reserveOut Reserve of the other token.
    /// @return The matching amount, rounded down.
    function quote(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountIn > 0, "zero amount");
        require(reserveIn > 0 && reserveOut > 0, "no liquidity");
        return amountIn * reserveOut / reserveIn;
    }

    /// @notice Output of an exact-input swap after the 0.3% fee.
    /// @param amountIn Amount paid to the pool.
    /// @param reserveIn Reserve of the token being paid in.
    /// @param reserveOut Reserve of the token being bought.
    /// @return The output amount, rounded down in favour of the pool. It can be 0 for dust inputs.
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountIn > 0, "zero amount");
        require(reserveIn > 0 && reserveOut > 0, "no liquidity");
        uint256 inWithFee = amountIn * FEE_NUMERATOR;
        return inWithFee * reserveOut / (reserveIn * FEE_DENOMINATOR + inWithFee);
    }

    /// @notice Input required to receive `amountOut` from a swap, fee included.
    /// @param amountOut Desired output amount, must be below `reserveOut`.
    /// @param reserveIn Reserve of the token being paid in.
    /// @param reserveOut Reserve of the token being bought.
    /// @return The input amount: the integer quotient plus one, in favour of the pool.
    function getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountOut > 0, "zero amount");
        require(reserveIn > 0 && amountOut < reserveOut, "no liquidity");
        uint256 numerator = reserveIn * amountOut * FEE_DENOMINATOR;
        uint256 denominator = (reserveOut - amountOut) * FEE_NUMERATOR;
        return numerator / denominator + 1;
    }

    // ------------------------------------------------------------
    // Liquidity
    // ------------------------------------------------------------

    /// @notice Deposits both tokens at the pool ratio and mints LP shares. Approve both tokens first.
    /// @dev The first deposit sets the price and locks MINIMUM_LIQUIDITY shares at DEAD.
    /// @param amountADesired Maximum amount of tokenA to deposit.
    /// @param amountBDesired Maximum amount of tokenB to deposit.
    /// @param minShares Minimum shares the caller accepts (slippage protection).
    /// @return usedA Amount of tokenA actually pulled.
    /// @return usedB Amount of tokenB actually pulled.
    /// @return shares LP shares minted to the caller.
    function addLiquidity(uint256 amountADesired, uint256 amountBDesired, uint256 minShares)
        external
        nonReentrant
        returns (uint256 usedA, uint256 usedB, uint256 shares)
    {
        require(amountADesired > 0 && amountBDesired > 0, "zero amount");

        uint256 supply = totalSupply();
        if (supply == 0) {
            (usedA, usedB) = (amountADesired, amountBDesired);
            uint256 liquidity = Math.sqrt(usedA * usedB);
            require(liquidity > MINIMUM_LIQUIDITY, "insufficient liquidity");
            shares = liquidity - MINIMUM_LIQUIDITY;
        } else {
            uint256 optimalB = quote(amountADesired, reserveA, reserveB);
            if (optimalB <= amountBDesired) {
                (usedA, usedB) = (amountADesired, optimalB);
            } else {
                (usedA, usedB) = (quote(amountBDesired, reserveB, reserveA), amountBDesired);
            }
            shares = Math.min(usedA * supply / reserveA, usedB * supply / reserveB);
        }
        require(shares > 0 && shares >= minShares, "insufficient shares");

        tokenA.safeTransferFrom(msg.sender, address(this), usedA);
        tokenB.safeTransferFrom(msg.sender, address(this), usedB);

        if (supply == 0) _mint(DEAD, MINIMUM_LIQUIDITY);
        _mint(msg.sender, shares);
        reserveA += usedA;
        reserveB += usedB;

        emit LiquidityAdded(msg.sender, usedA, usedB, shares);
    }

    /// @notice Burns LP shares and returns the proportional part of both reserves.
    /// @param shares LP shares to burn.
    /// @param minAmountA Minimum tokenA the caller accepts.
    /// @param minAmountB Minimum tokenB the caller accepts.
    /// @return amountA tokenA sent to the caller, rounded down.
    /// @return amountB tokenB sent to the caller, rounded down.
    function removeLiquidity(uint256 shares, uint256 minAmountA, uint256 minAmountB)
        external
        nonReentrant
        returns (uint256 amountA, uint256 amountB)
    {
        require(shares > 0, "zero shares");

        uint256 supply = totalSupply();
        require(supply > 0, "no liquidity");
        amountA = shares * reserveA / supply;
        amountB = shares * reserveB / supply;
        require(amountA > 0 && amountB > 0, "zero output");
        require(amountA >= minAmountA && amountB >= minAmountB, "slippage");

        _burn(msg.sender, shares); // reverts if the caller does not own enough shares
        reserveA -= amountA;
        reserveB -= amountB;

        tokenA.safeTransfer(msg.sender, amountA);
        tokenB.safeTransfer(msg.sender, amountB);

        emit LiquidityRemoved(msg.sender, amountA, amountB, shares);
    }

    // ------------------------------------------------------------
    // Swap
    // ------------------------------------------------------------

    /// @notice Swaps an exact amount of one pool token for the other.
    /// @param tokenIn Token being sold: tokenA or tokenB.
    /// @param amountIn Amount of `tokenIn` pulled from the caller.
    /// @param minAmountOut Minimum output the caller accepts (slippage protection).
    /// @param to Recipient of the bought token.
    /// @return amountOut Amount of the other token sent to `to`.
    function swap(IERC20 tokenIn, uint256 amountIn, uint256 minAmountOut, address to)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        bool aToB = tokenIn == tokenA;
        require(aToB || tokenIn == tokenB, "invalid token");
        require(to != address(0), "zero recipient");

        (IERC20 tokenOut, uint256 reserveIn, uint256 reserveOut) =
            aToB ? (tokenB, reserveA, reserveB) : (tokenA, reserveB, reserveA);

        amountOut = getAmountOut(amountIn, reserveIn, reserveOut); // reverts on an empty pool
        require(amountOut > 0 && amountOut >= minAmountOut, "insufficient output");

        tokenIn.safeTransferFrom(msg.sender, address(this), amountIn);

        if (aToB) {
            reserveA = reserveIn + amountIn;
            reserveB = reserveOut - amountOut;
        } else {
            reserveB = reserveIn + amountIn;
            reserveA = reserveOut - amountOut;
        }

        tokenOut.safeTransfer(to, amountOut);

        emit Swap(msg.sender, address(tokenIn), amountIn, amountOut, to);
    }

    // ------------------------------------------------------------
    // Donations
    // ------------------------------------------------------------

    /// @notice Sets the reserves to the pool's real token balances. Callable by anyone.
    /// @dev nonReentrant: a call in the middle of a deposit would count the incoming tokens twice.
    function sync() external nonReentrant {
        reserveA = tokenA.balanceOf(address(this));
        reserveB = tokenB.balanceOf(address(this));
    }

    /// @notice Sends any balance above the reserves to `to`. Callable by anyone.
    /// @dev nonReentrant: mid-operation the pool temporarily holds tokens that are not surplus.
    /// @param to Recipient of the surplus.
    function skim(address to) external nonReentrant {
        require(to != address(0), "zero recipient");
        uint256 excessA = tokenA.balanceOf(address(this)) - reserveA;
        uint256 excessB = tokenB.balanceOf(address(this)) - reserveB;
        if (excessA > 0) tokenA.safeTransfer(to, excessA);
        if (excessB > 0) tokenB.safeTransfer(to, excessB);
    }
}
