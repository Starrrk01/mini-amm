// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {MiniAMM} from "../src/MiniAMM.sol";
import {BaseTest} from "./utils/BaseTest.sol";
import {MockERC20} from "./utils/Mocks.sol";

/// Performs random deposits, withdrawals and swaps and records any broken property.
contract Handler is Test {
    MiniAMM internal amm;
    MockERC20 internal a;
    MockERC20 internal b;

    bool public kDecreased;
    bool public shareValueDecreased;

    constructor(MiniAMM amm_, MockERC20 a_, MockERC20 b_) {
        (amm, a, b) = (amm_, a_, b_);
        a.approve(address(amm), type(uint256).max);
        b.approve(address(amm), type(uint256).max);
    }

    function add(uint256 x, uint256 y) external {
        x = bound(x, 1e6, 1e21);
        y = bound(y, 1e6, 1e21);
        (uint256 rA, uint256 rB, uint256 s) = _state();
        // skip deposits that would mint zero shares
        uint256 optimalB = amm.quote(x, rA, rB);
        (uint256 useA, uint256 useB) = optimalB <= y ? (x, optimalB) : (amm.quote(y, rB, rA), y);
        if (useA * s / rA == 0 || useB * s / rB == 0) return;

        a.mint(address(this), x);
        b.mint(address(this), y);
        amm.addLiquidity(x, y, 0);
        _checkShareValue(rA, rB, s);
    }

    function remove(uint256 shares) external {
        uint256 owned = amm.balanceOf(address(this));
        if (owned == 0) return;
        shares = bound(shares, 1, owned);
        (uint256 rA, uint256 rB, uint256 s) = _state();
        if (shares * rA / s == 0 || shares * rB / s == 0) return;
        amm.removeLiquidity(shares, 0, 0);
        _checkShareValue(rA, rB, s);
    }

    function swap(uint256 amountIn, bool aToB) external {
        amountIn = bound(amountIn, 1, 1e21);
        (uint256 rA, uint256 rB,) = _state();
        (uint256 rIn, uint256 rOut) = aToB ? (rA, rB) : (rB, rA);
        if (amm.getAmountOut(amountIn, rIn, rOut) == 0) return;
        MockERC20 tokenIn = aToB ? a : b;
        tokenIn.mint(address(this), amountIn);
        amm.swap(tokenIn, amountIn, 0, address(this));
        if (amm.reserveA() * amm.reserveB() < rA * rB) kDecreased = true;
    }

    function _state() internal view returns (uint256, uint256, uint256) {
        return (amm.reserveA(), amm.reserveB(), amm.totalSupply());
    }

    /// reserve / totalSupply must never go down for either token.
    function _checkShareValue(uint256 rA, uint256 rB, uint256 s) internal {
        if (amm.reserveA() * s < rA * amm.totalSupply() || amm.reserveB() * s < rB * amm.totalSupply()) {
            shareValueDecreased = true;
        }
    }
}

contract MiniAMMInvariantTest is BaseTest {
    Handler internal handler;

    function setUp() public override {
        super.setUp();
        _add(alice, 1e20, 4e20);
        handler = new Handler(amm, a, b);
        targetContract(address(handler));
    }

    function invariant_KNeverDecreasesOnSwap() public view {
        assertFalse(handler.kDecreased());
    }

    function invariant_ShareValueNeverDecreases() public view {
        assertFalse(handler.shareValueDecreased());
    }

    function invariant_ReservesMatchBalances() public view {
        assertEq(amm.reserveA(), a.balanceOf(address(amm)));
        assertEq(amm.reserveB(), b.balanceOf(address(amm)));
    }
}
