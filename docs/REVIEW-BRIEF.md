# Review brief — Escrow Lab v0.2

You are reviewing a **small educational Solidity escrow** (about 110 lines) plus its tests and a Next.js front end. It is local-only, uses fake money, and has **not** been audited. Please act as a skeptical independent reviewer. Do not assume the author's claims are true; the evidence files let you check them.

## What it is
- `src/Escrow.sol`: single-token escrow. States: None → Funded → Delivered → {Released | Disputed → Resolved}; Funded/Delivered → Refunded. Roles: buyer, seller, arbiter (trusted for disputes only). Pull from buyer on `create`, push payouts in `_settle`.
- `src/MockUSDC.sol`: open-mint 6-decimals test token.
- `test/`: unit, hardening, hostile-token mocks, a **reference-model invariant harness**.
- `web/`: viem + Next.js UI that simulates each action against the next block before enabling it; `web/e2e/` Playwright tests.

## Please attack these first
1. **Fund safety:** can any caller, token behaviour, or call ordering extract more than a deal's `amount`, double-settle, or move funds from a deal they are not entitled to? (`_settle` L103-109, `create` L37-46)
2. **Liveness:** besides the known arbiter-silence lock (F-01) and blacklisted payee freeze (F-02), is there another way for funds to be stuck?
3. **Boundary logic:** are `markDelivered/refundExpired` and `dispute/claimAfterReview` truly mutually exclusive at every timestamp? Any case where neither or both apply?
4. **Is the reference model in `test/EscrowInvariant.t.sol` (`_model`) independent of the contract, or does it copy a bug? Which behaviours does it fail to cover?**
5. **Mutation survivors / weak tests:** which mutants would survive that `scripts/mutation_check.py` does not try?
6. **Frontend:** can the UI enable an action that fails, hide a failure, show another deal's data, or be driven to a wrong-chain/real-chain write? (`web/app/page.tsx`, `web/lib/chain.ts`)
7. **Docs honesty:** list any claim in `RESULTS-v0.2.md`, `docs/SECURITY-FINDINGS.md`, `ARCHITECTURE.md` or `LEARN.md` that the evidence does not support.

## Known and *intentionally unfixed* (do not report as new)
F-01 (arbiter silence ⇒ permanent lock), F-02 (push payments), F-03 (arbiter discretion), F-04 (self-attested delivery), F-05..F-10 as written in `docs/SECURITY-FINDINGS.md`. A dispute-recovery design is proposed in `docs/DISPUTE-RECOVERY-DESIGN.md` and is **not implemented** pending the owner's approval. You *may* critique that design.

## Evidence index (all produced locally; see `reports/`)
| File | Content |
|---|---|
| `reports/verify-all-summary.txt` | PASS/FAIL per stage |
| `reports/forge-test.txt` | 51 Foundry tests incl. invariants |
| `reports/coverage.txt` | line/branch coverage |
| `reports/gas-report.txt` | gas by function |
| `reports/slither.txt`, `reports/slither.json` | static analysis |
| `reports/mutation-results.md` | 20 mutants, 19 killed |
| `reports/e2e.txt` | 20 browser tests |
| `reports/npm-audit*.txt` | dependency audit (0 vulnerabilities) |
| `workflow-results.log`, `foundry-results.log` | v0.1 baseline evidence |

## Reproducing (optional)
Needs Foundry 1.10.1, Node 22+, Git. `bash scripts/install-deps.sh && forge test` then `bash scripts/verify_all.sh`. See `docs/DEVELOPMENT.md`. Nothing requires network services other than package/library downloads, and nothing uses real keys.

## Suggested prompt
> Review the attached Escrow Lab bundle. Work from `REVIEW-BRIEF.md`. Report: (a) a severity-ranked list of concrete new findings with file/line, exploit scenario and a failing test idea; (b) claims in the docs not supported by evidence; (c) gaps in the tests or mutation set; (d) your critique of the dispute-recovery proposal. Say explicitly what you did not check and which of your points are certain vs speculative.
