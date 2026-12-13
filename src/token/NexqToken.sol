// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";

/// BEP-20 with a fixed supply. 6 decimals, 1_000_000_000 whole tokens, minted once to `treasury`.
/// No further mint. Holders can burn their own balance.
/// Admin can recover tokens or BNB sent to this contract. It cannot move holder balances.
contract NexqToken is Admin {
    string public constant name = "nexq";
    string public constant symbol = "NEXQ";
    uint8 public constant decimals = 6;
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 * 10 ** 6;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed owner, address indexed spender, uint256 amount);

    error InsufficientBalance();
    error InsufficientAllowance();

    constructor(address treasury, address admin_) {
        if (treasury == address(0)) revert ZeroAddress();
        _initAdmin(admin_);
        totalSupply = TOTAL_SUPPLY;
        balanceOf[treasury] = TOTAL_SUPPLY;
        emit Transfer(address(0), treasury, TOTAL_SUPPLY);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function increaseAllowance(address spender, uint256 added) external returns (bool) {
        uint256 amount = allowance[msg.sender][spender] + added;
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function decreaseAllowance(address spender, uint256 subtracted) external returns (bool) {
        uint256 current = allowance[msg.sender][spender];
        if (current < subtracted) revert InsufficientAllowance();
        uint256 amount = current - subtracted;
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - amount;
        }
        _transfer(from, to, amount);
        return true;
    }

    function burn(uint256 amount) external {
        uint256 balance = balanceOf[msg.sender];
        if (balance < amount) revert InsufficientBalance();
        balanceOf[msg.sender] = balance - amount;
        totalSupply -= amount;
        emit Transfer(msg.sender, address(0), amount);
    }

    function _transfer(address from, address to, uint256 amount) private {
        if (to == address(0)) revert ZeroAddress();
        uint256 balance = balanceOf[from];
        if (balance < amount) revert InsufficientBalance();
        balanceOf[from] = balance - amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}
