# Dispute recovery — design proposal (NOT IMPLEMENTED, awaiting approval)

Status: **proposal only.** Nothing in `src/` changes dispute settlement until Miguel approves a design.
Scope: educational local lab; "commercial" notes are design pressure, not a claim of readiness.

## 1. The problem, precisely

Today (`Escrow.sol`, v0.1 baseline `9e84ff4`):

| Fact | Where | Consequence |
|---|---|---|
| `Disputed` has exactly one exit: `resolve()` by `d.arbiter` | `resolve`, L95-101 | Arbiter silent / lost key / unwilling ⇒ funds locked **forever** (finding F-01) |
| Arbiter picks any split `0..amount`, no stake, no fee, no deadline | `resolve` | Zero incentive to act; total discretion; buyer+arbiter or seller+arbiter collusion steals everything (F-03) |
| Either party can open a dispute for free | `dispute` | Cheap griefing: delay the counterparty indefinitely if arbiter is slow |
| Payouts are pushes to both parties | `_settle` | A token-blacklisted party freezes the other's payout (F-02); orthogonal but touches settlement, so it is in this proposal's scope |

Design goals, in priority order: (1) **no indefinite lock** of funds; (2) no new way for one party to steal unilaterally; (3) keep the contract small enough to learn from; (4) every new path testable with the existing model-based invariant harness.

## 2. Options compared

### A. Time-limited primary arbitration + pre-agreed fallback
At `dispute()` record `arbitrationDeadline = now + arbitrationWindow`. Arbiter may `resolve` strictly before it. At/after it, **anyone** may call `settleExpiredDispute(id)`, which pays the split fixed at creation (`fallbackBuyerBps`).
- Liveness: guaranteed after `arbitrationWindow`. Trust: unchanged for the active arbiter; the fallback is known at signing time.
- Cost: +2 fields/deal (can pack into existing slots), +1 function (~15 lines), +1 error/event.
- **Incentive warning:** the fallback is a *threat point*. If fallback = 100% buyer, a buyer who disputes gains by making the arbiter fail to act (bribe, DoS, wait). If fallback = 50/50, the cheater only gains up to half; if both parties dislike 50/50 they have reason to settle (see C). The fallback must be a symmetric-ish default or one chosen jointly by buyer and seller at creation (the buyer proposes it, the seller sees it on-chain before doing any work).
- Exact-boundary rule (mirrors the existing style): `resolve` at `t < D`, `settleExpiredDispute` at `t >= D` — mutually exclusive, no ordering race.

### B. Pre-designated backup arbiter
A 4th address `backupArbiter`. Timeline: primary `[dispute, T1)`, backup `[T1, T2)`, fallback at `T2`.
- Tolerates one disappearance with a *judged* (not default) outcome.
- Cost: another trusted party per deal, more inputs to validate (distinct from buyer/seller/arbiter), more tests, 4-way collusion matrix. For a lab with 3 disposable accounts it also makes the UI/ops harder.
- Verdict: **defer.** Marginal over A+C for a lab; revisit if commercial pilots show arbiters really do disappear.

### C. Mutually agreed settlement
Two sub-variants:

**C1. On-chain propose/accept (recommended).** While `Delivered` or `Disputed`, buyer or seller calls `proposeSettlement(id, buyerAmount)`. The *other* party calls `acceptSettlement(id, buyerAmount)`; the argument must equal the stored proposal (prevents "swap the proposal under the accept" front-running). A new proposal overwrites the old one; either party may withdraw theirs. No signatures ⇒ no replay surface, no malleability, no contract-wallet (ERC-1271) edge cases, and easy to teach (msg.sender is the authentication).

**C2. EIP-712 signed settlement.** Both parties sign `Settlement(id, buyerAmount, nonce, deadline)` off-chain; anyone submits both signatures.
- Needs: domain separator (chainId + contract) against cross-chain/cross-contract replay, per-deal `nonce`, `deadline`, OZ `ECDSA`/`SignatureChecker` (s-malleability, ERC-1271), and a rule for conflicting settlements both fully signed (first mined wins; document it). Terminal state already makes any replay on the *same* deal impossible; the nonce/deadline are for stale-but-valid signatures.
- Benefit: gasless for one party, one tx total. Cost: noticeably more code and attack surface; wallet UX must display what is being signed.
- Verdict: **later**, after C1 is exercised. Good second-semester lesson.

### D. Final fallback policy menu (what A's default can be)
| Fallback | Who is protected | Abuse |
|---|---|---|
| 100% refund buyer | buyer | Buyer disputes everything and waits |
| 100% pay seller | seller | Seller delivers junk, buyer must win in time |
| 50/50 (recommended default) | neither wins by silence | Both lose 50% of the disputed amount ⇒ pressure to settle |
| Per-deal `fallbackBuyerBps` fixed at creation | negotiated | Needs UI so seller sees it before work starts |
| Burn / third-party sink | nobody | Destroys value; legally awkward. Rejected. |

## 3. Cross-cutting evaluation

| Concern | A | B | C1 | C2 |
|---|---|---|---|---|
| Indefinite lock | closed (bounded) | closed | **not closed alone** (needs both parties) | not closed alone |
| Arbiter absent | covered | covered | parties can bypass | parties can bypass |
| Arbiter malicious | still total discretion until T | split risk across two | **parties can avoid arbiter by agreeing** | same |
| Buyer–arbiter collusion | unchanged | worse (4 roles) | unchanged (seller can't be forced to accept) | unchanged |
| Replay | n/a | n/a | n/a (no sigs) | needs domain+nonce+deadline |
| Conflicting submissions | window is exclusive | handover is exclusive | single stored proposal | first mined wins |
| Front-running | boundary is strict | boundary is strict | accept carries the amount | nonce/deadline |
| New code (est.) | ~20 lines | ~45 | ~35 | ~70 + dependency use |
| Test burden | low | medium | medium | high |

Attacks explicitly considered: unavailable buyer/seller/arbiter; arbiter bribery; seller–arbiter and buyer–arbiter collusion; spurious disputes to delay payment; replayed or conflicting signatures (C2); front-running of accept/resolve/expiry; arbiter censorship; indefinite locking; dust/zero-amount splits; blacklisted payee (section 4).

## 4. Settlement mechanics change (separate decision): pull payments
Push payouts let one blocked address freeze the other party's money. Replace `_settle` transfers with credit-then-claim (`claimable[token-holder] += x`, `withdraw()`), keeping terminal-state and solvency invariants (`balance == open liabilities + unclaimed credits`). This also removes the re-entrancy surface from every settlement path. Cost: one extra tx per payee. Recommended together with A because both rewrite `_settle`; flagged separately since it changes UX.

## 5. Recommendation (what I would build as v0.3)

1. **A** with per-deal immutable `arbitrationWindow` (bounded 1–30 days, default 7) and `fallbackBuyerBps` (0–10000, default 5000), shown in the UI at creation and in `Created`.
2. **C1** propose/accept settlement in `Delivered` and `Disputed`.
3. **Pull payments** for all payouts.
4. Skip **B**, **C2**, arbiter fees/bonds for now.
5. New invariants: no deal can remain `Disputed` past `arbitrationDeadline` *and* be unsettleable; sum of claimables + open liabilities == balance − donations; a proposal never moves funds; only the counterparty of the proposer can accept; accepted amount equals proposed amount.

### Decisions needed from Miguel
1. Approve A + C1 + pull payments for v0.3, or choose a subset?
2. Fallback default: 50/50, or require both parties to choose it per deal?
3. Arbitration window default/bounds (7 days; 1–30)?
4. Should `dispute()` require a small bond to deter spam (adds token accounting; I recommend **no** for now)?
5. Arbiter compensation: none (lab), or a fee in a later phase?

Implementation is blocked on these answers by design.
