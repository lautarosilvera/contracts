// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";
import {JobSource, QProof} from "../qproof/QProof.sol";
import {NexqToken} from "../token/NexqToken.sol";

/// Commit-reveal randomness seeded by a QPU receipt.
/// The provider locks `minStake` per request and names the receipt in the same transaction as the commit,
/// before the commit-block hash exists. The value mixes the seed, that block hash, and the receipt result hash.
/// A missed reveal slashes that request's bond to the requester and returns the fee.
/// The admin can release a stuck request back to its users. Recovery cannot take reserved fees or stake.
contract QEntropy is Admin {
    uint256 public constant REVEAL_WINDOW = 256;
    uint256 private constant PAY_GAS = 10000;

    enum Status {
        None,
        Open,
        Committed,
        Revealed,
        Slashed,
        Cancelled
    }

    struct Request {
        address requester;
        address provider;
        uint32 shots;
        uint256 fee;
        bytes32 commitment;
        uint64 commitBlock;
        bytes32 jobId;
        bytes32 value;
        Status status;
    }

    struct Provider {
        uint256 stake;
        uint256 locked;
        uint256 openCommits;
        bool active;
    }

    QProof public immutable qproof;
    NexqToken public immutable stakeToken;
    uint256 public immutable minStake;

    uint256 public nextId = 1;
    uint256 public totalStake;
    uint256 public reservedFees;
    uint256 public totalClaimable;
    mapping(uint256 id => Request) public requests;
    mapping(address => Provider) public providers;
    mapping(address => uint256) public claimable;

    error StakeTooSmall();
    error NotProvider();
    error OpenCommits();
    error BadRequest();
    error NotOpen();
    error NotCommitted();
    error NotCommitter();
    error BadReveal();
    error TooEarly();
    error TooLate();
    error NotQpu();

    event Staked(address indexed provider, uint256 amount);
    event Unstaked(address indexed provider, uint256 amount);
    event Requested(uint256 indexed id, address indexed requester, uint32 shots, uint256 fee);
    event Committed(uint256 indexed id, address indexed provider, bytes32 commitment, bytes32 jobId);
    event Revealed(uint256 indexed id, bytes32 value, bytes32 jobId);
    event Slashed(uint256 indexed id, address indexed provider, address indexed requester, uint256 stake);
    event Cancelled(uint256 indexed id, address indexed requester, uint256 fee);
    event Released(uint256 indexed id, address indexed requester, uint256 fee);

    constructor(QProof qproof_, NexqToken stakeToken_, uint256 minStake_, address admin_) {
        if (address(qproof_) == address(0) || address(stakeToken_) == address(0)) revert BadRequest();
        if (minStake_ == 0) revert StakeTooSmall();
        _initAdmin(admin_);
        qproof = qproof_;
        stakeToken = stakeToken_;
        minStake = minStake_;
    }

    function _reservedBnb() internal view override returns (uint256) {
        return reservedFees + totalClaimable;
    }

    function _reservedToken(address token) internal view override returns (uint256) {
        return token == address(stakeToken) ? totalStake : 0;
    }

    function stake(uint256 amount) external nonReentrant {
        if (amount == 0) revert BadRequest();
        Provider storage p = providers[msg.sender];
        if (p.stake + amount < minStake) revert StakeTooSmall();
        if (!stakeToken.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        p.stake += amount;
        totalStake += amount;
        p.active = true;
        emit Staked(msg.sender, amount);
    }

    /// Withdraws stake that is not locked on an open commit.
    function unstake(uint256 amount) external nonReentrant {
        Provider storage p = providers[msg.sender];
        if (amount == 0 || amount > p.stake - p.locked) revert OpenCommits();
        p.stake -= amount;
        totalStake -= amount;
        p.active = p.stake >= minStake;
        if (!stakeToken.transfer(msg.sender, amount)) revert TransferFailed();
        emit Unstaked(msg.sender, amount);
    }

    function request(uint32 shots) external payable nonReentrant returns (uint256 id) {
        if (shots == 0) revert BadRequest();
        id = nextId++;
        reservedFees += msg.value;
        requests[id] = Request({
            requester: msg.sender,
            provider: address(0),
            shots: shots,
            fee: msg.value,
            commitment: bytes32(0),
            commitBlock: 0,
            jobId: bytes32(0),
            value: bytes32(0),
            status: Status.Open
        });
        emit Requested(id, msg.sender, shots, msg.value);
    }

    /// Fee comes back to the requester. A committed request stays until reveal, slash, or `adminRelease`.
    function cancel(uint256 id) external nonReentrant {
        Request storage r = requests[id];
        if (r.status != Status.Open) revert NotOpen();
        if (msg.sender != r.requester) revert BadRequest();
        uint256 fee = r.fee;
        _finish(r, false);
        emit Cancelled(id, r.requester, fee);
    }

    /// `jobId` is fixed here. The receipt must already be a QPU job with the same shot count.
    function commit(uint256 id, bytes32 commitment, bytes32 jobId) external nonReentrant {
        if (!providers[msg.sender].active) revert NotProvider();
        if (commitment == bytes32(0)) revert BadRequest();
        Request storage r = requests[id];
        if (r.status != Status.Open) revert NotOpen();

        QProof.Receipt memory receipt = qproof.getReceipt(jobId);
        if (receipt.source != JobSource.Qpu) revert NotQpu();
        if (receipt.shots != r.shots) revert BadReveal();

        Provider storage p = providers[msg.sender];
        if (p.stake - p.locked < minStake) revert StakeTooSmall();
        p.locked += minStake;
        p.openCommits += 1;
        r.provider = msg.sender;
        r.commitment = commitment;
        r.jobId = jobId;
        r.commitBlock = uint64(block.number);
        r.status = Status.Committed;
        emit Committed(id, msg.sender, commitment, jobId);
    }

    /// `seed` opens the commitment. The job id is the one stored at commit.
    function reveal(uint256 id, bytes calldata seed) external nonReentrant {
        Request storage r = requests[id];
        if (r.status != Status.Committed) revert NotCommitted();
        if (msg.sender != r.provider) revert NotCommitter();
        if (keccak256(seed) != r.commitment) revert BadReveal();
        if (block.number <= r.commitBlock) revert TooEarly();
        if (block.number > r.commitBlock + REVEAL_WINDOW) revert TooLate();

        bytes32 mixBlock = blockhash(r.commitBlock);
        if (mixBlock == bytes32(0)) revert TooLate();

        QProof.Receipt memory receipt = qproof.getReceipt(r.jobId);
        if (receipt.source != JobSource.Qpu) revert NotQpu();
        if (receipt.shots != r.shots || receipt.blockNumber > r.commitBlock) revert BadReveal();

        bytes32 value = keccak256(abi.encodePacked(seed, mixBlock, receipt.resultHash));
        uint256 fee = r.fee;
        address provider = r.provider;
        r.fee = 0;
        r.value = value;
        r.status = Status.Revealed;
        _releaseBond(provider);
        _settleFee(provider, fee);
        emit Revealed(id, value, r.jobId);
    }

    /// After the reveal window, the requester receives this request's bond and the fee.
    function slash(uint256 id) external nonReentrant {
        Request storage r = requests[id];
        if (r.status != Status.Committed) revert NotCommitted();
        if (block.number <= r.commitBlock + REVEAL_WINDOW) revert TooEarly();

        address provider = r.provider;
        address requester = r.requester;
        uint256 fee = r.fee;
        r.fee = 0;
        r.status = Status.Slashed;
        _slashBond(provider, requester);
        _settleFee(requester, fee);
        emit Slashed(id, provider, requester, minStake);
    }

    /// Returns an open or committed request's fee to the requester and unlocks the provider's bond.
    /// Does not slash. For a request whose users can no longer finish it.
    function adminRelease(uint256 id) external onlyAdmin nonReentrant {
        Request storage r = requests[id];
        Status s = r.status;
        if (s != Status.Open && s != Status.Committed) revert BadRequest();
        uint256 fee = r.fee;
        _finish(r, s == Status.Committed);
        emit Released(id, r.requester, fee);
    }

    /// Moves a failed payout (the receiver rejected BNB) to another address.
    function adminRedirect(address from, address payable to, uint256 amount) external onlyAdmin nonReentrant {
        if (to == address(0) || amount == 0 || amount > claimable[from]) revert BadRequest();
        claimable[from] -= amount;
        totalClaimable -= amount;
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
        emit Recovered(address(0), to, amount);
    }

    function withdraw() external nonReentrant {
        uint256 amount = claimable[msg.sender];
        if (amount == 0) revert BadRequest();
        claimable[msg.sender] = 0;
        totalClaimable -= amount;
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    function _finish(Request storage r, bool releaseBond) private {
        uint256 fee = r.fee;
        address requester = r.requester;
        address provider = r.provider;
        r.fee = 0;
        r.status = Status.Cancelled;
        if (releaseBond) _releaseBond(provider);
        _settleFee(requester, fee);
    }

    function _releaseBond(address provider) private {
        Provider storage p = providers[provider];
        p.locked -= minStake;
        p.openCommits -= 1;
    }

    function _slashBond(address provider, address requester) private {
        Provider storage p = providers[provider];
        p.locked -= minStake;
        p.stake -= minStake;
        totalStake -= minStake;
        p.openCommits -= 1;
        p.active = p.stake >= minStake;
        if (!stakeToken.transfer(requester, minStake)) revert TransferFailed();
    }

    /// Pushes BNB with a gas cap so a reverting receiver cannot block slash or cancel.
    /// Failed sends stay withdrawable by `to`, and out of the admin's surplus.
    function _settleFee(address to, uint256 fee) private {
        if (fee == 0) return;
        reservedFees -= fee;
        (bool ok,) = payable(to).call{value: fee, gas: PAY_GAS}("");
        if (!ok) {
            claimable[to] += fee;
            totalClaimable += fee;
        }
    }
}
