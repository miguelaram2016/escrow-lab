// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Escrow} from "../../src/Escrow.sol";
import {MockUSDC} from "../../src/MockUSDC.sol";

interface Vm {
    function warp(uint256) external;
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function assume(bool) external;
}

/// Symbolic checks for Halmos (`halmos --contract EscrowSymbolic`). Foundry ignores `check_*` functions.
/// Each property quantifies over ALL values of its arguments (up to the solver's bounds), unlike fuzzing which samples.
contract EscrowSymbolic {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    Escrow e;
    MockUSDC t;
    address constant BUYER = address(0xB1);
    address constant SELLER = address(0xB2);
    address constant ARBITER = address(0xB3);
    uint256 constant AMOUNT = 1000e6;
    uint64 constant DEADLINE = 1_000_000;

    function setUp() public {
        vm.warp(1);
        t = new MockUSDC();
        e = new Escrow(t);
        t.mint(BUYER, AMOUNT);
        vm.prank(BUYER); t.approve(address(e), AMOUNT);
        vm.prank(BUYER); e.create(SELLER, ARBITER, AMOUNT, DEADLINE, keccak256("t"));
    }

    /// markDelivered succeeds exactly when now < deadline (seller, Funded).
    function check_markDeliveredOnlyBeforeDeadline(uint256 ts) public {
        vm.assume(ts >= 1 && ts < 2 ** 40);
        vm.warp(ts);
        vm.prank(SELLER);
        (bool ok,) = address(e).call(abi.encodeCall(Escrow.markDelivered, (1)));
        assert(ok == (ts < DEADLINE));
    }

    /// refundExpired succeeds exactly when now >= deadline (anyone, Funded) -> with the check above the two are mutually exclusive.
    function check_refundOnlyAtOrAfterDeadline(uint256 ts, address caller) public {
        vm.assume(ts >= 1 && ts < 2 ** 40);
        vm.warp(ts);
        vm.prank(caller);
        (bool ok,) = address(e).call(abi.encodeCall(Escrow.refundExpired, (1)));
        assert(ok == (ts >= DEADLINE));
        if (ok) assert(t.balanceOf(BUYER) == AMOUNT && t.balanceOf(address(e)) == 0);
    }

    /// release works iff the caller is the buyer; funds go to the seller in full.
    function check_releaseOnlyBuyer(address caller) public {
        vm.prank(SELLER); e.markDelivered(1);
        vm.prank(caller);
        (bool ok,) = address(e).call(abi.encodeCall(Escrow.release, (1)));
        assert(ok == (caller == BUYER));
        if (ok) assert(t.balanceOf(SELLER) == AMOUNT && t.balanceOf(address(e)) == 0);
    }

    /// For EVERY split: resolve succeeds iff split <= amount and conserves value; the arbiter is never paid.
    function check_resolveConserves(uint256 split) public {
        vm.prank(SELLER); e.markDelivered(1);
        vm.prank(BUYER); e.dispute(1);
        vm.prank(ARBITER);
        (bool ok,) = address(e).call(abi.encodeCall(Escrow.resolve, (1, split)));
        assert(ok == (split <= AMOUNT));
        if (ok) {
            assert(t.balanceOf(BUYER) == split);
            assert(t.balanceOf(SELLER) == AMOUNT - split);
            assert(t.balanceOf(address(e)) == 0);
            assert(t.balanceOf(ARBITER) == 0);
        }
    }

    /// dispute vs claimAfterReview are mutually exclusive at every instant after delivery.
    function check_disputeXorClaim(uint256 ts) public {
        vm.warp(10);
        vm.prank(SELLER); e.markDelivered(1);                 // review deadline = 10 + 2 days
        uint256 review = 10 + 2 days;
        vm.assume(ts >= 10 && ts < 2 ** 40);
        vm.warp(ts);
        vm.prank(BUYER);
        (bool d,) = address(e).call(abi.encodeCall(Escrow.dispute, (1)));
        assert(d == (ts < review));
        if (!d) {
            (bool c,) = address(e).call(abi.encodeCall(Escrow.claimAfterReview, (1)));
            assert(c == (ts >= review));
        }
    }

    /// Terminal state accepts nothing: after cancel, every function by every caller fails.
    function check_terminalAcceptsNothing(address caller, uint256 split) public {
        vm.prank(SELLER); e.cancelBySeller(1);
        vm.warp(block.timestamp + 5000 days);
        vm.startPrank(caller);
        (bool a,) = address(e).call(abi.encodeCall(Escrow.markDelivered, (1)));
        (bool b,) = address(e).call(abi.encodeCall(Escrow.release, (1)));
        (bool c,) = address(e).call(abi.encodeCall(Escrow.refundExpired, (1)));
        (bool d,) = address(e).call(abi.encodeCall(Escrow.claimAfterReview, (1)));
        (bool f,) = address(e).call(abi.encodeCall(Escrow.cancelBySeller, (1)));
        (bool g,) = address(e).call(abi.encodeCall(Escrow.dispute, (1)));
        (bool h,) = address(e).call(abi.encodeCall(Escrow.resolve, (1, split)));
        vm.stopPrank();
        assert(!(a || b || c || d || f || g || h));
    }
}
