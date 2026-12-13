// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Admin} from "../src/admin/Admin.sol";
import {JobSource, QProof} from "../src/qproof/QProof.sol";
import {NexqToken} from "../src/token/NexqToken.sol";
import {QEntropy} from "../src/qentropy/QEntropy.sol";

contract QProofTest is Test {
    QProof internal proof;
    address internal authority = address(0xA11);
    address internal relayer = address(0xB22);

    function setUp() public {
        proof = new QProof(authority, relayer);
    }

    function testOnlyRelayerRecords() public {
        vm.expectRevert(Admin.Unauthorized.selector);
        proof.recordJob(bytes32(uint256(1)), JobSource.Qpu, "ibm_fez", bytes32(0), bytes32(0), 1);
    }

    function testRecordAndRejectDuplicates() public {
        vm.prank(relayer);
        uint64 index = proof.recordJob(bytes32(uint256(1)), JobSource.Qpu, "ibm_fez", bytes32("c"), bytes32("r"), 1024);
        assertEq(index, 0);
        assertEq(proof.receiptCount(), 1);
        QProof.Receipt memory r = proof.getReceipt(bytes32(uint256(1)));
        assertEq(uint256(r.source), uint256(JobSource.Qpu));
        assertEq(r.shots, 1024);
        assertEq(r.relayer, relayer);
        assertEq(r.backend, "ibm_fez");

        vm.prank(relayer);
        vm.expectRevert(QProof.AlreadyRecorded.selector);
        proof.recordJob(bytes32(uint256(1)), JobSource.Qpu, "ibm_fez", bytes32("c"), bytes32("r"), 1024);
    }

    function testRejectsEmptyBackendAndZeroShots() public {
        vm.startPrank(relayer);
        vm.expectRevert(QProof.InvalidBackend.selector);
        proof.recordJob(bytes32(uint256(2)), JobSource.LocalSimulator, "", bytes32(0), bytes32(0), 1);
        vm.expectRevert(QProof.ZeroShots.selector);
        proof.recordJob(bytes32(uint256(2)), JobSource.LocalSimulator, "local", bytes32(0), bytes32(0), 0);
        vm.stopPrank();
    }

    function testAuthorityRotatesRelayer() public {
        vm.prank(authority);
        proof.setRelayer(address(0xC33));
        assertEq(proof.relayer(), address(0xC33));
        vm.expectRevert(Admin.Unauthorized.selector);
        proof.setRelayer(relayer);
    }

    function testAdminTransferIsTwoStep() public {
        vm.prank(authority);
        proof.transferAdmin(address(0xC33));
        vm.expectRevert(Admin.Unauthorized.selector);
        proof.setRelayer(address(0xD44));
        vm.prank(address(0xC33));
        proof.acceptAdmin();
        assertEq(proof.admin(), address(0xC33));
        vm.prank(authority);
        vm.expectRevert(Admin.Unauthorized.selector);
        proof.setRelayer(address(0xD44));
    }

    function testAdminRecoversBnbSentToTheContract() public {
        vm.deal(address(proof), 1 ether);
        uint256 before = authority.balance;
        vm.prank(authority);
        proof.recoverBnb(payable(authority), 1 ether);
        assertEq(authority.balance, before + 1 ether);
        assertEq(address(proof).balance, 0);
    }
}

contract NexqTokenTest is Test {
    function testFixedSupplyAndBurn() public {
        NexqToken token = new NexqToken(address(this), address(this));
        assertEq(token.decimals(), 6);
        assertEq(token.totalSupply(), 1_000_000_000 * 10 ** 6);
        assertEq(token.balanceOf(address(this)), token.totalSupply());
        token.transfer(address(0x1), 5);
        assertEq(token.balanceOf(address(0x1)), 5);
        token.burn(1);
        assertEq(token.totalSupply(), 1_000_000_000 * 10 ** 6 - 1);
    }

    function testRecoverStuckTokensDoesNotTouchHolders() public {
        NexqToken token = new NexqToken(address(this), address(this));
        token.transfer(address(0x1), 5);
        token.transfer(address(token), 7);
        token.recoverToken(address(token), address(this), 7);
        assertEq(token.balanceOf(address(0x1)), 5);
        assertEq(token.balanceOf(address(token)), 0);
        vm.expectRevert(Admin.ReservedFunds.selector);
        token.recoverToken(address(token), address(this), 1);
    }

    function testDecreaseAllowanceCannotUnderflow() public {
        NexqToken token = new NexqToken(address(this), address(this));
        token.approve(address(0x1), 10);
        token.decreaseAllowance(address(0x1), 4);
        assertEq(token.allowance(address(this), address(0x1)), 6);
        vm.expectRevert(NexqToken.InsufficientAllowance.selector);
        token.decreaseAllowance(address(0x1), 7);
    }
}

contract User {
    function request(QEntropy rng, uint32 shots, uint256 fee) external returns (uint256) {
        return rng.request{value: fee}(shots);
    }

    function cancel(QEntropy rng, uint256 id) external {
        rng.cancel(id);
    }

    receive() external payable {}
}

contract RejectBnb {
    function request(QEntropy rng, uint32 shots, uint256 fee) external returns (uint256) {
        return rng.request{value: fee}(shots);
    }

    receive() external payable {
        revert("nope");
    }
}

contract QEntropyTest is Test {
    QProof internal proof;
    NexqToken internal token;
    QEntropy internal rng;
    address internal relayer = address(0xB22);
    address internal provider = address(0xD44);
    uint256 internal constant STAKE = 1_000_000;
    uint256 internal jobs;

    function setUp() public {
        proof = new QProof(address(this), relayer);
        token = new NexqToken(address(this), address(this));
        rng = new QEntropy(proof, token, STAKE, address(this));
        vm.deal(address(this), 10 ether);
        token.transfer(provider, STAKE);
        vm.prank(provider);
        token.approve(address(rng), type(uint256).max);
        vm.prank(provider);
        rng.stake(STAKE);
    }

    function _job(uint32 shots, bytes32 resultHash) internal returns (bytes32 jobId) {
        jobs += 1;
        jobId = keccak256(abi.encode(jobs, shots, resultHash));
        vm.prank(relayer);
        proof.recordJob(jobId, JobSource.Qpu, "ibm_fez", bytes32(uint256(0x11)), resultHash, shots);
    }

    function testCommitRevealMixesSeedBlockAndReceipt() public {
        bytes32 resultHash = bytes32(uint256(0x55));
        bytes32 jobId = _job(128, resultHash);
        uint256 id = rng.request{value: 1 ether}(128);
        bytes memory seed = hex"010203";
        vm.prank(provider);
        rng.commit(id, keccak256(seed), jobId);

        uint64 commitBlock = uint64(block.number);
        bytes32 mix = bytes32(uint256(0x1234));
        vm.roll(block.number + 1);
        vm.setBlockhash(commitBlock, mix);

        uint256 before = provider.balance;
        vm.prank(provider);
        rng.reveal(id, seed);

        (,,,,, uint64 stored, bytes32 usedJob, bytes32 value, QEntropy.Status status) = rng.requests(id);
        bytes32 expected = keccak256(abi.encodePacked(seed, mix, resultHash));
        assertEq(stored, commitBlock);
        assertEq(usedJob, jobId);
        assertEq(value, expected);
        assertEq(uint256(status), uint256(QEntropy.Status.Revealed));
        assertEq(provider.balance, before + 1 ether);
    }

    function testLaterReceiptCannotReplaceTheCommittedJob() public {
        bytes32 first = _job(8, bytes32(uint256(0x11)));
        uint256 id = rng.request(8);
        bytes memory seed = hex"aa";
        vm.prank(provider);
        rng.commit(id, keccak256(seed), first);
        uint64 commitBlock = uint64(block.number);
        vm.roll(block.number + 1);
        _job(8, bytes32(uint256(0x22)));
        bytes32 mix = bytes32(uint256(0x99));
        vm.setBlockhash(commitBlock, mix);
        vm.prank(provider);
        rng.reveal(id, seed);
        (,,,,, uint64 stored, bytes32 usedJob, bytes32 value, QEntropy.Status status) = rng.requests(id);
        assertEq(stored, commitBlock);
        assertEq(usedJob, first);
        assertEq(uint256(status), uint256(QEntropy.Status.Revealed));
        assertEq(value, keccak256(abi.encodePacked(seed, mix, bytes32(uint256(0x11)))));
    }

    function testEmulatorReceiptCannotBeCommitted() public {
        bytes32 jobId = bytes32(uint256(3));
        vm.prank(relayer);
        proof.recordJob(jobId, JobSource.CloudEmulator, "aer", bytes32(0), bytes32(uint256(1)), 8);
        uint256 id = rng.request(8);
        vm.prank(provider);
        vm.expectRevert(QEntropy.NotQpu.selector);
        rng.commit(id, keccak256(hex"aa"), jobId);
    }

    function testMissedRevealSlashesOnlyThatBond() public {
        bytes32 jobId = _job(8, bytes32(uint256(1)));
        uint256 id = rng.request(8);
        vm.prank(provider);
        rng.commit(id, keccak256(hex"01"), jobId);
        address requester = address(this);
        uint256 treasuryBefore = token.balanceOf(requester);
        vm.roll(block.number + rng.REVEAL_WINDOW() + 1);
        rng.slash(id);
        assertEq(token.balanceOf(requester), treasuryBefore + STAKE);
        (uint256 stake, uint256 locked, uint256 openCommits, bool active) = rng.providers(provider);
        assertEq(stake, 0);
        assertEq(locked, 0);
        assertEq(openCommits, 0);
        assertFalse(active);
    }

    function testOneStakeCannotCoverTwoCommits() public {
        bytes32 a = _job(8, bytes32(uint256(1)));
        bytes32 b = _job(8, bytes32(uint256(2)));
        uint256 first = rng.request(8);
        uint256 second = rng.request(8);
        vm.prank(provider);
        rng.commit(first, keccak256(hex"01"), a);
        vm.prank(provider);
        vm.expectRevert(QEntropy.StakeTooSmall.selector);
        rng.commit(second, keccak256(hex"02"), b);

        token.transfer(provider, STAKE);
        vm.prank(provider);
        rng.stake(STAKE);
        vm.prank(provider);
        rng.commit(second, keccak256(hex"02"), b);

        uint64 commitBlock = uint64(block.number);
        vm.roll(block.number + 1);
        vm.setBlockhash(commitBlock, bytes32(uint256(0x44)));
        vm.prank(provider);
        rng.reveal(first, hex"01");

        vm.roll(commitBlock + rng.REVEAL_WINDOW() + 1);
        rng.slash(second);
        (uint256 stake, uint256 locked,, bool active) = rng.providers(provider);
        assertEq(stake, STAKE);
        assertEq(locked, 0);
        assertTrue(active);
    }

    function testCannotUnstakeALockedBond() public {
        bytes32 jobId = _job(8, bytes32(uint256(1)));
        uint256 id = rng.request(8);
        vm.prank(provider);
        rng.commit(id, keccak256(hex"01"), jobId);
        vm.prank(provider);
        vm.expectRevert(QEntropy.OpenCommits.selector);
        rng.unstake(STAKE);
        id;
    }

    function testCancelReturnsTheFee() public {
        User user = new User();
        vm.deal(address(user), 1 ether);
        uint256 id = user.request(rng, 8, 1 ether);
        user.cancel(rng, id);
        assertEq(address(user).balance, 1 ether);
        assertEq(rng.reservedFees(), 0);
    }

    function testAdminCannotTakeReservedFeesOrStake() public {
        rng.request{value: 1 ether}(8);
        vm.deal(address(rng), address(rng).balance + 0.4 ether);
        rng.recoverBnb(payable(address(0xBEEF)), 0.4 ether);
        vm.expectRevert(Admin.ReservedFunds.selector);
        rng.recoverBnb(payable(address(this)), 1);
        vm.expectRevert(Admin.ReservedFunds.selector);
        rng.recoverToken(address(token), address(this), 1);
        token.transfer(address(rng), 9);
        rng.recoverToken(address(token), address(this), 9);
        assertEq(rng.totalStake(), STAKE);
    }

    function testAdminReleaseUnlocksTheBondAndTheFee() public {
        User user = new User();
        vm.deal(address(user), 1 ether);
        bytes32 jobId = _job(8, bytes32(uint256(1)));
        uint256 id = user.request(rng, 8, 1 ether);
        vm.prank(provider);
        rng.commit(id, keccak256(hex"01"), jobId);
        rng.adminRelease(id);
        assertEq(address(user).balance, 1 ether);
        vm.prank(provider);
        rng.unstake(STAKE);
        assertEq(token.balanceOf(provider), STAKE);
    }

    function testRejectedPayoutStaysWithdrawableAndAdminCanRedirect() public {
        RejectBnb sink = new RejectBnb();
        vm.deal(address(sink), 1 ether);
        uint256 id = sink.request(rng, 8, 1 ether);
        rng.adminRelease(id);
        assertEq(rng.claimable(address(sink)), 1 ether);
        assertEq(address(rng).balance, 1 ether);
        address payable user = payable(address(0xCAFE));
        rng.adminRedirect(address(sink), user, 1 ether);
        assertEq(user.balance, 1 ether);
        assertEq(rng.claimable(address(sink)), 0);
        assertEq(rng.totalClaimable(), 0);
    }

    function testZeroMinStakeIsRejected() public {
        vm.expectRevert(QEntropy.StakeTooSmall.selector);
        new QEntropy(proof, token, 0, address(this));
    }
}
