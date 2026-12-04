// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Escrow} from "../src/Escrow.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {
    FeeOnTransferToken, OutgoingFeeToken, FeeOnTopToken, ShrinkingBalanceToken, SellerToken, BlacklistToken, FalseReturnToken, NoReturnToken, HookToken, Party
} from "./mocks/BadTokens.sol";

/// Phase 2B hardening: boundaries, ordering conflicts, concurrency, odd tokens, hostile recipients.
contract EscrowHardeningTest is Test {
    Escrow e;
    MockUSDC t;
    address buyer = address(0xB1);
    address seller = address(0xB2);
    address arbiter = address(0xB3);
    address stranger = address(0xB4);
    uint256 constant AMOUNT = 1000e6;
    bytes32 constant TERMS = keccak256("terms");

    function setUp() public {
        t = new MockUSDC();
        e = new Escrow(t);
        t.mint(buyer, 100 * AMOUNT);
        vm.prank(buyer);
        t.approve(address(e), type(uint256).max);
    }

    function _fund() internal returns (uint256 id, uint64 deadline) {
        deadline = uint64(block.timestamp + 7 days);
        vm.prank(buyer);
        id = e.create(seller, arbiter, AMOUNT, deadline, TERMS);
    }
    function _delivered() internal returns (uint256 id, uint64 reviewEnd) {
        (id,) = _fund();
        vm.prank(seller);
        e.markDelivered(id);
        (,,,,, reviewEnd,,) = e.deals(id);
    }
    function _dealHash(uint256 id) internal view returns (bytes32) {
        (address b, address s, address a, uint256 amt, uint64 dl, uint64 rv, bytes32 th, Escrow.State st) = e.deals(id);
        return keccak256(abi.encode(b, s, a, amt, dl, rv, th, st));
    }
    function _state(uint256 id) internal view returns (Escrow.State s) { (,,,,,,, s) = e.deals(id); }

    // ---------------------------------------------------------------- create boundaries
    function testCreateDeadlineBoundaries() public {
        vm.startPrank(buyer);
        vm.expectRevert(Escrow.WrongTime.selector);
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp), TERMS); // == now
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1), TERMS); // now+1 ok
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 365 days), TERMS); // max ok
        vm.expectRevert(Escrow.WrongTime.selector);
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 365 days + 1), TERMS);
        vm.stopPrank();
        assertEq(e.nextId(), 3);
    }

    function testCreateRejectsEveryInvalidInput() public {
        vm.startPrank(buyer);
        uint64 dl = uint64(block.timestamp + 1 days);
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(address(0), arbiter, AMOUNT, dl, TERMS);
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, address(0), AMOUNT, dl, TERMS);
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, buyer, AMOUNT, dl, TERMS); // arbiter == buyer
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, seller, AMOUNT, dl, TERMS); // seller == arbiter
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, arbiter, AMOUNT, dl, bytes32(0));
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(address(e), arbiter, AMOUNT, dl, TERMS);
        vm.expectRevert(Escrow.InvalidInput.selector); e.create(seller, address(e), AMOUNT, dl, TERMS);
        vm.stopPrank();
        assertEq(e.nextId(), 1);
        assertEq(t.balanceOf(address(e)), 0);
    }

    function testCreateWithoutAllowanceOrBalanceIsAtomic() public {
        address poor = address(0xB5);
        vm.prank(poor); vm.expectRevert(); // ERC20InsufficientAllowance
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        t.mint(poor, AMOUNT - 1);
        vm.startPrank(poor); t.approve(address(e), AMOUNT); vm.expectRevert(); // ERC20InsufficientBalance
        e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        assertEq(e.nextId(), 1);
    }

    function testMockUsdcMetadataAndOpenMint() public {
        assertEq(t.decimals(), 6);
        assertEq(t.symbol(), "mUSDC");
        vm.prank(stranger); t.mint(stranger, 1); // anyone can mint: it is a lab token, never money
        assertEq(t.balanceOf(stranger), 1);
    }

    function testConstructorRejectsNonContractToken() public {
        vm.expectRevert(Escrow.InvalidInput.selector);
        new Escrow(IERC20(address(0xDEAD)));
    }

    // ---------------------------------------------------------------- constants are part of the contract's promise
    function testReviewPeriodIsExactlyTwoDays() public {
        assertEq(e.REVIEW_PERIOD(), 2 days);
        uint256 deliveredAt = block.timestamp + 3 days;
        (uint256 id,) = _fund();
        vm.warp(deliveredAt);
        vm.prank(seller); e.markDelivered(id);
        (,,,,, uint64 review,,) = e.deals(id);
        assertEq(review, deliveredAt + 2 days);
    }

    // ---------------------------------------------------------------- exact deadline boundaries
    function testDeliveryDeadlineBoundary() public {
        (uint256 id, uint64 dl) = _fund();
        vm.warp(dl - 1);
        vm.expectRevert(Escrow.WrongTime.selector); e.refundExpired(id); // one second early
        vm.warp(dl);
        vm.prank(seller); vm.expectRevert(Escrow.WrongTime.selector); e.markDelivered(id); // seller too late at == deadline
        e.refundExpired(id); // anyone, exactly at deadline
        assertEq(uint8(_state(id)), uint8(Escrow.State.Refunded));
    }

    function testSellerDeliversOneSecondBeforeDeadline() public {
        (uint256 id, uint64 dl) = _fund();
        vm.warp(dl - 1);
        vm.prank(seller); e.markDelivered(id);
        vm.expectRevert(Escrow.WrongState.selector); e.refundExpired(id); // can't refund a delivered deal
    }

    function testReviewDeadlineBoundary() public {
        (uint256 id, uint64 review) = _delivered();
        vm.warp(review - 1);
        vm.expectRevert(Escrow.WrongTime.selector); e.claimAfterReview(id);
        vm.prank(buyer); e.dispute(id); // last second to dispute
        assertEq(uint8(_state(id)), uint8(Escrow.State.Disputed));
    }

    function testReviewDeadlineExactSecondOnlyClaimWorks() public {
        (uint256 id, uint64 review) = _delivered();
        vm.warp(review);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongTime.selector); e.dispute(id);
        vm.prank(seller); vm.expectRevert(Escrow.WrongTime.selector); e.dispute(id);
        e.claimAfterReview(id);
        assertEq(t.balanceOf(seller), AMOUNT);
    }

    /// Property: at ANY moment after delivery exactly one of {dispute, claimAfterReview} is available.
    function testFuzzDisputeXorClaim(uint32 dt) public {
        (uint256 id, uint64 review) = _delivered();
        uint256 at = bound(dt, 0, 4 days) + block.timestamp;
        vm.warp(at);
        uint256 snap = vm.snapshotState();
        vm.prank(buyer);
        try e.dispute(id) { assertLt(at, review); } catch { assertGe(at, review); }
        vm.revertToState(snap);
        try e.claimAfterReview(id) { assertGe(at, review); } catch { assertLt(at, review); }
    }

    /// Property: markDelivered xor refundExpired is available at any moment before an action is taken.
    function testFuzzDeliverXorRefund(uint32 dt) public {
        (uint256 id, uint64 dl) = _fund();
        uint256 at = block.timestamp + bound(dt, 0, 10 days);
        vm.warp(at);
        uint256 snap = vm.snapshotState();
        vm.prank(seller);
        try e.markDelivered(id) { assertLt(at, dl); } catch { assertGe(at, dl); }
        vm.revertToState(snap);
        try e.refundExpired(id) { assertGe(at, dl); } catch { assertLt(at, dl); }
    }

    // ---------------------------------------------------------------- transaction-ordering conflicts
    function testOrderingDisputeVsSellerCancel() public {
        (uint256 id,) = _delivered();
        uint256 snap = vm.snapshotState();
        // Order A: buyer disputes first -> seller can no longer cancel (arbiter now decides).
        vm.prank(buyer); e.dispute(id);
        vm.prank(seller); vm.expectRevert(Escrow.WrongState.selector); e.cancelBySeller(id);
        vm.revertToState(snap);
        // Order B: seller cancels first -> buyer refunded, dispute impossible.
        vm.prank(seller); e.cancelBySeller(id);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongState.selector); e.dispute(id);
        assertEq(t.balanceOf(buyer), 100 * AMOUNT);
    }

    function testOrderingReleaseVsDispute() public {
        (uint256 id,) = _delivered();
        uint256 snap = vm.snapshotState();
        vm.prank(buyer); e.release(id);
        vm.prank(seller); vm.expectRevert(Escrow.WrongState.selector); e.dispute(id);
        vm.revertToState(snap);
        vm.prank(seller); e.dispute(id);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongState.selector); e.release(id);
    }

    function testOrderingDeliverVsExpireRefundAtDeadlineMinusOne() public {
        (uint256 id, uint64 dl) = _fund();
        vm.warp(dl - 1);
        uint256 snap = vm.snapshotState();
        vm.prank(seller); e.markDelivered(id); // included first
        vm.expectRevert(Escrow.WrongState.selector); e.refundExpired(id);
        vm.revertToState(snap);
        vm.expectRevert(Escrow.WrongTime.selector); e.refundExpired(id); // refund can't pre-empt
    }

    function testSellerCannotCancelAfterDispute() public {
        (uint256 id,) = _delivered();
        vm.prank(seller); e.dispute(id);
        vm.prank(seller); vm.expectRevert(Escrow.WrongState.selector); e.cancelBySeller(id);
    }

    function testBuyerCannotRefundHimselfPreDeadline() public {
        (uint256 id,) = _fund();
        vm.prank(buyer); vm.expectRevert(Escrow.WrongTime.selector); e.refundExpired(id);
        vm.prank(buyer); vm.expectRevert(Escrow.Unauthorized.selector); e.cancelBySeller(id);
    }

    // ---------------------------------------------------------------- authorization matrix
    function testAuthorizationMatrix() public {
        (uint256 id,) = _fund();
        address[4] memory nonSellers = [buyer, arbiter, stranger, address(e)];
        for (uint256 i; i < nonSellers.length; i++) {
            vm.prank(nonSellers[i]); vm.expectRevert(Escrow.Unauthorized.selector); e.markDelivered(id);
            vm.prank(nonSellers[i]); vm.expectRevert(Escrow.Unauthorized.selector); e.cancelBySeller(id);
        }
        vm.prank(seller); e.markDelivered(id);
        address[3] memory nonBuyers = [seller, arbiter, stranger];
        for (uint256 i; i < nonBuyers.length; i++) {
            vm.prank(nonBuyers[i]); vm.expectRevert(Escrow.Unauthorized.selector); e.release(id);
        }
        address[2] memory nonParties = [arbiter, stranger];
        for (uint256 i; i < nonParties.length; i++) {
            vm.prank(nonParties[i]); vm.expectRevert(Escrow.Unauthorized.selector); e.dispute(id);
        }
        vm.prank(buyer); e.dispute(id);
        address[3] memory nonArbiters = [buyer, seller, stranger];
        for (uint256 i; i < nonArbiters.length; i++) {
            vm.prank(nonArbiters[i]); vm.expectRevert(Escrow.Unauthorized.selector); e.resolve(id, 0);
        }
    }

    function testNonexistentDealRejectsEverything() public {
        vm.expectRevert(Escrow.WrongState.selector); e.markDelivered(0);
        vm.expectRevert(Escrow.WrongState.selector); e.release(999);
        vm.expectRevert(Escrow.WrongState.selector); e.refundExpired(999);
        vm.expectRevert(Escrow.WrongState.selector); e.claimAfterReview(999);
        vm.expectRevert(Escrow.WrongState.selector); e.cancelBySeller(999);
        vm.expectRevert(Escrow.WrongState.selector); e.dispute(999);
        vm.expectRevert(Escrow.WrongState.selector); e.resolve(999, 0);
    }

    // ---------------------------------------------------------------- terminal-state immutability
    function _callEverything(uint256 id) internal {
        address[5] memory actors = [buyer, seller, arbiter, stranger, address(this)];
        for (uint256 i; i < actors.length; i++) {
            vm.startPrank(actors[i]);
            (bool a,) = address(e).call(abi.encodeCall(Escrow.markDelivered, (id)));
            (bool b,) = address(e).call(abi.encodeCall(Escrow.release, (id)));
            (bool c,) = address(e).call(abi.encodeCall(Escrow.refundExpired, (id)));
            (bool d,) = address(e).call(abi.encodeCall(Escrow.claimAfterReview, (id)));
            (bool f,) = address(e).call(abi.encodeCall(Escrow.cancelBySeller, (id)));
            (bool g,) = address(e).call(abi.encodeCall(Escrow.dispute, (id)));
            (bool h,) = address(e).call(abi.encodeCall(Escrow.resolve, (id, 0)));
            vm.stopPrank();
            assertFalse(a || b || c || d || f || g || h, "terminal state accepted a call");
        }
    }

    function testTerminalStatesAreImmutable() public {
        uint256 snap = vm.snapshotState();
        // Released
        (uint256 id,) = _delivered(); vm.prank(buyer); e.release(id);
        _assertFrozen(id, Escrow.State.Released);
        vm.revertToState(snap);
        // Refunded (expiry)
        (id,) = _fund(); vm.warp(block.timestamp + 8 days); e.refundExpired(id);
        _assertFrozen(id, Escrow.State.Refunded);
        vm.revertToState(snap);
        // Refunded (seller cancel)
        (id,) = _fund(); vm.prank(seller); e.cancelBySeller(id);
        _assertFrozen(id, Escrow.State.Refunded);
        vm.revertToState(snap);
        // Released (timeout)
        (id,) = _delivered(); vm.warp(block.timestamp + 2 days); e.claimAfterReview(id);
        _assertFrozen(id, Escrow.State.Released);
        vm.revertToState(snap);
        // Resolved
        (id,) = _delivered(); vm.prank(buyer); e.dispute(id); vm.prank(arbiter); e.resolve(id, 123);
        _assertFrozen(id, Escrow.State.Resolved);
    }

    function _assertFrozen(uint256 id, Escrow.State expected) internal {
        assertEq(uint8(_state(id)), uint8(expected));
        bytes32 h = _dealHash(id);
        uint256 bal = t.balanceOf(address(e));
        vm.warp(block.timestamp + 400 days);
        _callEverything(id);
        assertEq(_dealHash(id), h, "deal mutated");
        assertEq(t.balanceOf(address(e)), bal, "escrow balance moved");
    }

    // ---------------------------------------------------------------- dispute liveness (finding F-01) and griefing (F-09)
    /// DOCUMENTS THE KNOWN FLAW: once Disputed, only the arbiter can move funds, forever.
    function testDisputedFundsLockedForeverIfArbiterSilent() public {
        (uint256 id,) = _delivered();
        vm.prank(buyer); e.dispute(id);
        vm.warp(block.timestamp + 3650 days);
        address[5] memory actors = [buyer, seller, stranger, address(this), address(e)];
        for (uint256 i; i < actors.length; i++) {
            vm.startPrank(actors[i]);
            (bool a,) = address(e).call(abi.encodeCall(Escrow.release, (id)));
            (bool b,) = address(e).call(abi.encodeCall(Escrow.refundExpired, (id)));
            (bool c,) = address(e).call(abi.encodeCall(Escrow.claimAfterReview, (id)));
            (bool d,) = address(e).call(abi.encodeCall(Escrow.cancelBySeller, (id)));
            (bool f,) = address(e).call(abi.encodeCall(Escrow.resolve, (id, 0)));
            vm.stopPrank();
            assertFalse(a || b || c || d || f);
        }
        assertEq(uint8(_state(id)), uint8(Escrow.State.Disputed));
        assertEq(t.balanceOf(address(e)), AMOUNT, "funds still held, unreachable without the arbiter");
        vm.prank(arbiter); e.resolve(id, 0); // the arbiter returning is the ONLY way out
        assertEq(t.balanceOf(seller), AMOUNT);
    }

    /// F-09: disputing costs only gas; the seller can also dispute their own delivery, which removes the buyer's release().
    function testSellerCanDisputeOwnDeliveryAndBuyerCannotRelease() public {
        (uint256 id,) = _delivered();
        vm.prank(seller); e.dispute(id);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongState.selector); e.release(id);
    }

    // ---------------------------------------------------------------- dispute split properties
    function testFuzzResolveConservesFunds(uint256 split) public {
        split = bound(split, 0, AMOUNT);
        (uint256 id,) = _delivered();
        vm.prank(seller); e.dispute(id);
        uint256 b0 = t.balanceOf(buyer); uint256 s0 = t.balanceOf(seller);
        vm.prank(arbiter); e.resolve(id, split);
        assertEq(t.balanceOf(buyer) - b0, split);
        assertEq(t.balanceOf(seller) - s0, AMOUNT - split);
        assertEq(t.balanceOf(arbiter), 0, "arbiter must never be paid");
        assertEq(t.balanceOf(address(e)), 0);
    }

    function testResolveBoundaries() public {
        (uint256 id,) = _delivered();
        vm.prank(buyer); e.dispute(id);
        vm.prank(arbiter); vm.expectRevert(Escrow.InvalidInput.selector); e.resolve(id, AMOUNT + 1);
        vm.prank(arbiter); vm.expectRevert(Escrow.InvalidInput.selector); e.resolve(id, type(uint256).max);
        vm.prank(arbiter); e.resolve(id, AMOUNT); // full refund allowed
        assertEq(t.balanceOf(seller), 0);
    }

    // ---------------------------------------------------------------- concurrency
    function testManyConcurrentDealsStayIsolated() public {
        uint256 n = 12;
        uint256[] memory ids = new uint256[](n);
        for (uint256 i; i < n; i++) {
            vm.prank(buyer);
            ids[i] = e.create(seller, arbiter, AMOUNT + i, uint64(block.timestamp + 3 days), keccak256(abi.encode(i)));
        }
        assertEq(t.balanceOf(address(e)), n * AMOUNT + (n * (n - 1)) / 2);
        // drive each deal down a different path
        for (uint256 i; i < n; i++) {
            if (i % 4 == 0) { vm.prank(seller); e.cancelBySeller(ids[i]); }
            else if (i % 4 == 1) { vm.prank(seller); e.markDelivered(ids[i]); vm.prank(buyer); e.release(ids[i]); }
            else if (i % 4 == 2) { vm.prank(seller); e.markDelivered(ids[i]); vm.prank(buyer); e.dispute(ids[i]); }
            // i % 4 == 3 stays funded
        }
        uint256 open;
        for (uint256 i; i < n; i++) if (i % 4 >= 2) open += AMOUNT + i;
        assertEq(t.balanceOf(address(e)), open);
        // settle disputes with distinct splits, expire the rest
        for (uint256 i = 2; i < n; i += 4) { vm.prank(arbiter); e.resolve(ids[i], i); }
        vm.warp(block.timestamp + 4 days);
        for (uint256 i = 3; i < n; i += 4) e.refundExpired(ids[i]);
        assertEq(t.balanceOf(address(e)), 0, "all deals settled, nothing stranded");
        assertEq(t.balanceOf(buyer) + t.balanceOf(seller), 100 * AMOUNT, "no value created or lost");
        // one deal's terminal state did not affect another's id space
        assertEq(e.nextId(), n + 1);
    }

    function testTwoBuyersSameSellerIndependentDeals() public {
        address buyer2 = address(0xB6);
        t.mint(buyer2, AMOUNT); vm.prank(buyer2); t.approve(address(e), AMOUNT);
        (uint256 a,) = _fund();
        vm.prank(buyer2); uint256 b = e.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        // state check precedes auth: release on a Funded deal is WrongState, so deliver first
        vm.prank(seller); e.markDelivered(b);
        vm.prank(buyer); vm.expectRevert(Escrow.Unauthorized.selector); e.release(b);
        vm.prank(buyer2); e.release(b);
        assertEq(uint8(_state(a)), uint8(Escrow.State.Funded));
        assertEq(t.balanceOf(address(e)), AMOUNT);
    }

    // ---------------------------------------------------------------- unexpected token balances
    function testDonationBeforeCreateDoesNotBreakDeposit() public {
        t.mint(address(e), 777); // unsolicited transfer
        (uint256 id,) = _fund();
        assertEq(t.balanceOf(address(e)), AMOUNT + 777);
        vm.prank(seller); e.markDelivered(id); vm.prank(buyer); e.release(id);
        assertEq(t.balanceOf(seller), AMOUNT, "seller gets exactly the deal amount");
        assertEq(t.balanceOf(address(e)), 777, "donation stays stranded (no sweep function; documented)");
    }

    function testDonationCannotChangePayouts() public {
        (uint256 id,) = _delivered();
        vm.prank(buyer); e.dispute(id);
        t.mint(address(e), 5 * AMOUNT);
        vm.prank(arbiter); e.resolve(id, 10);
        assertEq(t.balanceOf(buyer), 100 * AMOUNT - AMOUNT + 10);
        assertEq(t.balanceOf(seller), AMOUNT - 10);
    }

    // ---------------------------------------------------------------- odd tokens
    function testFeeOnTransferTokenRejectedAtDeposit() public {
        FeeOnTransferToken ft = new FeeOnTransferToken();
        Escrow fe = new Escrow(ft);
        ft.mint(buyer, AMOUNT); vm.startPrank(buyer); ft.approve(address(fe), AMOUNT);
        vm.expectRevert(Escrow.IncorrectDeposit.selector);
        fe.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        assertEq(ft.balanceOf(buyer), AMOUNT);
        assertEq(fe.nextId(), 1);
    }

    /// KNOWN LIMITATION (finding F-05): payout-side fees are not detected; the seller is shorted.
    function testOutgoingFeeTokenShortsRecipient() public {
        OutgoingFeeToken ot = new OutgoingFeeToken();
        Escrow oe = new Escrow(ot);
        ot.setFeeFrom(address(oe));
        ot.mint(buyer, AMOUNT); vm.startPrank(buyer); ot.approve(address(oe), AMOUNT);
        uint256 id = oe.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); oe.markDelivered(id); vm.prank(buyer); oe.release(id);
        assertEq(ot.balanceOf(seller), AMOUNT - 1, "recipient shorted by token fee");
        assertEq(ot.balanceOf(address(oe)), 0);
    }

    /// KNOWN LIMITATION (finding F-02): a blacklisted payee freezes settlement; atomic revert keeps state intact.
    function testBlacklistedSellerFreezesReleaseUntilUnblocked() public {
        BlacklistToken bt = new BlacklistToken();
        Escrow be = new Escrow(bt);
        bt.mint(buyer, AMOUNT); vm.startPrank(buyer); bt.approve(address(be), AMOUNT);
        uint256 id = be.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); be.markDelivered(id);
        bt.setBlocked(seller, true);
        vm.prank(buyer); vm.expectRevert(bytes("blocked")); be.release(id);
        vm.warp(block.timestamp + 2 days);
        vm.expectRevert(bytes("blocked")); be.claimAfterReview(id);
        (,,,,,,, Escrow.State s) = be.deals(id);
        assertEq(uint8(s), uint8(Escrow.State.Delivered), "failed settlement leaves state untouched");
        assertEq(bt.balanceOf(address(be)), AMOUNT, "funds still held");
        bt.setBlocked(seller, false);
        be.claimAfterReview(id);
        assertEq(bt.balanceOf(seller), AMOUNT);
    }

    /// F-02 variant: a blocked buyer can stop the arbiter from awarding the buyer anything,
    /// and (worse) a blocked seller + split>0 reverts the whole resolve.
    function testBlacklistedBuyerBlocksRefundButArbiterCanPaySellerOnly() public {
        BlacklistToken bt = new BlacklistToken();
        Escrow be = new Escrow(bt);
        bt.mint(buyer, AMOUNT); vm.startPrank(buyer); bt.approve(address(be), AMOUNT);
        uint256 id = be.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); be.markDelivered(id);
        vm.prank(buyer); be.dispute(id);
        bt.setBlocked(buyer, true);
        vm.prank(arbiter); vm.expectRevert(bytes("blocked")); be.resolve(id, 1);
        vm.prank(arbiter); be.resolve(id, 0); // 0 to buyer: the only payable split
        assertEq(bt.balanceOf(seller), AMOUNT);
    }

    function testFalseReturningTokenRevertsSettlementAtomically() public {
        FalseReturnToken ft = new FalseReturnToken();
        Escrow fe = new Escrow(ft);
        ft.mint(buyer, AMOUNT); vm.startPrank(buyer); ft.approve(address(fe), AMOUNT);
        uint256 id = fe.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); fe.markDelivered(id);
        ft.setBad(seller);
        vm.prank(buyer); vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, address(ft)));
        fe.release(id);
        (,,,,,,, Escrow.State s) = fe.deals(id);
        assertEq(uint8(s), uint8(Escrow.State.Delivered));
    }

    function testNoReturnValueTokenFullFlowWorks() public {
        NoReturnToken nt = new NoReturnToken();
        Escrow ne = new Escrow(IERC20(address(nt)));
        nt.mint(buyer, AMOUNT); vm.startPrank(buyer); nt.approve(address(ne), AMOUNT);
        uint256 id = ne.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); ne.markDelivered(id); vm.prank(buyer); ne.dispute(id);
        vm.prank(arbiter); ne.resolve(id, 400e6);
        assertEq(nt.balanceOf(buyer), 400e6);
        assertEq(nt.balanceOf(seller), 600e6);
        assertEq(nt.balanceOf(address(ne)), 0);
    }

    // ---------------------------------------------------------------- hostile recipients (ERC-777-style hooks)
    function _hookSetup(Party sellerP, Party buyerP, bool sellerIsParty, bool buyerIsParty)
        internal returns (HookToken ht, Escrow he, uint256 id)
    {
        ht = new HookToken(); he = new Escrow(ht);
        address b = buyerIsParty ? address(buyerP) : buyer;
        address s = sellerIsParty ? address(sellerP) : seller;
        ht.mint(b, AMOUNT);
        if (buyerIsParty) {
            buyerP.exec(address(ht), abi.encodeCall(IERC20.approve, (address(he), AMOUNT)));
            (bool ok, bytes memory r) = buyerP.exec(address(he), abi.encodeCall(Escrow.create, (s, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS)));
            assertTrue(ok); id = abi.decode(r, (uint256));
        } else {
            vm.startPrank(b); ht.approve(address(he), AMOUNT);
            id = he.create(s, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
            vm.stopPrank();
        }
    }

    function testHookSellerCannotReenterOnRelease() public {
        Party sp = new Party();
        (HookToken ht, Escrow he, uint256 id) = _hookSetup(sp, Party(address(0)), true, false);
        sp.exec(address(he), abi.encodeCall(Escrow.markDelivered, (id)));
        sp.arm(he, id);
        vm.prank(buyer); he.release(id);
        assertEq(sp.attempts(), 8, "hook fired");
        assertEq(sp.successes(), 0, "no re-entrant call succeeded");
        assertEq(ht.balanceOf(address(sp)), AMOUNT);
        assertEq(ht.balanceOf(address(he)), 0);
    }

    function testHookSellerCannotReenterOnResolve() public {
        Party sp = new Party();
        (HookToken ht, Escrow he, uint256 id) = _hookSetup(sp, Party(address(0)), true, false);
        sp.exec(address(he), abi.encodeCall(Escrow.markDelivered, (id)));
        sp.exec(address(he), abi.encodeCall(Escrow.dispute, (id)));
        sp.arm(he, id);
        vm.prank(arbiter); he.resolve(id, 250e6);
        assertEq(sp.successes(), 0);
        assertEq(ht.balanceOf(address(sp)), 750e6);
        assertEq(ht.balanceOf(buyer), 250e6);
        assertEq(ht.balanceOf(address(he)), 0);
    }

    function testHookBuyerCannotReenterOnRefund() public {
        Party bp = new Party();
        (HookToken ht, Escrow he, uint256 id) = _hookSetup(Party(address(0)), bp, false, true);
        bp.arm(he, id); // armed AFTER create so the deposit mint/transfer does not consume the volley
        vm.prank(seller); he.cancelBySeller(id);
        assertEq(bp.attempts(), 8);
        assertEq(bp.successes(), 0);
        assertEq(ht.balanceOf(address(bp)), AMOUNT);
        assertEq(ht.balanceOf(address(he)), 0);
    }

    function testHookBuyerCannotReenterOnResolve() public {
        Party bp = new Party();
        (HookToken ht, Escrow he, uint256 id) = _hookSetup(Party(address(0)), bp, false, true);
        vm.prank(seller); he.markDelivered(id);
        bp.exec(address(he), abi.encodeCall(Escrow.dispute, (id)));
        bp.arm(he, id);
        vm.prank(arbiter); he.resolve(id, AMOUNT / 2);
        assertEq(bp.successes(), 0);
        assertEq(ht.balanceOf(address(bp)), AMOUNT / 2);
        assertEq(ht.balanceOf(seller), AMOUNT / 2);
    }

    // ---------------------------------------------------------------- independent-review follow-ups (R-1..R-4)
    /// R-1 (review F4): a fee-ON-TOP payout token lets one deal's settlement drain another deal's funds. Documents the limit.
    function testFeeOnTopTokenDrainsOtherDeals() public {
        FeeOnTopToken ft = new FeeOnTopToken(); Escrow fe = new Escrow(ft);
        ft.setFeeFrom(address(fe)); ft.mint(buyer, 2 * AMOUNT + 10);
        vm.startPrank(buyer); ft.approve(address(fe), type(uint256).max);
        uint256 a = fe.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        uint256 b = fe.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        vm.prank(seller); fe.cancelBySeller(a);                 // pays buyer AMOUNT, burns 1 extra from the pool
        assertEq(ft.balanceOf(address(fe)), AMOUNT - 1, "pool is now 1 short of deal b's liability");
        vm.prank(seller); vm.expectRevert(); fe.cancelBySeller(b); // b can no longer be paid in full
    }

    /// R-2 (review F5): a shrinking balance reports Panic, not IncorrectDeposit — still atomic, wrong error class.
    function testShrinkingBalanceTokenRevertsAtomically() public {
        ShrinkingBalanceToken st = new ShrinkingBalanceToken(); Escrow se = new Escrow(st);
        st.mint(buyer, AMOUNT); st.mint(address(se), 5);
        vm.startPrank(buyer); st.approve(address(se), AMOUNT);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x11));
        se.create(seller, arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        assertEq(se.nextId(), 1); assertEq(st.balanceOf(buyer), AMOUNT);
    }

    /// R-3 (review F2): marking delivered from inside the deposit pull. markDelivered/dispute are unguarded, but only the
    /// SELLER can call them, so this needs the buyer to name the token itself as seller (self-inflicted).
    function testSellerTokenCanMarkDeliveredDuringCreate() public {
        SellerToken tk = new SellerToken(); Escrow te = new Escrow(tk);
        tk.setEscrow(address(te)); tk.mint(buyer, AMOUNT);
        vm.startPrank(buyer); tk.approve(address(te), AMOUNT);
        uint256 id = te.create(address(tk), arbiter, AMOUNT, uint64(block.timestamp + 1 days), TERMS);
        vm.stopPrank();
        (,,,,,,, Escrow.State s) = te.deals(id);
        assertEq(uint8(s), uint8(Escrow.State.Delivered), "born Delivered: only possible if the buyer chose the token as seller");
    }

    /// R-4 (review F1): after markDelivered the buyer has NO refund path; silence for 2 days pays the seller in full.
    function testNoRefundPathAfterDeliveryClaimPaysSellerInFull() public {
        (uint256 id, uint64 review) = _delivered();
        vm.warp(review);
        vm.prank(buyer); vm.expectRevert(Escrow.WrongState.selector); e.refundExpired(id);
        e.claimAfterReview(id);
        assertEq(t.balanceOf(seller), AMOUNT);
    }
}
