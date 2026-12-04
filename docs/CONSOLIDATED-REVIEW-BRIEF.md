# Consolidated review brief — Escrow Lab (verified baseline `81e37c6` + design phase)

You are an independent reviewer (ChatGPT, Claude, or another model). This package contains **everything needed to review the contracts and the proposed dispute-policy changes**: all Solidity source and tests, the threat model, the findings register, the raw independent-review output with dispositions, the dispute design, a comparison against the owner's preferred policies, and a remediation plan with acceptance criteria. Nothing here uses real funds; it is a local learning project. **No dispute-policy code has been written** — `src/` is identical to the verified baseline.

## Reading order
1. `docs/SECURITY-FINDINGS.md` — severity-ranked register (F-01…F-14, R-1…R-5, FE-*, D-*)
2. `docs/THREAT-MODEL.md`, `docs/TOKEN-POLICY.md`
3. `src/Escrow.sol`, `src/MockUSDC.sol` (110 + 10 lines)
4. `test/*.sol`, `test/mocks/BadTokens.sol`, `test/formal/EscrowSymbolic.t.sol` (+ `reports/mutation-results.md`, `reports/halmos.txt`, `reports/forge-test.txt`)
5. `docs/INDEPENDENT-REVIEW-RAW.md` — an earlier LLM review and how each claim was verified
6. `docs/DISPUTE-RECOVERY-DESIGN.md` — options A–D, recommended answers to 13 decisions
7. `docs/DISPUTE-POLICY-COMPARISON.md` — existing proposal vs nine preferred policies (P1–P9)
8. `docs/REMEDIATION-PLAN.md` — per-finding tests and acceptance criteria

## What I want from you (please answer each section separately)
**A. Contract review (baseline).** New concrete findings with file:line, exploit scenario, severity, and a test idea. Say which are certain vs speculative. Check specifically: boundary exclusivity of the deadline pairs; `_settle` ordering; whether the reference model in `test/EscrowInvariant.t.sol` could share a bug with the contract; mutants `scripts/mutation_check.py` does *not* try.
**B. Dispute policy critique.** For each of P1–P9 in `DISPUTE-POLICY-COMPARISON.md`: agree/disagree with the verdict, and name any attack, incentive failure or complexity cost I missed. Pay particular attention to: (i) on-chain consent vs EIP-712; (ii) whether the fallback can be gamed by whichever party benefits from arbiter silence; (iii) whether mutual settlement open "throughout" creates races or griefing; (iv) pull-payment accounting invariants and `withdraw` delta checks; (v) whether forbidding seller-initiated disputes is wise; (vi) gas/LOC estimates that look wrong (they are unmeasured estimates).
**C. Remediation plan.** Are the acceptance criteria sufficient to prove each of F-01, R-1…R-5 is closed? What regression test is missing?
**D. Honesty check.** List any claim in the docs that the evidence does not support.
**E. Questions I should be asking** that this package does not answer.

## Constraints you should respect
Local-only learning project; no mainnet advice needed; don't propose admin keys or upgradeability (explicitly out of scope); the arbiter is unpaid in M1 by decision.

## Prompt you can paste
> Review the attached Escrow Lab consolidated package. Follow `CONSOLIDATED-REVIEW-BRIEF.md`, answering sections A–E separately. Be skeptical: do not assume the author's claims are true; cite file and line. Mark each point certain/likely/speculative, and say what you did not check.
