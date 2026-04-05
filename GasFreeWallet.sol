// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20 {
    function approve(address spender, uint256 amount) external returns (bool);
}

/// @title GasFreeWallet - Minimal proxy wallet for GasFree transfers
/// @notice Deployed via CREATE2 by GasFreeController. Auto-approves controller for max tokens.
contract GasFreeWallet {
    address public owner;
    address public controller;
    bool private _initialized;

    function initialize(address _owner) external {
        require(!_initialized, "already initialized");
        _initialized = true;
        owner = _owner;
        controller = msg.sender; // GasFreeController deploys this
    }

    /// @notice Approve a token for the controller (called by controller after deploy)
    function approveToken(address token) external {
        require(msg.sender == controller, "only controller");
        IERC20(token).approve(controller, type(uint256).max);
    }

    /// @notice Withdraw tokens (only owner can call)
    function withdraw(address token, address to, uint256 amount) external {
        require(msg.sender == owner, "only owner");
        IERC20(token).approve(to, amount);
    }
}
