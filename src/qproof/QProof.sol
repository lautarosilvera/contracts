// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";

/// Where a job's results came from. Stored on every receipt so a simulator run cannot be passed off as hardware.
enum JobSource {
    LocalSimulator,
    CloudEmulator,
    Qpu
}

/// QPU job receipts. Hashes only: the circuit and the raw counts stay off chain.
/// Same fields as the Solana qproof program. `blockNumber` replaces the Solana slot.
/// `admin` rotates the relayer and can recover BNB or tokens sent here by mistake.
contract QProof is Admin {
    uint256 public constant MAX_BACKEND_LEN = 32;

    struct Receipt {
        bytes32 jobId;
        JobSource source;
        string backend;
        bytes32 circuitHash;
        bytes32 resultHash;
        uint32 shots;
        address relayer;
        uint64 index;
        uint64 blockNumber;
        uint64 timestamp;
    }

    address public relayer;
    uint64 public receiptCount;

    mapping(bytes32 jobId => Receipt) private _receipts;
    mapping(bytes32 jobId => bool) public recorded;

    error InvalidBackend();
    error ZeroShots();
    error AlreadyRecorded();
    error UnknownReceipt();

    event RelayerSet(address indexed relayer);
    event ReceiptRecorded(
        uint64 indexed index,
        bytes32 indexed jobId,
        JobSource source,
        string backend,
        bytes32 circuitHash,
        bytes32 resultHash,
        uint32 shots
    );

    constructor(address admin_, address relayer_) {
        if (relayer_ == address(0)) revert Unauthorized();
        _initAdmin(admin_);
        relayer = relayer_;
        emit RelayerSet(relayer_);
    }

    function setRelayer(address next) external onlyAdmin {
        if (next == address(0)) revert Unauthorized();
        relayer = next;
        emit RelayerSet(next);
    }

    function recordJob(
        bytes32 jobId,
        JobSource source,
        string calldata backend,
        bytes32 circuitHash,
        bytes32 resultHash,
        uint32 shots
    ) external returns (uint64 index) {
        if (msg.sender != relayer) revert Unauthorized();
        if (bytes(backend).length == 0 || bytes(backend).length > MAX_BACKEND_LEN) revert InvalidBackend();
        if (shots == 0) revert ZeroShots();
        if (recorded[jobId]) revert AlreadyRecorded();

        index = receiptCount;
        _receipts[jobId] = Receipt({
            jobId: jobId,
            source: source,
            backend: backend,
            circuitHash: circuitHash,
            resultHash: resultHash,
            shots: shots,
            relayer: msg.sender,
            index: index,
            blockNumber: uint64(block.number),
            timestamp: uint64(block.timestamp)
        });
        recorded[jobId] = true;
        receiptCount = index + 1;
        emit ReceiptRecorded(index, jobId, source, backend, circuitHash, resultHash, shots);
    }

    function getReceipt(bytes32 jobId) external view returns (Receipt memory) {
        if (!recorded[jobId]) revert UnknownReceipt();
        return _receipts[jobId];
    }
}
