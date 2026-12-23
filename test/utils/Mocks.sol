// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockERC20 is ERC20 {
    constructor(string memory n) ERC20(n, n) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev ERC-777 style token: once armed, the next transfer calls back into `target`.
contract HookToken is MockERC20 {
    address public target;
    bytes public payload;
    bool public called;
    bool public success;
    bytes public returnData;

    constructor() MockERC20("HOOK") {}

    function arm(address target_, bytes calldata payload_) external {
        (target, payload, called) = (target_, payload_, false);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        address t = target;
        if (t != address(0)) {
            target = address(0); // fire once
            called = true;
            (success, returnData) = t.call(payload);
        }
    }
}
