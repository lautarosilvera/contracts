// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";
import {QProof} from "../qproof/QProof.sol";
import {CircuitLib} from "./CircuitLib.sol";
import {Count, Score, ScoreLib} from "./ScoreLib.sol";

/// Scores measured counts against a circuit.
/// `checkReceipt` only checks hashes against qproof.
/// `simulate` runs the gates. Rotation gates are refused until their angle series is ported.
/// The Rust crate in `program/solana-qsim` is still the reference for those gates and for registers above 8 qubits.
contract QSim is Admin {
    QProof public immutable qproof;

    error CircuitMismatch();
    error ResultMismatch();

    event Scored(bytes32 indexed jobId, uint32 fidelityPpm, uint32 tvdPpm, int64 xebPpm);

    constructor(QProof qproof_, address admin_) {
        if (address(qproof_) == address(0)) revert ZeroAddress();
        _initAdmin(admin_);
        qproof = qproof_;
    }

    function circuitHash(uint8 n, bytes calldata circuit) external pure returns (bytes32) {
        return CircuitLib.circuitHash(n, circuit);
    }

    /// sha256 of `bits:count` lines, most-significant qubit first, joined by `\n`. Same text as the Rust helper.
    function countsHash(uint8 numQubits, Count[] calldata counts) external pure returns (bytes32) {
        return _countsHash(numQubits, counts);
    }

    function probabilities(uint8 n, bytes calldata circuit) external pure returns (uint64[] memory) {
        return CircuitLib.probabilities(n, circuit);
    }

    function simulate(uint8 n, bytes calldata circuit, Count[] calldata counts) external pure returns (Score memory) {
        return ScoreLib.score(n, CircuitLib.probabilities(n, circuit), counts);
    }

    /// Scores only when the circuit bytes and the counts are the ones the receipt recorded.
    function simulateReceipt(uint8 n, bytes calldata circuit, Count[] calldata counts, bytes32 jobId)
        external
        returns (Score memory score)
    {
        QProof.Receipt memory receipt = qproof.getReceipt(jobId);
        bytes32 hash = CircuitLib.circuitHash(n, circuit);
        if (hash != receipt.circuitHash) revert CircuitMismatch();
        uint256 shots;
        for (uint256 i = 0; i < counts.length; i++) {
            shots += counts[i].count;
        }
        if (shots != receipt.shots) revert ResultMismatch();
        if (_countsHash(n, counts) != receipt.resultHash) revert ResultMismatch();
        score = ScoreLib.score(n, CircuitLib.probabilities(n, circuit), counts);
        emit Scored(jobId, score.fidelityPpm, score.tvdPpm, score.xebPpm);
    }

    function checkReceipt(uint8 n, bytes calldata circuit, Count[] calldata counts, bytes32 jobId)
        external
        view
        returns (bytes32 hash)
    {
        QProof.Receipt memory receipt = qproof.getReceipt(jobId);
        hash = CircuitLib.circuitHash(n, circuit);
        if (hash != receipt.circuitHash) revert CircuitMismatch();
        uint256 shots;
        for (uint256 i = 0; i < counts.length; i++) {
            shots += counts[i].count;
        }
        if (shots != receipt.shots || _countsHash(n, counts) != receipt.resultHash) revert ResultMismatch();
    }

    /// Same text as the Rust helper: `bits:count` lines, most-significant qubit first, joined by `\n`.
    function _countsHash(uint8 numQubits, Count[] calldata counts) private pure returns (bytes32) {
        uint256 n = counts.length;
        uint256 digits;
        for (uint256 i = 0; i < n; i++) {
            uint256 v = counts[i].count;
            uint256 d = 1;
            while (v >= 10) {
                v /= 10;
                d++;
            }
            digits += d;
        }
        uint256 len = n == 0 ? 0 : (n - 1) + n * (uint256(numQubits) + 1) + digits;
        bytes memory text = new bytes(len);
        uint256 p;
        for (uint256 i = 0; i < n; i++) {
            if (i > 0) text[p++] = bytes1("\n");
            for (uint256 q = numQubits; q > 0; q--) {
                uint256 bit = (uint256(counts[i].outcome) >> (q - 1)) & 1;
                text[p++] = bit == 1 ? bytes1("1") : bytes1("0");
            }
            text[p++] = bytes1(":");
            uint256 v = counts[i].count;
            uint256 d = 1;
            uint256 t = v;
            while (t >= 10) {
                t /= 10;
                d++;
            }
            uint256 end = p + d;
            for (uint256 k = end; k > p; k--) {
                text[k - 1] = bytes1(uint8(48 + (v % 10)));
                v /= 10;
            }
            p = end;
        }
        return sha256(text);
    }
}
