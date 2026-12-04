"""Hand-rolled mutation check: break Escrow.sol one way at a time and confirm the suite notices.

Usage (from repo root, forge on PATH or tools/foundry):  python scripts/mutation_check.py
Always restores src/Escrow.sol (even on Ctrl-C). Writes reports/mutation-results.md.
A SURVIVING mutant = a gap in the tests (or an equivalent mutant: read it before deciding).
"""
import pathlib, re, shutil, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src" / "Escrow.sol"
FORGE = str(ROOT / "tools" / "foundry" / "forge.exe") if (ROOT / "tools" / "foundry" / "forge.exe").exists() else "forge"

# (name, old, new) — each `old` must occur exactly once.
MUTANTS = [
    ("deliver boundary >= -> >", "if (block.timestamp >= d.deliveryDeadline) revert WrongTime();", "if (block.timestamp > d.deliveryDeadline) revert WrongTime();"),
    ("refund boundary < -> <=", "if (block.timestamp < d.deliveryDeadline) revert WrongTime();", "if (block.timestamp <= d.deliveryDeadline) revert WrongTime();"),
    ("claim boundary < -> <=", "if (block.timestamp < d.reviewDeadline) revert WrongTime();", "if (block.timestamp <= d.reviewDeadline) revert WrongTime();"),
    ("dispute boundary >= -> >", "if (block.timestamp >= d.reviewDeadline) revert WrongTime();", "if (block.timestamp > d.reviewDeadline) revert WrongTime();"),
    ("release: drop buyer check", "if (msg.sender != d.buyer) revert Unauthorized();\n        _settle(id, d, State.Released, 0);", "_settle(id, d, State.Released, 0);"),
    ("resolve: drop arbiter check", "if (msg.sender != d.arbiter) revert Unauthorized();", ""),
    ("resolve: drop split bound", "if (buyerAmount > d.amount) revert InvalidInput();", ""),
    ("markDelivered: drop seller check", "if (msg.sender != d.seller) revert Unauthorized();\n        if (block.timestamp >= d.deliveryDeadline)", "if (block.timestamp >= d.deliveryDeadline)"),
    ("cancelBySeller: allow Disputed", "if (d.state != State.Funded && d.state != State.Delivered) revert WrongState();", "if (d.state != State.Funded && d.state != State.Delivered && d.state != State.Disputed) revert WrongState();"),
    ("refundExpired pays seller", "_settle(id, d, State.Refunded, d.amount);\n    }\n\n    function claimAfterReview", "_settle(id, d, State.Refunded, 0);\n    }\n\n    function claimAfterReview"),
    ("create: drop deposit-delta check", "if (token.balanceOf(address(this)) - beforeBalance != amount) revert IncorrectDeposit();", ""),
    ("settle: pay seller full amount", "uint256 sellerAmount = d.amount - buyerAmount;", "uint256 sellerAmount = d.amount;"),
    ("settle: state written after transfers + guards off", "d.state = state;\n        if (buyerAmount != 0)", "if (buyerAmount != 0)"),
    ("dispute: allow arbiter", "if (msg.sender != d.buyer && msg.sender != d.seller) revert Unauthorized();", "if (msg.sender != d.buyer && msg.sender != d.seller && msg.sender != d.arbiter) revert Unauthorized();"),
    ("create: allow zero terms hash", " || termsHash == bytes32(0)", ""),
    ("create: allow seller == buyer", "seller == msg.sender || ", ""),
    ("claim: also from Disputed", "if (d.state != State.Delivered) revert WrongState();\n        if (block.timestamp < d.reviewDeadline)", "if (d.state != State.Delivered && d.state != State.Disputed) revert WrongState();\n        if (block.timestamp < d.reviewDeadline)"),
    ("review period 2d -> 1d", "REVIEW_PERIOD = 2 days", "REVIEW_PERIOD = 1 days"),
    ("max deadline 365d -> 3650d", "block.timestamp + 365 days", "block.timestamp + 3650 days"),
    # Expected survivor: defense-in-depth. _settle writes state before transferring, so a re-entrant release()
    # already reverts with WrongState; the guard adds a second, independent barrier.
    ("remove nonReentrant from release (equivalent mutant)", "function release(uint256 id) external nonReentrant", "function release(uint256 id) external"),
]


def run_suite():
    r = subprocess.run([FORGE, "test", "--match-contract", "EscrowHardeningTest|EscrowModelInvariantTest|EscrowTest|EscrowSecurityTest|EscrowInvariantTest"],
                       cwd=ROOT, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def main():
    original = SRC.read_text(encoding="utf-8")
    backup = SRC.with_suffix(".sol.orig")
    shutil.copy(SRC, backup)
    rows, survived = [], []
    try:
        for name, old, new in MUTANTS:
            n = original.count(old)
            if n != 1:
                rows.append((name, f"SKIPPED (pattern matched {n}x)", "")); continue
            mutated = original.replace(old, new)
            if name.startswith("settle: state written after"):
                mutated = mutated.replace("emit Settled(id, state, buyerAmount, sellerAmount);", "d.state = state;\n        emit Settled(id, state, buyerAmount, sellerAmount);").replace("function release(uint256 id) external nonReentrant", "function release(uint256 id) external").replace("function resolve(uint256 id, uint256 buyerAmount) external nonReentrant", "function resolve(uint256 id, uint256 buyerAmount) external").replace("function claimAfterReview(uint256 id) external nonReentrant", "function claimAfterReview(uint256 id) external").replace("function cancelBySeller(uint256 id) external nonReentrant", "function cancelBySeller(uint256 id) external").replace("function refundExpired(uint256 id) external nonReentrant", "function refundExpired(uint256 id) external")
            SRC.write_text(mutated, encoding="utf-8")
            code, out = run_suite()
            if code == 0:
                rows.append((name, "SURVIVED", "")); survived.append(name)
            else:
                failing = sorted({re.search(r"\]\s+(\w+)", l).group(1) for l in out.splitlines() if l.startswith("[FAIL") and re.search(r"\]\s+(\w+)", l)})
                if not failing and "Compiler run failed" in out:
                    rows.append((name, "COMPILE ERROR (invalid mutant)", ""))
                else:
                    rows.append((name, "KILLED", ", ".join(failing[:4]) or "invariant"))
            print(rows[-1], flush=True)
    finally:
        shutil.copy(backup, SRC); backup.unlink()
    lines = ["# Mutation check results", "", f"{len(MUTANTS)} hand-written mutants; killed = at least one test failed.", "", "| Mutant | Result | Caught by |", "|---|---|---|"]
    lines += [f"| {a} | {b} | {c} |" for a, b, c in rows]
    killed = sum(1 for r in rows if r[1] == "KILLED")
    lines += ["", f"**Killed {killed} / {len(rows)}.** Surviving: {', '.join(survived) or 'none'}."]
    (ROOT / "reports").mkdir(exist_ok=True)
    (ROOT / "reports" / "mutation-results.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
