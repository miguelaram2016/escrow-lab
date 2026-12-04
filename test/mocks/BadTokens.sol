// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Escrow} from "../../src/Escrow.sol";

/// Test-only tokens that model behaviours Escrow does NOT support, plus one it does (NoReturnToken).

/// Fee is charged on every transfer between non-zero addresses (deposit-side fee).
contract FeeOnTransferToken is ERC20 {
    constructor() ERC20("Fee", "FEE") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && value > 1) {
            super._update(from, address(0), 1); // burn 1 as fee
            super._update(from, to, value - 1);
        } else super._update(from, to, value);
    }
}

/// Fee only when the escrow pays out: deposits look fine, payouts are short.
contract OutgoingFeeToken is ERC20 {
    address public feeFrom;
    constructor() ERC20("OutFee", "OFEE") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function setFeeFrom(address a) external { feeFrom = a; }
    function _update(address from, address to, uint256 value) internal override {
        if (from == feeFrom && to != address(0) && value > 1) {
            super._update(from, address(0), 1);
            super._update(from, to, value - 1);
        } else super._update(from, to, value);
    }
}

/// USDC-style blacklist: any transfer touching a blocked address reverts.
contract BlacklistToken is ERC20 {
    mapping(address => bool) public blocked;
    constructor() ERC20("BL", "BL") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function setBlocked(address a, bool b) external { blocked[a] = b; }
    function _update(address from, address to, uint256 value) internal override {
        require(!blocked[from] && !blocked[to], "blocked");
        super._update(from, to, value);
    }
}

/// transfer() returns false instead of reverting for one recipient.
contract FalseReturnToken is ERC20 {
    address public badRecipient;
    constructor() ERC20("FR", "FR") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function setBad(address a) external { badRecipient = a; }
    function transfer(address to, uint256 v) public override returns (bool) {
        if (to == badRecipient) return false;
        return super.transfer(to, v);
    }
}

/// USDT-style: transfer/transferFrom/approve return nothing. SafeERC20 must accept this.
contract NoReturnToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external { allowance[msg.sender][s] = a; }
    function transfer(address to, uint256 a) external { balanceOf[msg.sender] -= a; balanceOf[to] += a; }
    function transferFrom(address f, address to, uint256 a) external {
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[to] += a;
    }
}

interface IHook { function onTokenReceived() external; }

/// ERC-777-style: tells a contract recipient it got tokens, AFTER balances moved.
contract HookToken is ERC20 {
    constructor() ERC20("Hook", "HOOK") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (to != address(0) && to.code.length > 0) {
            try IHook(to).onTokenReceived() {} catch {}
        }
    }
}

/// A contract that can act as buyer/seller/arbiter and, when armed, tries every
/// Escrow function from inside the token hook (a re-entrancy attempt as an authorised party).
contract Party is IHook {
    Escrow public escrow;
    uint256 public id;
    bool public armed;
    uint256 public attempts;
    uint256 public successes;

    function exec(address target, bytes calldata data) external returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call(data);
    }
    function arm(Escrow e, uint256 id_) external { escrow = e; id = id_; armed = true; }

    function onTokenReceived() external {
        if (!armed) return;
        armed = false; // one volley per arming
        bytes[8] memory calls = [
            abi.encodeCall(Escrow.markDelivered, (id)),
            abi.encodeCall(Escrow.release, (id)),
            abi.encodeCall(Escrow.refundExpired, (id)),
            abi.encodeCall(Escrow.claimAfterReview, (id)),
            abi.encodeCall(Escrow.cancelBySeller, (id)),
            abi.encodeCall(Escrow.dispute, (id)),
            abi.encodeCall(Escrow.resolve, (id, 0)),
            abi.encodeCall(Escrow.resolve, (id, 1))
        ];
        for (uint256 i; i < calls.length; i++) {
            attempts++;
            (bool ok,) = address(escrow).call(calls[i]);
            if (ok) successes++;
        }
    }
}

/// Debits the sender value+1 on transfers FROM `feeFrom` (fee on top): pooled escrow balance shrinks by more than it pays.
contract FeeOnTopToken is ERC20 {
    address public feeFrom;
    constructor() ERC20("Top", "TOP") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function setFeeFrom(address a) external { feeFrom = a; }
    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from == feeFrom && from != address(0) && to != address(0)) super._update(from, address(0), 1);
    }
}

/// balanceOf reports a SMALLER number after a pull (hostile / rebasing-down token).
contract ShrinkingBalanceToken is ERC20 {
    uint256 public penalty;
    constructor() ERC20("Shrink", "SHR") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function balanceOf(address a) public view override returns (uint256) { uint256 b = super.balanceOf(a); return b > penalty ? b - penalty : 0; }
    function _update(address f, address t, uint256 v) internal override {
        super._update(f, t, v);
        if (f != address(0) && t != address(0)) penalty = v + 1; // after any transfer, every balance reads lower
    }
}

/// Is itself the seller and calls markDelivered from inside transferFrom (re-entry into an unguarded entry point).
contract SellerToken is ERC20 {
    address public escrow;
    bool public ok;
    constructor() ERC20("SellerTok", "STK") {}
    function mint(address to, uint256 a) external { _mint(to, a); }
    function setEscrow(address e) external { escrow = e; }
    function _update(address f, address t, uint256 v) internal override {
        super._update(f, t, v);
        if (escrow != address(0) && t == escrow && !ok) {
            ok = true;
            (bool s,) = escrow.call(abi.encodeWithSignature("markDelivered(uint256)", 1));
            ok = s;
        }
    }
}
