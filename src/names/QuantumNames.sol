// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Admin} from "../admin/Admin.sol";
import {NexqToken} from "../token/NexqToken.sol";

/// `.quantum` and `.pqc` names. The registrant is the owner.
/// A price of 0 is a free registration. A non-zero price is pulled in $NEXQ and sent to `admin`.
/// This is the name record. Spending from the post-quantum account still needs precompile 0x71.
contract QuantumNames is Admin {
    bytes32 public constant QUANTUM = keccak256("quantum");
    bytes32 public constant PQC = keccak256("pqc");

    NexqToken public immutable nexq;
    uint256 public price;
    uint256 public nextId = 1;

    mapping(bytes32 => uint256) public idOf;
    mapping(uint256 => address) public ownerOf;
    mapping(uint256 => string) public labelOf;
    mapping(uint256 => bytes32) public tldOf;

    error BadName();
    error Taken();
    error NotOwner();

    event PriceSet(uint256 price);
    event Registered(uint256 indexed id, address indexed owner, string label, bytes32 indexed tld);
    event Transfer(address indexed from, address indexed to, uint256 indexed id);

    constructor(NexqToken nexq_, uint256 price_, address admin_) {
        if (address(nexq_) == address(0)) revert ZeroAddress();
        _initAdmin(admin_);
        nexq = nexq_;
        price = price_;
        emit PriceSet(price_);
    }

    function setPrice(uint256 next) external onlyAdmin {
        price = next;
        emit PriceSet(next);
    }

    function available(string calldata label, string calldata tld) external view returns (bool) {
        bytes32 tldHash = _tld(tld);
        if (!_labelOk(bytes(label))) return false;
        return idOf[_key(label, tldHash)] == 0;
    }

    function register(string calldata label, string calldata tld) external returns (uint256 id) {
        bytes32 tldHash = _tld(tld);
        if (!_labelOk(bytes(label))) revert BadName();
        bytes32 key = _key(label, tldHash);
        if (idOf[key] != 0) revert Taken();
        if (price > 0) nexq.transferFrom(msg.sender, admin, price);

        id = nextId++;
        idOf[key] = id;
        ownerOf[id] = msg.sender;
        labelOf[id] = label;
        tldOf[id] = tldHash;
        emit Registered(id, msg.sender, label, tldHash);
        emit Transfer(address(0), msg.sender, id);
    }

    function transfer(address to, uint256 id) external {
        if (to == address(0)) revert ZeroAddress();
        if (ownerOf[id] != msg.sender) revert NotOwner();
        ownerOf[id] = to;
        emit Transfer(msg.sender, to, id);
    }

    function _tld(string calldata tld) private pure returns (bytes32 hash) {
        hash = keccak256(bytes(tld));
        if (hash != QUANTUM && hash != PQC) revert BadName();
    }

    function _key(string calldata label, bytes32 tldHash) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(label, tldHash));
    }

    function _labelOk(bytes memory b) private pure returns (bool) {
        uint256 n = b.length;
        if (n < 1 || n > 32) return false;
        if (b[0] == "-" || b[n - 1] == "-") return false;
        for (uint256 i = 0; i < n; i++) {
            bytes1 c = b[i];
            bool ok = (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == 0x2d;
            if (!ok) return false;
        }
        return true;
    }
}
