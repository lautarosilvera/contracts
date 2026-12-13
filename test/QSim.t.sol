// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {JobSource, QProof} from "../src/qproof/QProof.sol";
import {Count, Score} from "../src/qsim/ScoreLib.sol";
import {QSim} from "../src/qsim/QSim.sol";
import {CircuitLib} from "../src/qsim/CircuitLib.sol";

contract QSimTest is Test {
    QProof internal proof;
    QSim internal sim;

    function setUp() public {
        proof = new QProof(address(this), address(this));
        sim = new QSim(proof, address(this));
    }

    function testCircuitAndCountsHashesMatchSha256() public view {
        assertEq(sim.circuitHash(1, hex"0000"), hex"eb142b0cae0baa72a767ebc0823d1be94e14c5bfc52d8e417fc4302fceb6240c");
        assertEq(
            sim.circuitHash(2, hex"0000200001"),
            hex"1e14ef74b4145d43b92ccdabac175753185b57664a2a1b7ce2fc7953df067c45"
        );

        Count[] memory one = new Count[](1);
        one[0] = Count(0, 4);
        assertEq(sim.countsHash(1, one), hex"48f03bc9419d2b283c9d08b0c81861d2a9274e92a062b1597b0874fe098ebd2f");

        Count[] memory bell = new Count[](2);
        bell[0] = Count(0, 50);
        bell[1] = Count(3, 50);
        assertEq(sim.countsHash(2, bell), hex"b3d659584ab1b78c6aa2370f60407f7b9f798b66443a1be6b5fd3b83b17bd878");
    }

    function testXFlipsTheBasisState() public view {
        uint64[] memory p = sim.probabilities(1, hex"0100");
        assertEq(p[0], 0);
        assertEq(p[1], uint64(1 << 60));
    }

    function testHadamardSplitsTheAmplitude() public view {
        uint64[] memory p = sim.probabilities(1, hex"0000");
        assertEq(p[0], 576460752312515625);
        assertEq(p[1], 576460752312515625);
    }

    function testBellStateAndPerfectScore() public view {
        uint64[] memory p = sim.probabilities(2, hex"0000200001");
        assertEq(p[0], 576460752312515625);
        assertEq(p[1], 0);
        assertEq(p[2], 0);
        assertEq(p[3], 576460752312515625);

        Count[] memory counts = new Count[](2);
        counts[0] = Count(0, 50);
        counts[1] = Count(3, 50);
        Score memory s = sim.simulate(2, hex"0000200001", counts);
        assertEq(s.shots, 100);
        assertEq(s.outcomes, 2);
        assertEq(s.fidelityPpm, 1_000_000);
        assertEq(s.tvdPpm, 0);
        assertEq(s.xebPpm, 1_000_000);
    }

    function testGroundStateIsAPerfectMatch() public view {
        Count[] memory counts = new Count[](1);
        counts[0] = Count(0, 10);
        Score memory s = sim.simulate(1, hex"", counts);
        assertEq(s.fidelityPpm, 1_000_000);
        assertEq(s.tvdPpm, 0);
        assertEq(s.xebPpm, 1_000_000);
    }

    function testRotationIsHashedButNotSimulated() public {
        bytes memory rx = hex"100000000000";
        bytes32 hash = sim.circuitHash(1, rx);
        assertTrue(hash != bytes32(0));
        vm.expectRevert(abi.encodeWithSelector(CircuitLib.RotationNotPorted.selector, uint8(0x10)));
        sim.probabilities(1, rx);
    }

    function testSimulateReceiptBindsTheQproofRecord() public {
        bytes memory circuit = hex"0000200001";
        Count[] memory counts = new Count[](2);
        counts[0] = Count(0, 50);
        counts[1] = Count(3, 50);
        bytes32 jobId = bytes32(uint256(1));
        proof.recordJob(jobId, JobSource.Qpu, "ibm_fez", sim.circuitHash(2, circuit), sim.countsHash(2, counts), 100);
        Score memory s = sim.simulateReceipt(2, circuit, counts, jobId);
        assertEq(s.fidelityPpm, 1_000_000);

        vm.expectRevert(QSim.CircuitMismatch.selector);
        sim.simulateReceipt(2, hex"0100", counts, jobId);
    }
}
