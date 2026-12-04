// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Escrow} from "../src/Escrow.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

contract FeeToken is ERC20 {
    constructor() ERC20("Fee", "FEE") { _mint(msg.sender, 1000); }
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && value > 1) {
            super._update(from, address(0), 1);
            super._update(from, to, value - 1);
        } else super._update(from, to, value);
    }
}

contract CallbackToken is ERC20 {
    Escrow public escrow;
    bool public attempted;
    bool public reentered;
    bytes4 public callbackError;
    constructor() ERC20("Callback", "CB") { _mint(msg.sender, 1000); }
    function setEscrow(Escrow e) external { escrow = e; }
    function transfer(address to, uint256 value) public override returns (bool) {
        attempted = true;
        bytes memory result;
        (reentered, result) = address(escrow).call(abi.encodeCall(Escrow.refundExpired, (1)));
        if (result.length >= 4) callbackError = bytes4(result);
        return super.transfer(to, value);
    }
}

contract EscrowSecurityTest is Test {
    address seller = address(0xB2);
    address arbiter = address(0xB3);
    function testFeeDepositRevertsAtomically() public {
        FeeToken t = new FeeToken(); Escrow e = new Escrow(t); t.approve(address(e), 100);
        vm.expectRevert(Escrow.IncorrectDeposit.selector);
        e.create(seller, arbiter, 100, uint64(block.timestamp + 1 days), keccak256("terms"));
        assertEq(t.balanceOf(address(e)), 0); assertEq(t.balanceOf(address(this)), 1000); assertEq(e.nextId(), 1);
    }
    function testCallbackCannotReenterSettlement() public {
        CallbackToken t = new CallbackToken(); Escrow e = new Escrow(t); t.setEscrow(e); t.approve(address(e), 100);
        uint256 id = e.create(seller, arbiter, 100, uint64(block.timestamp + 1 days), keccak256("terms"));
        vm.prank(seller); e.cancelBySeller(id);
        assertTrue(t.attempted()); assertFalse(t.reentered()); assertEq(t.callbackError(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector); assertEq(t.balanceOf(address(this)), 1000); assertEq(t.balanceOf(address(e)), 0);
    }
    function testCannotReplayAnyTerminalSettlement() public {
        MockUSDC t = new MockUSDC(); Escrow e = new Escrow(t); t.mint(address(this), 100); t.approve(address(e), 100);
        uint256 id = e.create(seller, arbiter, 100, uint64(block.timestamp + 1 days), keccak256("terms"));
        vm.prank(seller); e.cancelBySeller(id);
        vm.expectRevert(Escrow.WrongState.selector); e.refundExpired(id);
        vm.expectRevert(Escrow.WrongState.selector); e.claimAfterReview(id);
        vm.expectRevert(Escrow.WrongState.selector); e.release(id);
        vm.expectRevert(Escrow.WrongState.selector); e.resolve(id, 0);
        assertEq(t.balanceOf(address(this)), 100);
    }
}

contract EscrowHandler is Test {
    Escrow public e;
    MockUSDC public t;
    address constant BUYER = address(0xB1);
    address constant SELLER = address(0xB2);
    address constant ARBITER = address(0xB3);
    constructor(Escrow e_, MockUSDC t_) { e = e_; t = t_; t.mint(BUYER, 1_000_000_000); vm.prank(BUYER); t.approve(address(e), type(uint256).max); }
    function create(uint96 amount) external {
        amount = uint96(bound(amount, 1, 100000));
        if (t.balanceOf(BUYER) < amount) return;
        vm.prank(BUYER); e.create(SELLER, ARBITER, amount, uint64(block.timestamp + 1 days), keccak256("terms"));
    }
    function step(uint256 seed, uint8 action, uint256 split) external {
        uint256 count = e.nextId() - 1; if (count == 0) return;
        uint256 id = bound(seed, 1, count);
        (,,,uint256 amount,,,,Escrow.State state) = e.deals(id);
        if (action % 7 == 0 && state == Escrow.State.Funded) { vm.prank(SELLER); try e.markDelivered(id) {} catch {} }
        else if (action % 7 == 1 && state == Escrow.State.Delivered) { vm.prank(BUYER); try e.release(id) {} catch {} }
        else if (action % 7 == 2 && (state == Escrow.State.Funded || state == Escrow.State.Delivered)) { vm.prank(SELLER); try e.cancelBySeller(id) {} catch {} }
        else if (action % 7 == 3 && state == Escrow.State.Delivered) { vm.prank(BUYER); try e.dispute(id) {} catch {} }
        else if (action % 7 == 4 && state == Escrow.State.Disputed) { vm.prank(ARBITER); try e.resolve(id, bound(split, 0, amount)) {} catch {} }
        else if (action % 7 == 5 && state == Escrow.State.Funded) { try e.refundExpired(id) {} catch {} }
        else if (action % 7 == 6 && state == Escrow.State.Delivered) { try e.claimAfterReview(id) {} catch {} }
    }
    function advance(uint32 seconds_) external { vm.warp(block.timestamp + bound(seconds_, 0, 3 days)); }
}

contract EscrowInvariantTest is StdInvariant, Test {
    Escrow e; MockUSDC t; EscrowHandler handler;
    function setUp() public {
        t = new MockUSDC(); e = new Escrow(t); handler = new EscrowHandler(e, t); targetContract(address(handler));
    }
    function invariantEscrowBalanceEqualsOpenLiabilities() public view {
        uint256 liabilities;
        for (uint256 id = 1; id < e.nextId(); id++) {
            (,,,uint256 amount,,,,Escrow.State state) = e.deals(id);
            if (state == Escrow.State.Funded || state == Escrow.State.Delivered || state == Escrow.State.Disputed) liabilities += amount;
        }
        assertEq(t.balanceOf(address(e)), liabilities);
    }
}
