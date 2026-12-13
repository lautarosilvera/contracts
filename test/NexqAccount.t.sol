// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IEntryPoint, PackedUserOperation} from "../src/interfaces/IERC4337.sol";
import {NexqAccount, PQAlgorithm} from "../src/account/NexqAccount.sol";
import {NexqAccountFactory} from "../src/account/NexqAccountFactory.sol";
import {AcceptPrecompile, RejectPrecompile, StubEntryPoint} from "./Mocks.sol";
import {Precompile} from "../src/pq/Precompile.sol";

contract NexqAccountTest is Test {
    StubEntryPoint internal entry;
    NexqAccount internal account;
    bytes internal publicKey;
    bytes internal signature;

    function setUp() public {
        entry = new StubEntryPoint(address(this));
        vm.etch(Precompile.ML_DSA_44, address(new AcceptPrecompile()).code);
        vm.etch(Precompile.SLH_DSA_SHA2_128S, address(new AcceptPrecompile()).code);

        publicKey = new bytes(Precompile.ML_DSA_44_PUBLIC_KEY_LENGTH);
        signature = new bytes(Precompile.ML_DSA_44_SIGNATURE_LENGTH);
        for (uint256 i = 0; i < publicKey.length; i++) publicKey[i] = bytes1(uint8(0x11));
        for (uint256 i = 0; i < signature.length; i++) signature[i] = bytes1(uint8(0x22));

        account = new NexqAccount(IEntryPoint(address(entry)), PQAlgorithm.MLDSA44, keccak256(publicKey));
    }

    function _op(bytes memory sig) internal pure returns (PackedUserOperation memory op) {
        op.signature = sig;
    }

    function testAcceptsMatchingKeyWhenPrecompileReturnsOne() public {
        vm.prank(address(entry));
        uint256 data = account.validateUserOp(_op(bytes.concat(publicKey, signature)), bytes32(uint256(0xabc)), 0);
        assertEq(data, 0);
    }

    function testRejectsAShortSignature() public {
        vm.prank(address(entry));
        uint256 data = account.validateUserOp(_op(hex"01"), bytes32(0), 0);
        assertEq(data, 1);
    }

    function testRejectsADifferentPublicKey() public {
        publicKey[0] = 0x12;
        vm.prank(address(entry));
        uint256 data = account.validateUserOp(_op(bytes.concat(publicKey, signature)), bytes32(0), 0);
        assertEq(data, 1);
    }

    function testRejectsWhenPrecompileReturnsZero() public {
        vm.etch(Precompile.ML_DSA_44, address(new RejectPrecompile()).code);
        vm.prank(address(entry));
        uint256 data = account.validateUserOp(_op(bytes.concat(publicKey, signature)), bytes32(uint256(7)), 0);
        assertEq(data, 1);
    }

    function testOnlyEntryPointValidates() public {
        vm.expectRevert(NexqAccount.OnlyEntryPoint.selector);
        account.validateUserOp(_op(bytes.concat(publicKey, signature)), bytes32(0), 0);
    }

    function testExecuteSendsValueOnlyFromEntryPoint() public {
        vm.deal(address(account), 1 ether);
        address bob = address(0xB0B);
        vm.prank(address(entry));
        account.execute(bob, 0.25 ether, "");
        assertEq(bob.balance, 0.25 ether);
        assertEq(address(account).balance, 0.75 ether);

        vm.expectRevert(NexqAccount.OnlyEntryPoint.selector);
        account.execute(bob, 1, "");
    }

    function testPrefundPaysTheEntryPoint() public {
        vm.deal(address(account), 1 ether);
        vm.prank(address(entry));
        account.validateUserOp(_op(bytes.concat(publicKey, signature)), bytes32(0), 0.4 ether);
        assertEq(address(entry).balance, 0.4 ether);
    }

    function testFactoryPredictsTheCreate2Address() public {
        NexqAccountFactory factory = new NexqAccountFactory(IEntryPoint(address(entry)), address(this), address(this));
        bytes32 salt = bytes32(uint256(5));
        bytes32 keyHash = keccak256(publicKey);
        address predicted = factory.getAddress(PQAlgorithm.MLDSA44, keyHash, salt);
        NexqAccount created = factory.createAccount(PQAlgorithm.MLDSA44, keyHash, salt);
        assertEq(address(created), predicted);
        assertEq(created.ownerKeyHash(), keyHash);
        assertEq(address(factory.createAccount(PQAlgorithm.MLDSA44, keyHash, salt)), predicted);

        vm.prank(address(0x1234));
        vm.expectRevert(NexqAccountFactory.OnlySenderCreator.selector);
        factory.createAccount(PQAlgorithm.MLDSA44, keyHash, salt);
    }

    function testSlhAccountUsesTheOtherPrecompile() public {
        bytes memory slhKey = new bytes(Precompile.SLH_DSA_SHA2_128S_PUBLIC_KEY_LENGTH);
        bytes memory slhSig = new bytes(Precompile.SLH_DSA_SHA2_128S_SIGNATURE_LENGTH);
        slhKey[0] = 0x33;
        NexqAccount slh = new NexqAccount(IEntryPoint(address(entry)), PQAlgorithm.SLHDSASHA2128s, keccak256(slhKey));
        vm.prank(address(entry));
        uint256 data = slh.validateUserOp(_op(bytes.concat(slhKey, slhSig)), bytes32(uint256(1)), 0);
        assertEq(data, 0);
    }
}
