// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Educational single-token escrow. Not audited or intended for real funds.
contract Escrow is ReentrancyGuard {
    using SafeERC20 for IERC20;
    enum State { None, Funded, Delivered, Disputed, Released, Refunded, Resolved }
    struct Deal {
        address buyer;
        address seller;
        address arbiter;
        uint256 amount;
        uint64 deliveryDeadline;
        uint64 reviewDeadline;
        bytes32 termsHash;
        State state;
    }
    IERC20 public immutable token;
    uint64 public constant REVIEW_PERIOD = 2 days;
    uint256 public nextId = 1;
    mapping(uint256 => Deal) public deals;
    error InvalidInput();
    error Unauthorized();
    error WrongState();
    error WrongTime();
    error IncorrectDeposit();
    event Created(uint256 indexed id, address indexed buyer, address indexed seller, address arbiter, uint256 amount, uint64 deliveryDeadline, bytes32 termsHash);
    event Delivered(uint256 indexed id, uint64 reviewDeadline);
    event Disputed(uint256 indexed id, address indexed by);
    event Settled(uint256 indexed id, State state, uint256 buyerAmount, uint256 sellerAmount);

    constructor(IERC20 token_) { if (address(token_).code.length == 0) revert InvalidInput(); token = token_; }

    function create(address seller, address arbiter, uint256 amount, uint64 deliveryDeadline, bytes32 termsHash) external nonReentrant returns (uint256 id) {
        if (seller == address(0) || arbiter == address(0) || seller == msg.sender || arbiter == msg.sender || seller == arbiter || amount == 0 || termsHash == bytes32(0) || seller == address(this) || arbiter == address(this)) revert InvalidInput();
        if (deliveryDeadline <= block.timestamp || deliveryDeadline > block.timestamp + 365 days) revert WrongTime();
        id = nextId++;
        deals[id] = Deal(msg.sender, seller, arbiter, amount, deliveryDeadline, 0, termsHash, State.Funded);
        uint256 beforeBalance = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        if (token.balanceOf(address(this)) - beforeBalance != amount) revert IncorrectDeposit();
        emit Created(id, msg.sender, seller, arbiter, amount, deliveryDeadline, termsHash);
    }

    function markDelivered(uint256 id) external {
        Deal storage d = deals[id];
        if (d.state != State.Funded) revert WrongState();
        if (msg.sender != d.seller) revert Unauthorized();
        if (block.timestamp >= d.deliveryDeadline) revert WrongTime();
        d.state = State.Delivered;
        d.reviewDeadline = uint64(block.timestamp + REVIEW_PERIOD);
        emit Delivered(id, d.reviewDeadline);
    }

    function release(uint256 id) external nonReentrant {
        Deal storage d = deals[id];
        if (d.state != State.Delivered) revert WrongState();
        if (msg.sender != d.buyer) revert Unauthorized();
        _settle(id, d, State.Released, 0);
    }

    function refundExpired(uint256 id) external nonReentrant {
        Deal storage d = deals[id];
        if (d.state != State.Funded) revert WrongState();
        if (block.timestamp < d.deliveryDeadline) revert WrongTime();
        _settle(id, d, State.Refunded, d.amount);
    }

    function claimAfterReview(uint256 id) external nonReentrant {
        Deal storage d = deals[id];
        if (d.state != State.Delivered) revert WrongState();
        if (block.timestamp < d.reviewDeadline) revert WrongTime();
        _settle(id, d, State.Released, 0);
    }

    function cancelBySeller(uint256 id) external nonReentrant {
        Deal storage d = deals[id];
        if (d.state != State.Funded && d.state != State.Delivered) revert WrongState();
        if (msg.sender != d.seller) revert Unauthorized();
        _settle(id, d, State.Refunded, d.amount);
    }

    function dispute(uint256 id) external {
        Deal storage d = deals[id];
        if (d.state != State.Delivered) revert WrongState();
        if (msg.sender != d.buyer && msg.sender != d.seller) revert Unauthorized();
        if (block.timestamp >= d.reviewDeadline) revert WrongTime();
        d.state = State.Disputed;
        emit Disputed(id, msg.sender);
    }

    function resolve(uint256 id, uint256 buyerAmount) external nonReentrant {
        Deal storage d = deals[id];
        if (d.state != State.Disputed) revert WrongState();
        if (msg.sender != d.arbiter) revert Unauthorized();
        if (buyerAmount > d.amount) revert InvalidInput();
        _settle(id, d, State.Resolved, buyerAmount);
    }

    function _settle(uint256 id, Deal storage d, State state, uint256 buyerAmount) private {
        uint256 sellerAmount = d.amount - buyerAmount;
        d.state = state;
        if (buyerAmount != 0) token.safeTransfer(d.buyer, buyerAmount);
        if (sellerAmount != 0) token.safeTransfer(d.seller, sellerAmount);
        emit Settled(id, state, buyerAmount, sellerAmount);
    }
}
