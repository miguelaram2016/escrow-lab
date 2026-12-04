// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Escrow} from "../src/Escrow.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

/// Model-based handler. Every call goes through a reference model of the rules; the handler
/// records a violation when the contract's accept/reject decision or payout differs from the model.
contract ModelHandler is Test {
    Escrow public e;
    MockUSDC public t;

    address[] public buyers;
    address[] public sellers;
    address[] public arbiters;
    address[] public strangers;
    address[] public everyone;

    uint256 public minted;
    uint256 public donated;
    uint256 public created;
    uint256 public violations;           // any model disagreement
    string public lastViolation;
    uint256[7] public okCount;           // successful calls per function (coverage evidence)
    uint256[7] public revertCount;
    mapping(uint256 => bytes32) public frozenHash; // terminal-state fingerprint
    mapping(uint256 => uint8) public shadowState;   // the state the MODEL says each deal is in (independent of the contract)
    mapping(uint256 => uint256) public paidBuyer;   // cumulative tokens the buyer received from this deal
    mapping(uint256 => uint256) public paidSeller;
    mapping(uint256 => uint256) public settleCount; // how many times this deal paid out (must be 0 or 1)

    constructor(Escrow e_, MockUSDC t_) {
        e = e_; t = t_;
        for (uint160 i; i < 3; i++) { buyers.push(address(0xB100 + i)); sellers.push(address(0xB200 + i)); arbiters.push(address(0xB300 + i)); }
        for (uint160 i; i < 2; i++) strangers.push(address(0xB400 + i));
        _all(buyers); _all(sellers); _all(arbiters); _all(strangers);
        for (uint256 i; i < buyers.length; i++) {
            t.mint(buyers[i], 1e12); minted += 1e12;
            vm.prank(buyers[i]); t.approve(address(e), type(uint256).max);
        }
    }
    function _all(address[] storage a) internal { for (uint256 i; i < a.length; i++) everyone.push(a[i]); }

    /// Quiet replacement for forge-std _b(): same wrap-around, no console noise.
    function _b(uint256 x, uint256 lo, uint256 hi) internal pure returns (uint256) { return lo + (x % (hi - lo + 1)); }

    function _fail(string memory why) internal { violations++; lastViolation = why; }

    // -------------------------------------------------- actions
    function create(uint256 bi, uint256 si, uint256 ai, uint256 amount, uint256 days_) external {
        address b = buyers[bi % buyers.length]; address s = sellers[si % sellers.length]; address a = arbiters[ai % arbiters.length];
        amount = _b(amount, 1, 1e9);
        uint64 dl = uint64(block.timestamp + _b(days_, 1, 365 days));
        vm.prank(b);
        try e.create(s, a, amount, dl, keccak256(abi.encode(created))) returns (uint256 id) {
            if (id != created + 1) _fail("id not sequential");
            created++;
            shadowState[id] = uint8(Escrow.State.Funded);
        } catch { _fail("valid create reverted"); }
        _record();
    }

    struct Pre {
        address b; address s; address a; uint256 amt; uint64 dl; uint64 rv; Escrow.State st;
        uint256 bb; uint256 sb; uint256 ab; uint256 eb; uint256 split;
    }

    function _pre(uint256 id, uint256 fn, uint256 split) internal view returns (Pre memory p) {
        (p.b, p.s, p.a, p.amt, p.dl, p.rv,, p.st) = e.deals(id);
        p.bb = t.balanceOf(p.b); p.sb = t.balanceOf(p.s); p.ab = t.balanceOf(p.a); p.eb = t.balanceOf(address(e));
        // 1/4 of resolve calls use an out-of-range split on purpose
        p.split = fn == 6 ? (split % 4 == 0 ? p.amt + 1 + (split % 7) : _b(split, 0, p.amt)) : 0;
    }

    /// Workflow-biased action: picks a function that is plausible for the deal's current state so
    /// deep paths (deliver -> dispute -> resolve, etc.) are reached within one short run.
    function step(uint256 actorSeed, uint256 idSeed, uint256 fnSeed, uint256 split) external {
        if (created == 0) return;
        uint256 id = _b(idSeed, 1, created);
        (,,,,,,, Escrow.State st) = e.deals(id);
        uint256[4] memory cands;
        if (st == Escrow.State.Funded) cands = [uint256(0), 0, 2, 4];
        else if (st == Escrow.State.Delivered) cands = [uint256(1), 3, 5, 4];
        else if (st == Escrow.State.Disputed) cands = [uint256(6), 6, 6, 3];
        else cands = [uint256(0), 1, 4, 6];
        _act(actorSeed, id, cands[fnSeed % 4], split);
    }

    function act(uint256 actorSeed, uint256 idSeed, uint256 fnSeed, uint256 split) external {
        if (created == 0) return;
        _act(actorSeed, _b(idSeed, 1, created), fnSeed % 7, split);
    }

    function _act(uint256 actorSeed, uint256 id, uint256 fn, uint256 split) internal {
        Pre memory p = _pre(id, fn, split);
        address caller = _pickCaller(actorSeed, p);
        bool expect = _model(fn, caller, p);

        vm.prank(caller);
        (bool ok,) = address(e).call(_data(fn, id, p.split));
        if (ok != expect) _fail(string.concat("accept/reject mismatch fn=", vm.toString(fn)));
        if (ok) okCount[fn]++; else revertCount[fn]++;
        _check(id, fn, ok, p);
        _record();
    }

    /// 80% of calls come from a real role of the deal (so valid paths are reached), 20% from anyone.
    function _pickCaller(uint256 seed, Pre memory p) internal view returns (address) {
        uint256 k = seed % 10;
        if (k < 3) return p.b;
        if (k < 6) return p.s;
        if (k < 8) return p.a;
        return everyone[(seed / 10) % everyone.length];
    }

    function _check(uint256 id, uint256 fn, bool ok, Pre memory p) internal {
        if (t.balanceOf(p.b) < p.bb || t.balanceOf(p.s) < p.sb) { _fail("a party balance decreased"); return; }
        uint256 db = t.balanceOf(p.b) - p.bb;
        uint256 ds = t.balanceOf(p.s) - p.sb;
        if (t.balanceOf(p.a) != p.ab) _fail("arbiter balance changed");
        (,,,,,,, Escrow.State post) = e.deals(id);
        if (!ok) {
            if (db != 0 || ds != 0 || t.balanceOf(address(e)) != p.eb) _fail("revert moved funds");
            if (post != p.st) _fail("revert changed state");
            return;
        }
        uint256 payB; uint256 payS; Escrow.State want;
        if (fn == 0) want = Escrow.State.Delivered;
        else if (fn == 1 || fn == 3) { want = Escrow.State.Released; payS = p.amt; }
        else if (fn == 2 || fn == 4) { want = Escrow.State.Refunded; payB = p.amt; }
        else if (fn == 5) want = Escrow.State.Disputed;
        else { want = Escrow.State.Resolved; payB = p.split; payS = p.amt - p.split; }
        if (post != want) _fail("wrong post state");
        shadowState[id] = uint8(want);
        if (payB + payS != 0) { settleCount[id]++; paidBuyer[id] += payB; paidSeller[id] += payS; }
        if (db != payB || ds != payS) _fail("wrong payout");
        if (p.eb - t.balanceOf(address(e)) != payB + payS) _fail("escrow outflow != payout");
    }

    function warp(uint256 dt) external { vm.warp(block.timestamp + _b(dt, 0, 3 days)); }

    /// Land exactly on, or one second either side of, a deadline of an existing deal.
    function warpToBoundary(uint256 idSeed, uint256 which) external {
        if (created == 0) return;
        uint256 id = _b(idSeed, 1, created);
        (,,,, uint64 dl, uint64 rv,,) = e.deals(id);
        uint256 target = (which % 2 == 0 || rv == 0) ? dl : rv;
        if (which % 3 == 1 && target > 0) target -= 1; else if (which % 3 == 2) target += 1;
        if (target > block.timestamp) vm.warp(target);
    }

    function donate(uint256 amount) external {
        amount = _b(amount, 1, 1e6);
        t.mint(address(e), amount); minted += amount; donated += amount;
    }

    // -------------------------------------------------- reference model
    function _model(uint256 fn, address caller, Pre memory p) internal view returns (bool) {
        uint256 n = block.timestamp;
        Escrow.State st = p.st;
        if (fn == 0) return st == Escrow.State.Funded && caller == p.s && n < p.dl;
        if (fn == 1) return st == Escrow.State.Delivered && caller == p.b;
        if (fn == 2) return st == Escrow.State.Funded && n >= p.dl;
        if (fn == 3) return st == Escrow.State.Delivered && n >= p.rv;
        if (fn == 4) return (st == Escrow.State.Funded || st == Escrow.State.Delivered) && caller == p.s;
        if (fn == 5) return st == Escrow.State.Delivered && (caller == p.b || caller == p.s) && n < p.rv;
        return st == Escrow.State.Disputed && caller == p.a && p.split <= p.amt;
    }

    function _data(uint256 fn, uint256 id, uint256 split) internal pure returns (bytes memory) {
        if (fn == 0) return abi.encodeCall(Escrow.markDelivered, (id));
        if (fn == 1) return abi.encodeCall(Escrow.release, (id));
        if (fn == 2) return abi.encodeCall(Escrow.refundExpired, (id));
        if (fn == 3) return abi.encodeCall(Escrow.claimAfterReview, (id));
        if (fn == 4) return abi.encodeCall(Escrow.cancelBySeller, (id));
        if (fn == 5) return abi.encodeCall(Escrow.dispute, (id));
        return abi.encodeCall(Escrow.resolve, (id, split));
    }

    function hashOf(uint256 id) public view returns (bytes32) {
        (address b, address s, address a, uint256 amt, uint64 dl, uint64 rv, bytes32 th, Escrow.State st) = e.deals(id);
        return keccak256(abi.encode(b, s, a, amt, dl, rv, th, st));
    }
    function isTerminal(Escrow.State st) public pure returns (bool) {
        return st == Escrow.State.Released || st == Escrow.State.Refunded || st == Escrow.State.Resolved;
    }
    /// Remember the fingerprint of every deal the first time it is seen terminal.
    function _record() internal {
        for (uint256 id = 1; id <= created; id++) {
            (,,,,,,, Escrow.State st) = e.deals(id);
            if (isTerminal(st) && frozenHash[id] == bytes32(0)) frozenHash[id] = hashOf(id);
        }
    }
    function everyoneLength() external view returns (uint256) { return everyone.length; }
}

contract EscrowModelInvariantTest is StdInvariant, Test {
    Escrow e;
    MockUSDC t;
    ModelHandler h;

    function setUp() public {
        t = new MockUSDC();
        e = new Escrow(t);
        h = new ModelHandler(e, t);
        targetContract(address(h));
        bytes4[] memory sel = new bytes4[](9);
        sel[0] = h.create.selector; sel[1] = h.act.selector; sel[2] = h.warp.selector;
        sel[3] = h.warpToBoundary.selector; sel[4] = h.donate.selector;
        sel[5] = h.step.selector; sel[6] = h.step.selector; sel[7] = h.step.selector; sel[8] = h.step.selector;
        targetSelector(FuzzSelector({addr: address(h), selectors: sel}));
    }

    function _openLiabilities() internal view returns (uint256 sum) {
        for (uint256 id = 1; id <= h.created(); id++) {
            (,,, uint256 amt,,,, Escrow.State st) = e.deals(id);
            if (st == Escrow.State.Funded || st == Escrow.State.Delivered || st == Escrow.State.Disputed) sum += amt;
        }
    }

    /// Solvency: escrow holds at least what open deals are owed; the surplus is exactly the donations.
    function invariant_solvencyAndNoLeak() public view {
        assertEq(t.balanceOf(address(e)), _openLiabilities() + h.donated());
    }

    /// Conservation: no token was created or destroyed anywhere.
    function invariant_conservation() public view {
        uint256 sum = t.balanceOf(address(e));
        for (uint256 i; i < h.everyoneLength(); i++) sum += t.balanceOf(h.everyone(i));
        assertEq(sum, h.minted());
        assertEq(t.totalSupply(), h.minted());
    }

    /// The contract and the reference model never disagree (authorization, timing, payouts, post-states).
    function invariant_matchesReferenceModel() public view {
        assertEq(h.violations(), 0, h.lastViolation());
    }

    /// Terminal states are frozen: fingerprint taken at first sight never changes.
    function invariant_terminalStatesFrozen() public view {
        for (uint256 id = 1; id <= h.created(); id++) {
            bytes32 f = h.frozenHash(id);
            if (f != bytes32(0)) assertEq(h.hashOf(id), f, "terminal deal mutated");
        }
    }

    /// Stronger: the contract's recorded state equals the model's independently tracked state for EVERY deal.
    function invariant_shadowStateMatches() public view {
        for (uint256 id = 1; id <= h.created(); id++) {
            (,,,,,,, Escrow.State st) = e.deals(id);
            assertEq(uint8(st), h.shadowState(id), "contract state diverged from model");
        }
    }

    /// Stronger: each deal pays out at most once, exactly its amount, and only when terminal.
    function invariant_perDealPayoutExactlyOnce() public view {
        for (uint256 id = 1; id <= h.created(); id++) {
            (,,, uint256 amt,,,, Escrow.State st) = e.deals(id);
            bool terminal = st == Escrow.State.Released || st == Escrow.State.Refunded || st == Escrow.State.Resolved;
            assertLe(h.settleCount(id), 1, "paid twice");
            if (terminal) { assertEq(h.paidBuyer(id) + h.paidSeller(id), amt, "terminal deal not paid exactly"); assertEq(h.settleCount(id), 1); }
            else { assertEq(h.paidBuyer(id) + h.paidSeller(id), 0, "open deal already paid"); }
        }
    }

    function invariant_idsSequential() public view {
        assertEq(e.nextId(), h.created() + 1);
    }

    /// Prints how often each function actually succeeded/reverted so coverage is evidence, not hope.
    function afterInvariant() public view {
        string[7] memory n = ["markDelivered", "release", "refundExpired", "claimAfterReview", "cancelBySeller", "dispute", "resolve"];
        for (uint256 i; i < 7; i++) console2.log(string.concat("COVERAGE ", n[i], " ok/revert:"), h.okCount(i), h.revertCount(i));
        console2.log("COVERAGE deals created:", h.created());
    }
}
