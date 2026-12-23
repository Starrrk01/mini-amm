// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {MiniAMM} from "../../src/MiniAMM.sol";
import {MockERC20} from "./Mocks.sol";

abstract contract BaseTest is Test {
    MockERC20 internal a;
    MockERC20 internal b;
    MiniAMM internal amm;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public virtual {
        a = new MockERC20("A");
        b = new MockERC20("B");
        amm = new MiniAMM(a, b);
        _fund(alice);
        _fund(bob);
    }

    function _fund(address who) internal {
        a.mint(who, 1e30);
        b.mint(who, 1e30);
        vm.startPrank(who);
        a.approve(address(amm), type(uint256).max);
        b.approve(address(amm), type(uint256).max);
        vm.stopPrank();
    }

    function _add(address who, uint256 x, uint256 y) internal returns (uint256 shares) {
        vm.prank(who);
        (,, shares) = amm.addLiquidity(x, y, 0);
    }
}
