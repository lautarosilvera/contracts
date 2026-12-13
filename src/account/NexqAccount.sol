// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IAccount, IEntryPoint, PackedUserOperation} from "../interfaces/IERC4337.sol";
import {Precompile} from "../pq/Precompile.sol";

/// Which BEP-736 precompile this account calls. Chosen when the account is created.
enum PQAlgorithm {
    MLDSA44,
    SLHDSASHA2128s
}

/// ERC-4337 account. The owner is a post-quantum key.
/// The contract stores keccak256 of the public key. The key and the signature travel in the user operation.
/// There is no ECDSA owner. A bundler's signature only gets the operation included.
contract NexqAccount is IAccount {
    uint256 private constant SIG_VALIDATION_FAILED = 1;

    IEntryPoint public immutable entryPoint;
    PQAlgorithm public immutable algorithm;
    bytes32 public immutable ownerKeyHash;

    error OnlyEntryPoint();
    error PrefundFailed();
    error CallFailed();

    constructor(IEntryPoint entryPoint_, PQAlgorithm algorithm_, bytes32 ownerKeyHash_) {
        require(address(entryPoint_) != address(0), "entry point");
        entryPoint = entryPoint_;
        algorithm = algorithm_;
        ownerKeyHash = ownerKeyHash_;
    }

    modifier onlyEntryPoint() {
        if (msg.sender != address(entryPoint)) revert OnlyEntryPoint();
        _;
    }

    receive() external payable {}

    /// Accept the operation only when the supplied key matches the stored hash and the precompile returns 1.
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        onlyEntryPoint
        returns (uint256 validationData)
    {
        validationData = _verify(userOp.signature, userOpHash) ? 0 : SIG_VALIDATION_FAILED;
        if (missingAccountFunds != 0) {
            (bool paid,) = payable(msg.sender).call{value: missingAccountFunds}("");
            if (!paid) revert PrefundFailed();
        }
    }

    /// One signed user operation can make one call. `data` empty sends BNB.
    function execute(address target, uint256 value, bytes calldata data) external onlyEntryPoint {
        (bool ok, bytes memory ret) = target.call{value: value}(data);
        if (!ok) _bubble(ret);
    }

    function executeBatch(address[] calldata targets, uint256[] calldata values, bytes[] calldata datas)
        external
        onlyEntryPoint
    {
        uint256 n = targets.length;
        require(n == values.length && n == datas.length, "batch");
        for (uint256 i = 0; i < n; i++) {
            (bool ok, bytes memory ret) = targets[i].call{value: values[i]}(datas[i]);
            if (!ok) _bubble(ret);
        }
    }

    function _verify(bytes calldata signatureData, bytes32 userOpHash) private view returns (bool) {
        bool mlDsa = algorithm == PQAlgorithm.MLDSA44;
        uint256 publicKeyLength =
            mlDsa ? Precompile.ML_DSA_44_PUBLIC_KEY_LENGTH : Precompile.SLH_DSA_SHA2_128S_PUBLIC_KEY_LENGTH;
        uint256 signatureLength =
            mlDsa ? Precompile.ML_DSA_44_SIGNATURE_LENGTH : Precompile.SLH_DSA_SHA2_128S_SIGNATURE_LENGTH;
        if (signatureData.length != publicKeyLength + signatureLength) return false;

        bytes calldata publicKey = signatureData[:publicKeyLength];
        if (keccak256(publicKey) != ownerKeyHash) return false;

        address verifier = mlDsa ? Precompile.ML_DSA_44 : Precompile.SLH_DSA_SHA2_128S;
        return Precompile.verify(verifier, publicKey, userOpHash, signatureData[publicKeyLength:]);
    }

    function _bubble(bytes memory ret) private pure {
        if (ret.length == 0) revert CallFailed();
        assembly {
            revert(add(ret, 32), mload(ret))
        }
    }
}
