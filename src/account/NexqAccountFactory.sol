// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";
import {IEntryPoint} from "../interfaces/IERC4337.sol";
import {NexqAccount, PQAlgorithm} from "./NexqAccount.sol";

/// CREATE2 factory. Only the EntryPoint's sender creator can deploy, which is the ERC-4337 init path.
/// EntryPoint v0.7 keeps `senderCreator()` internal, so the address is passed in.
/// On BSC testnet that address is `0xEFC2c1444eBCC4Db75e7613d20C6a62fF67A167C`.
/// Admin can recover BNB or tokens sent to the factory. It cannot move a user's account.
contract NexqAccountFactory is Admin {
    IEntryPoint public immutable entryPoint;
    address public immutable senderCreator;

    error OnlySenderCreator();
    error EntryPointRequired();

    event AccountCreated(address indexed account, PQAlgorithm algorithm, bytes32 ownerKeyHash, bytes32 salt);

    constructor(IEntryPoint entryPoint_, address senderCreator_, address admin_) {
        if (address(entryPoint_) == address(0) || senderCreator_ == address(0)) revert EntryPointRequired();
        _initAdmin(admin_);
        entryPoint = entryPoint_;
        senderCreator = senderCreator_;
    }

    function getAddress(PQAlgorithm algorithm, bytes32 ownerKeyHash, bytes32 salt) public view returns (address) {
        bytes32 initCodeHash =
            keccak256(abi.encodePacked(type(NexqAccount).creationCode, abi.encode(entryPoint, algorithm, ownerKeyHash)));
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, initCodeHash)))));
    }

    /// Bytes a user operation puts in `initCode` so the EntryPoint deploys the account on first use.
    function initCode(PQAlgorithm algorithm, bytes32 ownerKeyHash, bytes32 salt) external view returns (bytes memory) {
        return abi.encodePacked(address(this), abi.encodeCall(this.createAccount, (algorithm, ownerKeyHash, salt)));
    }

    function createAccount(PQAlgorithm algorithm, bytes32 ownerKeyHash, bytes32 salt) external returns (NexqAccount account) {
        if (msg.sender != senderCreator) revert OnlySenderCreator();
        address predicted = getAddress(algorithm, ownerKeyHash, salt);
        if (predicted.code.length != 0) return NexqAccount(payable(predicted));
        account = new NexqAccount{salt: salt}(entryPoint, algorithm, ownerKeyHash);
        emit AccountCreated(address(account), algorithm, ownerKeyHash, salt);
    }
}
