// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";
import {NexqToken} from "./NexqToken.sol";

/// Testnet drip. One claim per address, paid from this contract's $NEXQ balance.
/// The deploy script funds it. It is not a mint, and it is not the public sale.
contract NexqDrip is Admin {
    NexqToken public immutable nexq;
    uint256 public immutable amount;
    mapping(address => bool) public claimed;

    error AlreadyClaimed();
    error Empty();

    event Claimed(address indexed account, uint256 amount);

    constructor(NexqToken nexq_, uint256 amount_, address admin_) {
        if (address(nexq_) == address(0) || amount_ == 0) revert ZeroAddress();
        _initAdmin(admin_);
        nexq = nexq_;
        amount = amount_;
    }

    function claim() external {
        if (claimed[msg.sender]) revert AlreadyClaimed();
        if (nexq.balanceOf(address(this)) < amount) revert Empty();
        claimed[msg.sender] = true;
        nexq.transfer(msg.sender, amount);
        emit Claimed(msg.sender, amount);
    }
}
