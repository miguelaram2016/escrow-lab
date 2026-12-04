# Security findings register — Escrow Lab v0.2 (phase 2B)

**This is not an audit.** It is a structured self-review plus automated tooling plus test/mutation evidence, produced by the same agent that wrote many of the tests. Treat "no finding" as "not found by these methods".

## Provenance legend
| Tag | Meaning | Strength |
|---|---|---|
| **[A]** | Automated: Slither 0.11.6 (102 detectors) and the Solidity compiler/Foundry linter | Mechanical; high false-positive rate for design issues, blind to logic |
| **[S]** | Self-review by Ultron (function-by-function, `docs/THREAT-MODEL.md`) | Same author as the tests: shared blind spots |
| **[T]** | Demonstrated by a test in this repo (named) | Reproducible |
| **[I]** | Independent review by a separate LLM subagent (MiniMax-M3.1-Flash). **Not a human auditor.** | Fresh eyes, but another language model |

Independent review status: **see "Independent review" at the end.** A first attempt in phase 2A failed on a provider quota error (HTTP 429); a second attempt in this phase was dispatched within existing limits.

## Severity scale
Rated as if the contract held **real value** (that is the standard a commercial version must meet). "Lab impact" is the consequence in the current local, fake-money lab.

| Sev | Meaning |
|---|---|
| High | Permanent loss/lock of user funds or theft, reachable without exceptional trust |
| Medium | Loss/freeze under a plausible condition, or a design trust assumption that undermines the escrow promise |
| Low | Limited, conditional or griefing impact; or a documented limitation |
| Info | Observation, hardening, or by-design behaviour |

## Summary (severity-ranked)
| ID | Sev | Title | Source | Status |
|---|---|---|---|---|
| F-01 | **High** | Disputed funds locked forever if the arbiter is unavailable | S, T | **Open — design proposed, awaiting approval** |
| F-02 | Medium | One reverting/blacklisted payee freezes a whole settlement (push payments) | S, T | Open — fix proposed (pull payments) |
| F-03 | Medium | Arbiter has total discretion, no stake, no deadline; collusion/bribery unconstrained | S | Open — inherent to design; mitigations in proposal |
| F-04 | Medium | Delivery is self-attested; buyer must actively watch a fixed review window | S | Accepted (by design); documented |
| F-05 | Low | Payout-side fee/rebasing tokens silently short the recipient | S, T | Mitigated by policy (`TOKEN-POLICY.md`); not detectable on-chain |
| F-06 | Low | Unsolicited token transfers are stranded forever (no sweep) | S, T | Accepted; by design (no admin) |
| F-07 | Low | `block.timestamp` comparisons (5 Slither Low) | A | Accepted: day-scale deadlines, exclusive boundaries |
| F-08 | Low | Free `dispute()` enables delay griefing; seller can dispute own delivery | S, T | Open — proposal includes arbitration window |
| F-09 | Low | Buyer funds locked until the delivery deadline (≤365 days) if seller is inactive and won't cancel | S | Open — mutual-settlement variant C1 would help |
| F-10 | Low | Constructor only checks that the token address has code | S | Open (deploy-time risk); cheap to harden later |
| F-11 | Low | Local demo uses public Anvil keys; any non-loopback RPC would be catastrophic | S | **Mitigated:** UI and `deploy.sh` refuse non-loopback RPCs and wrong chain |
| F-12 | Info | `nonReentrant` on `release` is redundant given state-before-transfer (equivalent mutant) | T | Keep: defence in depth |
| F-13 | Info | All deal data (incl. `termsHash`) is public; low-entropy terms are guessable | S | Documented |
| R-1 | Low | Fee-on-top payout token lets settling one deal drain another's funds | I, T | Mitigated by token policy; documented |
| R-2 | Low | Shrinking `balanceOf` makes the deposit check `Panic(0x11)` instead of `IncorrectDeposit` (still atomic) | I, T | Open; one-line hardening |
| R-3 | Low | `markDelivered`/`dispute` unguarded; a token named as seller can mark a deal delivered mid-deposit | I, T | Open; self-inflicted by the buyer; add `nonReentrant` or reorder `create` |
| R-4 | Medium | After `markDelivered` the buyer has no refund path of their own (sharpens F-04/F-09) | I, T | Documented; closed only by a design change |
| R-5 | Medium | Buyer alone appoints the arbiter; seller never consents (sharpens F-03) | I | Open; folded into design questions |
| F-14 | Info | Conservation/solvency/terminal-immutability/authorization hold under 32k random calls/run + 19/20 mutants killed | T | Positive evidence |
| FE-1…FE-7 | Medium→Low | Frontend reliability (stale/race/duplicate/network/reload) | S, T | **Fixed** in v0.2 with browser tests |
| D-1…D-4 | High (npm) / low exposure | 4 npm advisory entries | A | **Fixed**; 0 remaining |

---
## Contract findings

### F-01 — Disputed funds locked forever if the arbiter is unavailable  *(High)*
- **Where:** `resolve` L95-101 is the only exit from `Disputed`; no timeout exists.
- **Scenario:** Buyer or seller opens a dispute (free, F-08). The arbiter loses the key, disappears, or simply never acts. Nobody — not buyer, seller, nor any third party — can move the funds, ever. If the arbiter is a *party's friend or bribed*, that party can also wait out the other.
- **Evidence [T]:** `testDisputedFundsLockedForeverIfArbiterSilent` warps 3,650 days, tries every function from five actors, confirms state is still `Disputed` with the full balance held, and that only the arbiter returning unlocks it. Mutation "claim also from Disputed" and "cancelBySeller allow Disputed" are caught by it.
- **Lab impact:** none with fake money. **Real-value impact:** total loss of access to the deal amount.
- **Recommendation:** `docs/DISPUTE-RECOVERY-DESIGN.md` options A + C1. **Not implemented** pending approval, as instructed.

### F-02 — One payee that cannot receive freezes the whole settlement  *(Medium)*
- **Where:** `_settle` L103-109 pushes up to two transfers in one transaction.
- **Scenario:** A token with a blacklist/pause (USDC-style) blocks the seller. `release`, `claimAfterReview` and `resolve` revert atomically; funds stay held and the deal stays non-terminal until the address is unblocked. A blocked *buyer* prevents any refund or any arbiter split giving the buyer a non-zero share — the arbiter must pick `0` for the buyer, i.e. the block can force an outcome.
- **Evidence [T]:** `testBlacklistedSellerFreezesReleaseUntilUnblocked`, `testBlacklistedBuyerBlocksRefundButArbiterCanPaySellerOnly`, `testFalseReturningTokenRevertsSettlementAtomically` (state and balances unchanged after the failed settlement).
- **Positive:** failure is atomic — no partial payout, no state corruption.
- **Recommendation:** pull payments (credit then `withdraw`) — design doc §4. Until then: do not use blacklisting/pausable tokens.

### F-03 — Arbiter power is unbounded and unincentivised  *(Medium, by design)*
- **Where:** `resolve` accepts any `buyerAmount ∈ [0, amount]`.
- **Scenario:** A buyer who is also the arbiter (two addresses, one person — the contract cannot tell) refunds 100% after taking delivery. Same for seller+arbiter. The contract only forbids the arbiter paying *itself* (**[T]** `testFuzzResolveConservesFunds` asserts the arbiter's balance stays 0).
- **Recommendation:** make the trust explicit in the UI (done: arbiter shown) and, for commercial use, multi-party or bonded arbitration; fallback policy in the proposal reduces what silence can win.

### F-04 — Self-attested delivery and a fixed review window  *(Medium, by design)*
- `markDelivered` is a claim by the seller; the buyer has exactly 2 days (`REVIEW_PERIOD`, pinned by **[T]** `testReviewPeriodIsExactlyTwoDays`) to dispute or `claimAfterReview` pays the seller. A buyer who does not watch the chain loses by default. UI shows the review deadline; there is no notification system.

### F-05 — Payout-side fee tokens short the recipient silently  *(Low)*
- **[T]** `testOutgoingFeeTokenShortsRecipient`: deposit passes the exact-delta check, seller receives `amount − 1`. Escrow's ledger stays internally consistent (balance 0), so invariants cannot detect it. Policy, not code, prevents it.

### F-06 — Stranded donations  *(Low)*
- **[T]** `testDonationBeforeCreateDoesNotBreakDeposit`, `testDonationCannotChangePayouts`, and the invariant that `balance == liabilities + donations`. Surplus is unrecoverable (no admin). The exact-delta deposit check is *robust* to donations (a naïve `balanceOf == amount` check would not be).

### F-07 — Timestamp dependence  *(Low, [A])*
- Slither: 5 × `timestamp` (Low/Medium-confidence) on `create`, `markDelivered`, `refundExpired`, `claimAfterReview`, `dispute`. Compiler lints add `unsafe-typecast` (`uint64(block.timestamp + 2 days)`, safe for ~584 billion years) and `incorrect-strict-equality` on the deposit-delta check (intentional: exact equality *is* the rule).
- Assessment: validators can shift a timestamp by seconds; deadlines are days. Boundary semantics are strict and exclusive, proven by exact-second tests and fuzzing.

### F-08 — Free disputes  *(Low)*
- **[T]** `testSellerCanDisputeOwnDeliveryAndBuyerCannotRelease`. Either party can force the arbiter into the loop at the cost of gas, and a seller can pre-empt the buyer's `release`. Pairs with F-01 (a dispute that nobody resolves).

### F-09 — Buyer capital locked until the delivery deadline  *(Low)*
- There is no buyer-side early exit. With a silent seller and a 365-day deadline, funds sit for a year. Mutual cancellation (design C1, extended to `Funded`) would fix it.

### F-10 — Token sanity check is minimal  *(Low)*
- Constructor requires `code.length != 0` only. Mitigation is operational (deploy script). A staticcall to `totalSupply()`/`decimals()` would catch most non-tokens.

### F-11 — Public test keys  *(Low)*
- Anvil accounts #0-#2 are public. **Mitigations added:** `deploy.sh` and the UI refuse non-loopback RPCs; UI fails closed on wrong chain id; README/DEVELOPMENT warn. The browser can still be pointed at a hostile *local* process; keep the lab isolated.

### Informational
- **F-12 [T]** Mutation "remove `nonReentrant` from `release`" survives — correct, because `_settle` writes state before transferring so re-entry already fails `WrongState` (four hostile-hook tests prove no re-entrant call succeeds). The guard stays as a second wall.
- **F-13** `deals(id)` and events expose everything. `termsHash` is not a secret: a guessable sentence can be confirmed by hashing candidates.
- **F-14** Positive evidence. `forge coverage`: `Escrow.sol` 100% lines / statements / branches / functions. Model-based invariants (256 runs × 128 depth ≈ 32,768 calls per invariant) found no disagreement between the contract and the independent reference model; 19 of 20 hand-made mutants are killed (`reports/mutation-results.md`).

### Checked and found absent (by inspection + Slither, [S][A])
In `src/` (verified by grep): no `delegatecall`, `selfdestruct`, `tx.origin`, `ecrecover`/signatures, owner/admin, upgradeability, fee, pause, loops, inline assembly, `payable`, or `receive`/`fallback`. Slither's reentrancy, uninitialised-state, arbitrary-send, and unchecked-transfer detectors report nothing.

---
## Independent-review follow-ups (R-1…R-5) [I]
Source: one read-only MiniMax-M3.1-Flash subagent (LLM, not a human), delivered after ~92 minutes, static reading only. I **re-checked each claim myself** and wrote a test wherever it could be reproduced. Verdicts:
| ID | Reviewer claim | My verdict | Test |
|---|---|---|---|
| R-1 (their F4) | Fee-**on-top** token (debits `value+fee`) lets deal A's settlement leave the pool short for deal B | **Confirmed**: pool 1 short, B's settlement reverts. Unsupported-token class (TOKEN-POLICY); my earlier mock only modelled a fee taken out of the amount | `testFeeOnTopTokenDrainsOtherDeals` |
| R-2 (their F5) | Delta check underflows to Panic(0x11) if balance shrinks | **Confirmed**; atomic, funds safe, wrong error class | `testShrinkingBalanceTokenRevertsAtomically` |
| R-3 (their F2) | Unguarded `markDelivered`/`dispute` reachable mid-`create` | **Confirmed, but narrower than claimed**: msg.sender must be the seller, so the *token itself* must be named as seller by the buyer. Not exploitable against a third party | `testSellerTokenCanMarkDeliveredDuringCreate` |
| R-4 (their F1) | After delivery the buyer has no refund path; silence pays seller | **Confirmed**, by design. The "front-run in the same block as `create`" part is not possible: the seller cannot act before the deal exists | `testNoRefundPathAfterDeliveryClaimPaysSellerInFull` |
| R-5 (their F3) | Buyer picks the arbiter unilaterally | **Valid design point**: the seller sees the arbiter on-chain before working but cannot veto it | none (policy; see design doc) |
| their F6 | Seller can dispute own delivery | Already F-08, tested | `testSellerCanDisputeOwnDeliveryAndBuyerCannotRelease` |
| their F7 | Timestamps | No finding; agrees with F-07 | none |
| doc claims | ARCHITECTURE rebuild-vs-restart, `nonReentrant` overstatement, missing buyer-exit asymmetry, README wording, stale RESULTS.md, **dangling "F-19"** | **All true; fixed** (F-19 should have been F-10) | none |
The reviewer did not check: reference-model independence, mutation coverage beyond the 20, e2e fidelity, npm claims, or whether reports matched the tree (it changed during their read).

## Frontend findings (all fixed in v0.2, each backed by a browser test)
| ID | Sev | Problem in v0.1 UI | Fix | Test |
|---|---|---|---|---|
| FE-1 | Medium | Out-of-order async refreshes could show deal A's data under deal B (and role switches could show the wrong account's state) | Sequence guard + view keyed to (role, id) | `out-of-order replies…` (mutation-verified: fails with both guards removed) |
| FE-2 | Medium | A confirmed-then-failed refresh looked like a failed transaction → duplicate retries | Separate tx tracking from refresh; explicit `pending/confirmed/reverted/unknown` | `reload while … pending…`, `wallet rejection…` |
| FE-3 | Medium | Double-click could double-submit | Synchronous lock + disabled buttons; one allowance reused | `double-clicking…` ×2 (mutation-verified when both layers removed) |
| FE-4 | Medium | Reload during a pending tx lost it | Hash persisted before waiting; resumed on load; own receipt polling | `reload while a transaction is pending…` |
| FE-5 | Low | Wrong network / RPC down: cryptic errors | Fail-closed banner, actions locked, auto-recover | `RPC outage…`, `wrong network…` |
| FE-6 | Low | Stale buttons could send doomed transactions | Pre-send re-simulation (`Not sent: Wrong state`); reverted receipts reported as reverted | `stale UI…` ×2 (pre-send simulation mutation-verified) |
| FE-7 | Low | Buttons for wrong role looked enabled; deadline-transition buttons lagged the chain clock | Simulate every action against the *pending* block with the role's account; show the contract's reason | `actions are disabled…`, Lab 3, Lab 5 |

Residual frontend risk: the UI is still a trusting client of whatever node answers on loopback (there is no signature/wallet model), and browser tests were run in Chrome only.

## Dependency findings
See `docs/DEPENDENCY-AUDIT.md`: 4 entries (postcss ×4 advisories via Next, ws via viem) → **0 remaining** after `viem 2.58.10` and a `postcss 8.5.34` override; runtime reachability analysed; `npm audit fix --force` not used.

## What was not examined
Formal verification; symbolic execution (Mythril/Halmos/Certora); multi-block MEV/reorg analysis; gas-limit griefing under adversarial tokens that burn all gas; Solidity compiler bugs for 0.8.30; OpenZeppelin v5.4.0 internals beyond tests; legal/compliance; operational key management.
