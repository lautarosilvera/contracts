// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// ERC-4337 v0.8 types the account has to match.
/// Field order is the packed user-operation layout. Do not reorder it.
struct PackedUserOperation {
    address sender;
    uint256 nonce;
    bytes initCode;
    bytes callData;
    bytes32 accountGasLimits;
    uint256 preVerificationGas;
    bytes32 gasFees;
    bytes paymasterAndData;
    bytes signature;
}

interface IAccount {
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        returns (uint256 validationData);
}

/// The account only needs the EntryPoint address. v0.7 does not expose `senderCreator()` externally.
interface IEntryPoint {
    function getNonce(address sender, uint192 key) external view returns (uint256 nonce);
}
