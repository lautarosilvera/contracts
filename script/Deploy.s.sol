// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {IEntryPoint} from "../src/interfaces/IERC4337.sol";
import {NexqAccountFactory} from "../src/account/NexqAccountFactory.sol";
import {QProof} from "../src/qproof/QProof.sol";
import {NexqToken} from "../src/token/NexqToken.sol";
import {QEntropy} from "../src/qentropy/QEntropy.sol";
import {QSim} from "../src/qsim/QSim.sol";
import {QuantumNames} from "../src/names/QuantumNames.sol";
import {NexqDrip} from "../src/token/NexqDrip.sol";

/// Stand-in used only on a local chain (31337). BSC must pass ENTRY_POINT for a real EntryPoint v0.8.
contract LocalEntryPoint {
    address public senderCreator;

    constructor(address creator) {
        senderCreator = creator;
    }

    receive() external payable {}
}

/// Deploys the nexq set. Prints addresses. Does not write them into the backend.
contract Deploy is Script {
    /// Canonical ERC-4337 v0.7 EntryPoint. `senderCreator()` is internal on this build.
    address constant BSC_ENTRY_POINT = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;
    /// SenderCreator deployed by that EntryPoint. Same address on every chain that has it.
    address constant BSC_SENDER_CREATOR = 0xEFC2c1444eBCC4Db75e7613d20C6a62fF67A167C;

    function _pk() internal view returns (uint256) {
        string memory raw = vm.envExists("PRIVATE_KEY") ? vm.envString("PRIVATE_KEY") : vm.envString("DEPLOYER_PRIVATE_KEY");
        bytes memory rawBytes = bytes(raw);
        if (rawBytes.length < 2 || rawBytes[0] != "0" || rawBytes[1] != "x") raw = string.concat("0x", raw);
        return vm.parseUint(raw);
    }

    function run() external {
        uint256 pk = _pk();
        address deployer = vm.addr(pk);
        address authority = vm.envOr("AUTHORITY", deployer);
        address relayer = vm.envOr("RELAYER", deployer);
        uint256 minStake = vm.envOr("MIN_STAKE", uint256(1_000_000));
        uint256 namePrice = vm.envOr("NAME_PRICE", uint256(1_000_000));
        uint256 dripAmount = vm.envOr("DRIP_AMOUNT", uint256(10_000_000));
        uint256 dripFund = vm.envOr("DRIP_FUND", uint256(10_000 * 1_000_000));

        vm.startBroadcast(pk);

        address entryPoint;
        address senderCreator;
        if (block.chainid == 31337) {
            LocalEntryPoint local = new LocalEntryPoint(deployer);
            entryPoint = address(local);
            senderCreator = local.senderCreator();
        } else if (block.chainid == 97) {
            entryPoint = vm.envOr("ENTRY_POINT", BSC_ENTRY_POINT);
            senderCreator = vm.envOr("SENDER_CREATOR", BSC_SENDER_CREATOR);
        } else {
            entryPoint = vm.envAddress("ENTRY_POINT");
            senderCreator = vm.envAddress("SENDER_CREATOR");
        }

        address admin = deployer;
        NexqAccountFactory factory = new NexqAccountFactory(IEntryPoint(entryPoint), senderCreator, admin);
        QProof qproof = new QProof(admin, relayer);
        NexqToken token = new NexqToken(authority, admin);
        QEntropy qentropy = new QEntropy(qproof, token, minStake, admin);
        QSim qsim = new QSim(qproof, admin);
        QuantumNames names = new QuantumNames(token, namePrice, admin);
        NexqDrip drip = new NexqDrip(token, dripAmount, admin);
        token.transfer(address(drip), dripFund);

        vm.stopBroadcast();

        console2.log("chainId", block.chainid);
        console2.log("admin", admin);
        console2.log("entryPoint", entryPoint);
        console2.log("senderCreator", senderCreator);
        console2.log("factory", address(factory));
        console2.log("qproof", address(qproof));
        console2.log("token", address(token));
        console2.log("qentropy", address(qentropy));
        console2.log("qsim", address(qsim));
        console2.log("names", address(names));
        console2.log("drip", address(drip));
    }
}
