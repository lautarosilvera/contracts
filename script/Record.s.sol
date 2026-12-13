// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {JobSource, QProof} from "../src/qproof/QProof.sol";

/// Records one QProof receipt. The key stays in contracts/.env. Do not pass it on the command line.
contract Record is Script {
    function _pk() internal view returns (uint256) {
        string memory raw = vm.envExists("PRIVATE_KEY") ? vm.envString("PRIVATE_KEY") : vm.envString("DEPLOYER_PRIVATE_KEY");
        bytes memory rawBytes = bytes(raw);
        if (rawBytes.length < 2 || rawBytes[0] != "0" || rawBytes[1] != "x") raw = string.concat("0x", raw);
        return vm.parseUint(raw);
    }

    function run() external {
        QProof qproof = QProof(payable(vm.envAddress("QPROOF")));
        vm.startBroadcast(_pk());
        qproof.recordJob(
            vm.envBytes32("JOB_ID"),
            JobSource(uint8(vm.envUint("JOB_SOURCE"))),
            vm.envString("JOB_BACKEND"),
            vm.envBytes32("CIRCUIT_HASH"),
            vm.envBytes32("RESULT_HASH"),
            uint32(vm.envUint("JOB_SHOTS"))
        );
        vm.stopBroadcast();
    }
}
