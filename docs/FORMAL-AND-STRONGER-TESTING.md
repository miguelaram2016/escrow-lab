# Stronger testing and formal verification — options assessed (2026-12-04)

All free and local. "Ran" means I executed it in this repo; "Not run" means assessed only.

| Technique | Status | Result / verdict |
|---|---|---|
| Foundry fuzzing, deep profile (`FOUNDRY_PROFILE=deep`) | **Ran** | 4 fuzz tests × **10,000** runs; 7 invariants × 1,000 runs × depth 300 = **300,000 calls each**; 55/55 pass, 0 violations (`reports/deep-soak.txt`; ~7 min) |
| Model-based invariants, strengthened | **Ran** | Added `invariant_shadowStateMatches` (every deal's state equals the model's independently tracked state) and `invariant_perDealPayoutExactlyOnce` (each deal pays at most once, exactly its amount, only when terminal). Total now 7 invariants |
| Mutation testing (contracts) | **Ran** on the final 55+ test suite | `reports/mutation-results.md` |
| **Halmos 0.3.3** (symbolic execution, a16z) | **Ran — works** | 6 properties proved for **all** argument values, e.g. `markDelivered` succeeds iff `t < deadline`; `refundExpired` iff `t ≥ deadline`; `dispute` xor `claimAfterReview` at every instant; `resolve` conserves value for every split ≤ amount and fails for every split > amount; `release` only for the buyer; a terminal deal accepts no call from any caller. Sanity: 2 of 3 deliberately broken contracts make a check **fail** (the third, "drop split bound", is behaviourally equivalent because the subtraction then panics and the call still reverts; the Foundry test catches it only because it asserts the error *name*). `reports/halmos.txt`, `scripts/verify_formal.sh` |
| solc SMTChecker (CHC) | **Tried — unusable here** | The Windows `solc` build has no Horn solver (z3/Eldarica) linked: "CHC analysis was not possible". Would need an external solver wired through the standard-JSON callback; not worth it for a 110-line contract given Halmos |
| Slither 0.11.6 | **Ran** | 0 Medium/High; 5 Low `timestamp` |
| Echidna / Medusa (coverage-guided fuzzers) | Not run | Would add a second, differently-biased fuzzer. Needs `crytic-compile`/`solc-select`, awkward on Windows. Value is moderate: Foundry invariants + a model already exercise 300k-call campaigns. Candidate for CI on Linux |
| Mythril / hevm / Kontrol | Not run | Overlap with Halmos for a contract this small; revisit when `settleExpiredDispute`/pull payments add arithmetic and loops |
| Certora Prover | **Excluded** | Cloud-hosted, paid beyond free tier; violates the no-paid-services constraint |
| TLA+/Alloy/Python model of the *new* dispute state machine | **Recommended before M1 code** | A 100-line explicit-state model of {Proposed, Funded, Delivered, Disputed, terminal} × {arbiter, backup, windows, proposals} can exhaustively check "no non-terminal state without an exit" in seconds, before any Solidity is written |

## What formal results do and do not mean
- Halmos proves each `check_*` property **for the symbolic inputs and setup in that test** (one funded deal, MockUSDC, fixed roles). It is not a proof of the whole contract, nor of arbitrary tokens, nor of interleavings of many deals (that stays with the invariant campaigns).
- Properties were chosen by the same author who wrote the contract tests. The mutation sanity check shows they are not vacuous, but they are not independent.
- **Gotchas recorded:** (1) Foundry ≥ 1.x rewrites `new X()` in tests into `vm.deployCode` ("dynamic test linking"), which Halmos cannot run — set `FOUNDRY_DYNAMIC_TEST_LINKING=false`; (2) a leaked `PYTHONPATH` crashes Halmos' console — run `python -I -m halmos` with it unset.

## Recommendations
1. Add Halmos properties for every new rule *when written* (windows, fallback conservation, proposal acceptance, pull-payment solvency).
2. Prototype the new state machine in an executable model first.
3. Add Echidna/Medusa as a Linux CI job if the contract grows past ~300 lines.
4. Keep the deep soak as a pre-merge gate, not a per-commit gate.
