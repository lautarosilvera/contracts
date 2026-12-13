// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// BEP-736 verifiers, same addresses and packing as the BNB Chain wallet demo.
/// Input is `publicKey || message || signature`. A return word of 1 is the only accept.
library Precompile {
    address internal constant ML_DSA_44 = address(0x71);
    address internal constant SLH_DSA_SHA2_128S = address(0x72);

    uint256 internal constant ML_DSA_44_PUBLIC_KEY_LENGTH = 1312;
    uint256 internal constant ML_DSA_44_SIGNATURE_LENGTH = 2420;
    uint256 internal constant SLH_DSA_SHA2_128S_PUBLIC_KEY_LENGTH = 32;
    uint256 internal constant SLH_DSA_SHA2_128S_SIGNATURE_LENGTH = 7856;

    uint256 internal constant ML_DSA_44_GAS = 10_000;
    uint256 internal constant SLH_DSA_SHA2_128S_GAS = 60_000;

    function verify(address verifier, bytes calldata publicKey, bytes32 message, bytes calldata signature)
        internal
        view
        returns (bool)
    {
        (bool success, bytes memory result) =
            verifier.staticcall(abi.encodePacked(publicKey, message, signature));
        return success && result.length == 32 && abi.decode(result, (uint256)) == 1;
    }
}
