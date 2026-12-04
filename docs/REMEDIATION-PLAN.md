# Remediation plan — F-01 and R-1…R-5

Status: **plan only; no contract change has been made.** Baseline `81e37c6` (tag `verified-baseline-81e37c6`). Staging follows `DISPUTE-POLICY-COMPARISON.md` §6 (M1 first).
Method for every item: **test first** (write the failing test and extend `ModelHandler._model`), then change the contract, then add mutants, then re-run the full gate.

## Global gate (applies to every item; "done" means all of these)
1. `forge test` all green; **no existing test deleted or weakened** except `testDisputedFundsLockedForeverIfArbiterSilent`, which is *replaced* by its recoverable counterpart (F-01), and the two "documents the limit" tests R-1/R-2/R-3 which flip to assert the fix.
2. `ModelHandler._model` updated **before** the contract change; `invariant_matchesReferenceModel` fails against the old contract and passes against the new.
3. `scripts/mutation_check.py`: all pre-existing mutants still killed; ≥ 2 new mutants per new rule killed; the only survivor allowed is a justified equivalent mutant.
4. `forge coverage`: 100% lines/branches on `src/`.
5. Slither: no new Medium/High; Low findings reviewed.
6. Web: typecheck + build + all Playwright tests (Chrome; Firefox/WebKit if they pass in the matrix) green; new UI paths have browser tests.
7. Gas report regenerated; any function whose gas rose > 25% is justified in `RESULTS`.
8. `verify_all.sh` and `verify_clean_room.sh` pass; bundles rebuilt.
9. Docs updated (ARCHITECTURE, TOKEN-POLICY, THREAT-MODEL, SECURITY-FINDINGS status, LEARN lesson 16).
10. **Explicit approval from Miguel** before merging to the baseline branch.

---
## F-01 — Disputed funds lock forever (High)
**Change (M1):** per-deal `arbitrationWindow` (agreed, default 14 d, bounds 3–30 d); `arbitrationDeadline` written in `dispute()`; `resolve` only while `now < deadline`; new `settleExpiredDispute(id)` (anyone) at `now ≥ deadline` pays the agreed `fallbackBuyerBps`; mutual settlement (P5) available until terminal; pull-payment credits (P7).
**Regression/behaviour tests**
| Test | Asserts |
|---|---|
| `testDisputedFundsRecoverableAfterArbitrationWindow` (replaces the "locked forever" test) | after `window`, anyone settles; funds go per `fallbackBuyerBps`; buyer+seller credits sum == amount |
| `testResolveBoundaryExact` | `resolve` OK at `D-1`, reverts `WrongTime` at `D`; `settleExpiredDispute` the mirror |
| `testFuzzResolveXorExpiredSettle(uint32)` | at any time exactly one of the two is available (snapshot pattern) |
| `testFallbackBpsMatrix` (fuzz bps 0…10000, amounts incl. 1 wei) | `buyerShare + sellerShare == amount`; rounding to seller |
| `testMutualSettlementBeatsArbiterAndFallback` | accept at any time before terminal (incl. after `D` but before expiry call) ends the deal at the agreed split |
| `testProposalAmountMismatchReverts`, `testProposerCannotSelfAccept`, `testNewProposalOverwrites`, `testTerminalClearsProposal` | proposal semantics |
| `testAuthorityEnumeration` (P8) | selector allow-list; no function other than `withdraw` can move tokens out |
| model extension | `_model` knows `arbitrationDeadline`, `settleExpiredDispute`, proposal rules; ghost "no deal stays `Disputed` after `D` + 0 s without an available exit" |
**New invariants:** (a) *liveness*: for every `Disputed` deal with `now ≥ deadline`, `settleExpiredDispute` would succeed (simulate via `try`/snapshot in handler); (b) `balance == Σ open + Σ claimable + donations`; (c) `Σ claimable` only decreases via `withdraw`.
**New mutants:** window boundary `<`→`<=`; fallback bps ignored; rounding to buyer; `settleExpiredDispute` callable before `D`; accept without amount check; proposal not cleared on terminal; `withdraw` state-after-transfer.
**Acceptance criteria:** no reachable state in which a `Disputed` deal cannot reach a terminal state within `arbitrationWindow` plus one transaction by *someone*; funds conservation invariants unchanged; a Foundry-demonstrated scenario with a silent arbiter ends terminal; browser test shows the expiry button becoming available after a clock jump.

## R-1 — Fee-on-top token drains other deals (Low; unsupported-token class)
**Change:** (i) pull payments limit the blast radius; (ii) `withdraw` and any internal payout verify the **escrow's balance fell by exactly the credit** (and optionally the payee's rose by it) else revert `IncorrectPayout`; (iii) deploy-time allow-list.
**Tests:** flip `testFeeOnTopTokenDrainsOtherDeals` → `testFeeOnTopTokenWithdrawReverts` (withdraw reverts `IncorrectPayout`; other deals unaffected; solvency invariant holds); new fee-on-top token in the invariant campaign as a second `EscrowModelInvariantTest` variant.
**Acceptance:** with any mock token tested, settling deal X can never reduce the funds attributable to deal Y; balance-delta checks cost ≤ 5k gas per withdraw (measured).

## R-2 — Shrinking `balanceOf` panics instead of `IncorrectDeposit` (Low)
**Change:** `uint256 b = token.balanceOf(this); if (b < before || b - before != amount) revert IncorrectDeposit();` (same in the payout check).
**Tests:** `testShrinkingBalanceTokenRevertsAtomically` now expects `IncorrectDeposit.selector` (not Panic); UI error map already handles the name.
**Acceptance:** no `Panic` reachable through any token behaviour in the token matrix; mutant "drop underflow guard" killed.

## R-3 — `markDelivered`/`dispute` mid-deposit re-entry (Low; self-inflicted)
**Change (cheapest sufficient):** consent phase rejects any role address equal to the token or the escrow; and put `nonReentrant` on every state-changing external function (≈ +2.5–5k gas each, estimate) so nothing mutates deal state while a transfer is in flight.
**Tests:** flip `testSellerTokenCanMarkDeliveredDuringCreate` → (a) proposal naming the token as seller reverts `InvalidInput`; (b) even if constructed another way, a mid-`fund` `markDelivered` reverts `ReentrancyGuardReentrantCall`; hook-party tests extended to `acceptSettlement`/`proposeSettlement`/`withdraw`.
**Acceptance:** a call-graph review (Slither `--print` + manual) shows no external function mutating deal state is reachable during a token call; mutant "remove nonReentrant from X" is either killed or documented as equivalent for each X.

## R-4 — No buyer refund path after delivery (Medium; by design)
**Change:** cannot be removed without changing the trust model; reduce harm: (i) review period agreed per deal, default **7 d** (P2); (ii) buyer is shown a countdown and the consequence (UI banner + `Delivered` event already carries `reviewDeadline`); (iii) mutual settlement open throughout (P5); (iv) optional later: a buyer `requestRefund` that gives the seller N hours to accept before auto-dispute (needs your decision; not in M1).
**Tests:** `testNoRefundPathAfterDeliveryClaimPaysSellerInFull` stays (documents the property) with the period parametrised; boundary tests at `reviewPeriod-1/0`; UI e2e: countdown visible, dispute possible until the last second, "claim" appears after.
**Acceptance:** the residual risk is documented in the UI and docs in plain language; no test asserts a *stronger* guarantee than the contract gives.

## R-5 — Buyer alone appoints the arbiter (Medium; design)
**Change:** consent phase (P1): `propose` → seller `accept(paramsHash)` and arbiter `accept(paramsHash)` → buyer `fund`. Terms struct includes seller, arbiter, optional backup, windows, fallback bps, review period, amount, deadline, `termsHash`, token.
**Tests:** `testCannotFundWithoutSellerAcceptance`, `…WithoutArbiterAcceptance`, `testAcceptBindsToParamsHash` (changed params ⇒ accept reverts), `testProposalExpires`, `testOnlyNamedRoleCanAccept`, `testBuyerCannotAcceptForSeller`, `testFundsOnlyMovedAtFund` (no tokens move at propose/accept), model extension for the `Proposed` state; e2e: three-role flow, expiry, rejection.
**Acceptance:** no tokens can enter the escrow for a deal whose seller and arbiter have not each accepted the exact hash; arbiter ≠ buyer ≠ seller ≠ token ≠ escrow remains enforced; the seller can see, before accepting, every parameter that affects payout.

---
## Sequencing and effort (estimates)
| Step | Content | Effort |
|---|---|---|
| 0 | Your approval of `DISPUTE-POLICY-COMPARISON.md` + decisions in `DISPUTE-RECOVERY-DESIGN.md` §7 | you |
| 1 | Extend `_model`, write failing tests for P1/P3/P5/P6/P7/P9 | 1 working session |
| 2 | Implement on branch `dispute-m1` (never on baseline) | 1–2 sessions |
| 3 | Mutants, invariants, e2e, gas report, docs, LEARN lesson 16 rewrite | 1–2 sessions |
| 4 | Independent review round (LLM bundle + your Claude/ChatGPT reviews), fix, re-gate | 1 session |
| 5 | Your approval to merge | you |
Backup arbiter / EIP-712 (M2) only after M1 is reviewed.

## Explicit non-goals (this plan)
Arbiter fees/bonds; mainnet or testnet deployment; wallet-signature UI; upgradeability; any admin function.
