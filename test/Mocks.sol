// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

contract StubEntryPoint {
    address public senderCreator;

    constructor(address creator) {
        senderCreator = creator;
    }

    receive() external payable {}
}

contract AcceptPrecompile {
    fallback() external payable {
        assembly {
            mstore(0, 1)
            return(0, 32)
        }
    }
}

contract RejectPrecompile {
    fallback() external payable {
        assembly {
            mstore(0, 0)
            return(0, 32)
        }
    }
}
