// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;
import {Test} from "forge-std/Test.sol";
import {Escrow} from "../src/Escrow.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

contract EscrowTest is Test {
    Escrow e;
    MockUSDC t;
    address buyer = address(0xB1);
    address seller = address(0xB2);
    address arbiter = address(0xB3);
    address stranger = address(0xB4);
    uint256 constant AMOUNT = 1000e6;
    uint64 deadline;
    function setUp() public {
        t = new MockUSDC(); e = new Escrow(t);
        t.mint(buyer, 2 * AMOUNT);
        deadline = uint64(block.timestamp + 7 days);
        vm.prank(buyer); t.approve(address(e), 2 * AMOUNT);
    }
    function fund() internal returns (uint256) {
        vm.prank(buyer); return e.create(seller, arbiter, AMOUNT, deadline, keccak256("Milestone 1"));
    }
    function deliver(uint256 id) internal { vm.prank(seller); e.markDelivered(id); }
    function testFundingAndRelease() public {
        uint256 id = fund(); assertEq(t.balanceOf(address(e)), AMOUNT);
        deliver(id); vm.prank(buyer); e.release(id);
        assertEq(t.balanceOf(seller), AMOUNT); assertEq(t.balanceOf(address(e)), 0);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongState.selector); e.release(id);
    }
    function testRefundAtDeadline() public {
        uint256 id = fund(); vm.expectRevert(Escrow.WrongTime.selector); e.refundExpired(id);
        vm.warp(deadline); vm.prank(seller); vm.expectRevert(Escrow.WrongTime.selector); e.markDelivered(id);
        e.refundExpired(id); assertEq(t.balanceOf(buyer), 2 * AMOUNT);
    }
    function testReviewTimeout() public {
        uint256 id = fund(); deliver(id); vm.expectRevert(Escrow.WrongTime.selector); e.claimAfterReview(id);
        vm.warp(block.timestamp + 2 days);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongTime.selector); e.dispute(id);
        e.claimAfterReview(id); assertEq(t.balanceOf(seller), AMOUNT);
    }
    function testUnauthorizedActions() public {
        uint256 id = fund(); vm.prank(stranger); vm.expectRevert(Escrow.Unauthorized.selector); e.markDelivered(id);
        vm.prank(stranger); vm.expectRevert(Escrow.Unauthorized.selector); e.cancelBySeller(id);
        deliver(id); vm.prank(stranger); vm.expectRevert(Escrow.Unauthorized.selector); e.release(id);
        vm.prank(stranger); vm.expectRevert(Escrow.Unauthorized.selector); e.dispute(id);
    }
    function testSellerCancel() public {
        uint256 id = fund(); vm.prank(seller); e.cancelBySeller(id); assertEq(t.balanceOf(buyer), 2 * AMOUNT);
    }
    function testFuzzDisputeSplit(uint256 split) public {
        split = bound(split, 0, AMOUNT); uint256 id = fund(); deliver(id);
        vm.prank(buyer); e.dispute(id);
        vm.warp(block.timestamp + 3 days); vm.expectRevert(Escrow.WrongState.selector); e.claimAfterReview(id);
        vm.prank(stranger); vm.expectRevert(Escrow.Unauthorized.selector); e.resolve(id, split);
        vm.prank(arbiter); vm.expectRevert(Escrow.InvalidInput.selector); e.resolve(id, AMOUNT + 1);
        vm.prank(arbiter); e.resolve(id, split);
        assertEq(t.balanceOf(buyer), AMOUNT + split); assertEq(t.balanceOf(seller), AMOUNT - split); assertEq(t.balanceOf(address(e)), 0);
    }
    function testDealsIsolated() public {
        uint256 a = fund(); uint256 b = fund(); deliver(a); vm.prank(buyer); e.release(a);
        assertEq(t.balanceOf(address(e)), AMOUNT); vm.prank(seller); e.cancelBySeller(b);
        assertEq(t.balanceOf(address(e)), 0); assertEq(t.balanceOf(buyer), AMOUNT);
    }
    function testInvalidInput() public {
        vm.prank(buyer); vm.expectRevert(Escrow.InvalidInput.selector); e.create(buyer, arbiter, AMOUNT, deadline, keccak256("x"));
        vm.prank(buyer); vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, arbiter, 0, deadline, keccak256("x"));
        vm.prank(buyer); vm.expectRevert(Escrow.WrongTime.selector); e.create(seller, arbiter, AMOUNT, uint64(block.timestamp), keccak256("x"));
    }
}
