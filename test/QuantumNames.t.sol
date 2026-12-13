// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {NexqToken} from "../src/token/NexqToken.sol";
import {NexqDrip} from "../src/token/NexqDrip.sol";
import {QuantumNames} from "../src/names/QuantumNames.sol";

contract QuantumNamesTest is Test {
    NexqToken internal token;
    QuantumNames internal names;
    NexqDrip internal drip;
    address internal alice = address(0xA11CE);

    function setUp() public {
        token = new NexqToken(address(this), address(this));
        names = new QuantumNames(token, 1_000_000, address(this));
        drip = new NexqDrip(token, 10_000_000, address(this));
        token.transfer(address(drip), 100_000_000);
    }

    function testRegisterPullsOneNexq() public {
        vm.startPrank(alice);
        drip.claim();
        token.approve(address(names), 1_000_000);
        uint256 id = names.register("alice", "quantum");
        vm.stopPrank();

        assertEq(id, 1);
        assertEq(names.ownerOf(id), alice);
        assertEq(token.balanceOf(alice), 9_000_000);
        assertEq(token.balanceOf(address(this)), token.TOTAL_SUPPLY() - 100_000_000 + 1_000_000);
        assertFalse(names.available("alice", "quantum"));
        assertTrue(names.available("alice", "pqc"));
    }

    function testRejectsASecondRegistrationAndABadLabel() public {
        vm.startPrank(alice);
        drip.claim();
        token.approve(address(names), type(uint256).max);
        names.register("alice", "quantum");
        vm.expectRevert(QuantumNames.Taken.selector);
        names.register("alice", "quantum");
        vm.expectRevert(QuantumNames.BadName.selector);
        names.register("-alice", "quantum");
        vm.expectRevert(QuantumNames.BadName.selector);
        names.register("alice", "sol");
        vm.stopPrank();
    }

    function testDripPaysOnce() public {
        vm.startPrank(alice);
        drip.claim();
        vm.expectRevert(NexqDrip.AlreadyClaimed.selector);
        drip.claim();
        vm.stopPrank();
        assertEq(token.balanceOf(alice), 10_000_000);
    }
}
