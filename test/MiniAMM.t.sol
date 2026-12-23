// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {BaseTest} from "./utils/BaseTest.sol";
import {MiniAMM} from "../src/MiniAMM.sol";

contract MiniAMMTest is BaseTest {
    // ---------------- pure math (expected values computed off-chain) ----------------

    function test_GetAmountOut_ReferenceValues() public view {
        assertEq(amm.getAmountOut(100, 1000, 1000), 90);
        assertEq(amm.getAmountOut(100_000, 1_000_000, 4_000_000), 362_644);
        assertEq(amm.getAmountOut(1, 1000, 1000), 0);
        assertEq(amm.getAmountOut(1000, 5000, 100_000), 16_624);
        assertEq(amm.getAmountOut(50e18, 1000e18, 500e18), 23_741_486_879_077_963_518);
    }

    function test_PureMath_RevertsOnZero() public {
        vm.expectRevert("zero amount");
        amm.getAmountOut(0, 1, 1);
        vm.expectRevert("no liquidity");
        amm.getAmountOut(1, 0, 1);
        vm.expectRevert("no liquidity");
        amm.quote(1, 1, 0);
        vm.expectRevert("zero amount");
        amm.quote(0, 1, 1);
    }

    function test_GetAmountIn() public {
        assertEq(amm.getAmountIn(90, 1000, 1000), 100);
        vm.expectRevert("no liquidity");
        amm.getAmountIn(1000, 1000, 1000);
        vm.expectRevert("zero amount");
        amm.getAmountIn(0, 1000, 1000);
    }

    // ---------------- add liquidity ----------------

    function test_FirstDeposit_LocksMinimumLiquidity() public {
        uint256 shares = _add(alice, 1_000_000, 4_000_000);
        assertEq(shares, 1_999_000);
        assertEq(amm.balanceOf(amm.DEAD()), 1000);
        assertEq(amm.totalSupply(), 2_000_000);
        assertEq(amm.reserveA(), 1_000_000);
        assertEq(amm.reserveB(), 4_000_000);
    }

    function test_FirstDeposit_RevertsIfTooSmall() public {
        vm.prank(alice);
        vm.expectRevert("insufficient liquidity");
        amm.addLiquidity(1000, 1000, 0);
    }

    function test_SecondDeposit_Proportional() public {
        _add(alice, 1_000_000, 4_000_000);
        assertEq(_add(bob, 500_000, 2_000_000), 1_000_000);
    }

    function test_UnbalancedDeposit_ExtraBIsNotPulled() public {
        _add(alice, 1_000_000, 4_000_000);
        uint256 before = b.balanceOf(bob);
        _add(bob, 1000, 999_999);
        assertEq(before - b.balanceOf(bob), 4000);
    }

    function test_UnbalancedDeposit_ExtraAIsNotPulled() public {
        _add(alice, 1_000_000, 4_000_000);
        uint256 before = a.balanceOf(bob);
        _add(bob, 999_999, 4000);
        assertEq(before - a.balanceOf(bob), 1000);
    }

    function test_AddLiquidity_MinShares() public {
        vm.prank(alice);
        vm.expectRevert("insufficient shares");
        amm.addLiquidity(1_000_000, 4_000_000, 1_999_001);
    }

    function test_AddLiquidity_NoApprovalHasNoSideEffects() public {
        address carol = makeAddr("carol");
        a.mint(carol, 1e6);
        b.mint(carol, 1e6);
        vm.prank(carol);
        vm.expectRevert();
        amm.addLiquidity(1e6, 1e6, 0);
        assertEq(amm.totalSupply(), 0);
        assertEq(amm.reserveA(), 0);
    }

    // ---------------- remove liquidity ----------------

    function test_RemoveLiquidity() public {
        uint256 shares = _add(alice, 1_000_000, 4_000_000);
        vm.prank(alice);
        (uint256 x, uint256 y) = amm.removeLiquidity(shares / 2, 0, 0);
        assertEq(x, 499_750);
        assertEq(y, 1_999_000);
        assertEq(amm.reserveA(), 500_250);
    }

    function test_LastProvider_LeavesLockedLiquidity() public {
        uint256 shares = _add(alice, 1_000_000, 4_000_000);
        vm.prank(alice);
        amm.removeLiquidity(shares, 0, 0);
        assertEq(amm.totalSupply(), 1000);
        assertEq(amm.reserveA(), 500);
        assertEq(amm.reserveB(), 2000);
    }

    function test_RemoveLiquidity_Reverts() public {
        uint256 shares = _add(alice, 1_000_000, 4_000_000);
        vm.startPrank(alice);
        vm.expectRevert("zero shares");
        amm.removeLiquidity(0, 0, 0);
        vm.expectRevert("slippage");
        amm.removeLiquidity(shares, 1_000_000, 0);
        vm.expectRevert(); // more than owned
        amm.removeLiquidity(shares + 1, 0, 0);
        vm.stopPrank();
    }

    // ---------------- swap ----------------

    function test_Swap_AToB() public {
        _add(alice, 1_000_000, 4_000_000);
        uint256 before = b.balanceOf(alice);
        vm.prank(bob);
        uint256 out = amm.swap(a, 100_000, 362_644, alice);
        assertEq(out, 362_644);
        assertEq(b.balanceOf(alice) - before, out);
        assertEq(amm.reserveA(), 1_100_000);
        assertEq(amm.reserveB(), 3_637_356);
    }

    function test_Swap_BToA() public {
        _add(alice, 1_000_000, 4_000_000);
        vm.prank(bob);
        uint256 out = amm.swap(b, 400_000, 0, bob);
        assertEq(out, 90_661);
        assertEq(amm.reserveB(), 4_400_000);
        assertEq(amm.reserveA(), 909_339);
    }

    function test_Swap_MinAmountOut() public {
        _add(alice, 1_000_000, 4_000_000);
        vm.prank(bob);
        vm.expectRevert("insufficient output");
        amm.swap(a, 100_000, 362_645, bob);
    }

    function test_Swap_InvalidInputs() public {
        vm.startPrank(bob);
        vm.expectRevert("no liquidity");
        amm.swap(a, 1, 0, bob);
        vm.expectRevert("invalid token");
        amm.swap(amm, 1, 0, bob);
        vm.expectRevert("zero recipient");
        amm.swap(a, 1, 0, address(0));
        vm.stopPrank();
    }

    // ---------------- donations ----------------

    function test_DonationDoesNotMovePrice() public {
        _add(alice, 1_000_000, 4_000_000);
        a.mint(address(amm), 5_000_000);
        vm.prank(bob);
        assertEq(amm.swap(a, 100_000, 0, bob), 362_644);
    }

    function test_Sync() public {
        _add(alice, 1_000_000, 4_000_000);
        a.mint(address(amm), 7);
        amm.sync();
        assertEq(amm.reserveA(), 1_000_007);
    }

    function test_Skim() public {
        _add(alice, 1_000_000, 4_000_000);
        b.mint(address(amm), 7);
        address carol = makeAddr("carol");
        amm.skim(carol);
        assertEq(b.balanceOf(carol), 7);
        assertEq(amm.reserveB(), 4_000_000);
    }

    /// The classic inflation attack, even with sync(), costs the attacker money.
    function test_InflationAttack_IsUnprofitable() public {
        uint256 startA = a.balanceOf(alice);
        uint256 startB = b.balanceOf(alice);
        uint256 attackerShares = _add(alice, 1001, 1001);
        vm.startPrank(alice);
        a.transfer(address(amm), 1e18);
        b.transfer(address(amm), 1e18);
        amm.sync();
        vm.stopPrank();

        _add(bob, 10e18, 10e18);

        vm.prank(alice);
        amm.removeLiquidity(attackerShares, 0, 0);
        assertLt(a.balanceOf(alice), startA);
        assertLt(b.balanceOf(alice), startB);
    }

    // ---------------- fuzz ----------------

    function testFuzz_AmountOutBelowReserve(uint256 x, uint256 rIn, uint256 rOut) public view {
        x = bound(x, 1, type(uint112).max);
        rIn = bound(rIn, 1, type(uint112).max);
        rOut = bound(rOut, 1, type(uint112).max);
        assertLt(amm.getAmountOut(x, rIn, rOut), rOut);
    }

    function testFuzz_AmountInBuysAtLeastAmountOut(uint256 out, uint256 rIn, uint256 rOut) public view {
        rIn = bound(rIn, 1, type(uint96).max);
        rOut = bound(rOut, 2, type(uint96).max);
        // up to 99% of the reserve: draining closer to 100% needs inputs that overflow uint256
        out = bound(out, 1, rOut * 99 / 100);
        uint256 needed = amm.getAmountIn(out, rIn, rOut);
        assertGe(amm.getAmountOut(needed, rIn, rOut), out);
    }
}
