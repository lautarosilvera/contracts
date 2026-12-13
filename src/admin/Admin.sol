// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// Deployer admin. Transfer is two-step so a typo cannot brick the role.
/// Recovery only moves a contract's own balance. Contracts that escrow user funds
/// override the reserved amounts so the escrow stays put.
abstract contract Admin {
    address public admin;
    address public pendingAdmin;

    uint256 private _entered;

    error Unauthorized();
    error ZeroAddress();
    error ReservedFunds();
    error TransferFailed();
    error Reentered();

    event AdminTransferStarted(address indexed next);
    event AdminTransferred(address indexed admin);
    event Recovered(address indexed token, address indexed to, uint256 amount);

    modifier onlyAdmin() {
        if (msg.sender != admin) revert Unauthorized();
        _;
    }

    modifier nonReentrant() {
        if (_entered == 1) revert Reentered();
        _entered = 1;
        _;
        _entered = 0;
    }

    function _initAdmin(address admin_) internal {
        if (admin_ == address(0)) revert ZeroAddress();
        admin = admin_;
        emit AdminTransferred(admin_);
    }

    function transferAdmin(address next) external onlyAdmin {
        if (next == address(0)) revert ZeroAddress();
        pendingAdmin = next;
        emit AdminTransferStarted(next);
    }

    function acceptAdmin() external {
        if (msg.sender != pendingAdmin) revert Unauthorized();
        pendingAdmin = address(0);
        admin = msg.sender;
        emit AdminTransferred(msg.sender);
    }

    /// BNB held by this contract, minus `_reservedBnb`.
    function recoverBnb(address payable to, uint256 amount) external virtual onlyAdmin nonReentrant {
        _sendBnb(to, amount, _reservedBnb());
    }

    /// Tokens held by this contract, minus `_reservedToken`.
    function recoverToken(address token, address to, uint256 amount) external virtual onlyAdmin nonReentrant {
        _sendToken(token, to, amount, _reservedToken(token));
    }

    /// Escrow that recovery must leave behind. Zero unless a child holds user funds.
    function _reservedBnb() internal view virtual returns (uint256) {
        return 0;
    }

    function _reservedToken(address) internal view virtual returns (uint256) {
        return 0;
    }

    function _sendBnb(address payable to, uint256 amount, uint256 reserved) internal {
        if (to == address(0)) revert ZeroAddress();
        if (amount > address(this).balance - reserved) revert ReservedFunds();
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
        emit Recovered(address(0), to, amount);
    }

    function _sendToken(address token, address to, uint256 amount, uint256 reserved) internal {
        if (to == address(0) || token == address(0)) revert ZeroAddress();
        uint256 balance = _tokenBalance(token, address(this));
        if (amount > balance - reserved) revert ReservedFunds();
        (bool ok, bytes memory ret) = token.call(abi.encodeWithSelector(0xa9059cbb, to, amount));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TransferFailed();
        emit Recovered(token, to, amount);
    }

    function _tokenBalance(address token, address account) internal view returns (uint256 balance) {
        (bool ok, bytes memory ret) = token.staticcall(abi.encodeWithSelector(0x70a08231, account));
        if (!ok || ret.length < 32) revert TransferFailed();
        balance = abi.decode(ret, (uint256));
    }

    receive() external payable {}
}
