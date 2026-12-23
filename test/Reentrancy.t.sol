// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {MiniAMM} from "../src/MiniAMM.sol";
import {MockERC20, HookToken} from "./utils/Mocks.sol";

/// The hook token re-enters the pool in the middle of a transfer.
contract ReentrancyTest is Test {
    MockERC20 internal a;
    HookToken internal h;
    MiniAMM internal amm;

    function setUp() public {
        a = new MockERC20("A");
        h = new HookToken();
        amm = new MiniAMM(a, h);
        a.mint(address(this), 1e30);
        h.mint(address(this), 1e30);
        a.approve(address(amm), type(uint256).max);
        h.approve(address(amm), type(uint256).max);
        amm.addLiquidity(1e18, 1e18, 0);
    }

    function _assertBlocked() internal view {
        assertTrue(h.called(), "hook did not fire");
        assertFalse(h.success(), "re-entrancy succeeded");
        assertEq(bytes4(h.returnData()), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
    }

    function test_Swap_CannotReenterSwap() public {
        h.arm(address(amm), abi.encodeCall(amm.swap, (a, 1e15, 0, address(this))));
        amm.swap(a, 1e15, 0, address(this));
        _assertBlocked();
    }

    function test_AddLiquidity_CannotReenterSync() public {
        h.arm(address(amm), abi.encodeCall(amm.sync, ()));
        amm.addLiquidity(1e17, 1e17, 0);
        _assertBlocked();
        assertEq(amm.reserveA(), a.balanceOf(address(amm)));
    }

    function test_AddLiquidity_CannotReenterAdd() public {
        h.arm(address(amm), abi.encodeCall(amm.addLiquidity, (1e15, 1e15, 0)));
        amm.addLiquidity(1e17, 1e17, 0);
        _assertBlocked();
    }

    function test_RemoveLiquidity_CannotReenterRemove() public {
        h.arm(address(amm), abi.encodeCall(amm.removeLiquidity, (1e15, 0, 0)));
        amm.removeLiquidity(1e16, 0, 0);
        _assertBlocked();
    }

    function test_Swap_CannotReenterSkim() public {
        h.arm(address(amm), abi.encodeCall(amm.skim, (address(this))));
        amm.swap(a, 1e15, 0, address(this));
        _assertBlocked();
    }
}
