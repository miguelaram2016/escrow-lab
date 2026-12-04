# Dispute recovery — design proposal (NOT IMPLEMENTED, awaiting approval)

Status: **proposal only (revised after review of your preferred policies; decisions and recommended answers at the end).** Nothing in `src/` changes dispute settlement until Miguel approves a design.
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
| 50/50 (original proposal's default; now only a *chosen* value) | neither wins by silence | Both lose 50% of the disputed amount ⇒ pressure to settle |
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

## 5. Original recommendation (**superseded** where it conflicts with the decision tables below: no default fallback, 14-day arbitration window, consent phase added)

1. **A** with per-deal immutable `arbitrationWindow` (bounded 1–30 days, default 7) and `fallbackBuyerBps` (0–10000, default 5000), shown in the UI at creation and in `Created`.
2. **C1** propose/accept settlement in `Delivered` and `Disputed`.
3. **Pull payments** for all payouts.
4. Skip **B**, **C2**, arbiter fees/bonds for now.
5. New invariants: no deal can remain `Disputed` past `arbitrationDeadline` *and* be unsettleable; sum of claimables + open liabilities == balance − donations; a proposal never moves funds; only the counterparty of the proposer can accept; accepted amount equals proposed amount.

### Decisions needed from Miguel (original five) — with my recommended answers
| # | Decision | Recommended answer | Why |
|---|---|---|---|
| 1 | Approve A + C1 + pull payments for v0.3, or a subset? | **Approve all three, plus the consent phase (see §6 and `DISPUTE-POLICY-COMPARISON.md` P1).** Ship as milestone M1; leave backup arbiter (B) and signatures (C2) to M2. | A closes F-01 (the only High); C1 gives parties an exit that doesn't depend on the arbiter; pull payments close F-02/R-1. Consent closes R-5 and the "unwilling arbiter" cause of F-01. |
| 2 | Fallback default: 50/50, or require both parties to choose it per deal? | **No default.** `fallbackBuyerBps` is a mandatory per-deal field that is part of the terms the seller and arbiter accept; the UI forces an explicit choice and shows the token amounts. 50/50 stays available as a *chosen* value. | An unconditional 50/50 silently decides the economics and rewards whoever profits from arbiter silence at the margin; a negotiated value is a price both sides agreed to. |
| 3 | Arbitration window default and bounds? | **14 days default, bounds 3–30**, agreed per deal (your preference). Review period: **7 days default, bounds 1–30**. | Long enough for a human arbiter, short enough that the lock is bounded; per-deal agreement lets trusted pairs choose shorter. |
| 4 | Require a bond on `dispute()`? | **No (not in M1).** | Adds token accounting and refund/slash rules; the arbitration cap and mutual settlement already bound the damage of spam disputes. Revisit if dispute abuse is observed. |
| 5 | Arbiter compensation? | **None in M1; record it as an explicit open question.** Design the terms struct so a fee field can be added later without changing the state machine. | A fee changes conservation accounting (three-way split) and incentives; it deserves its own proposal and tests. Today the arbiter is unpaid, so liveness rests on consent + the fallback. |

### Additional decisions raised by review R-1…R-5 and your preferred policies
| # | Decision | Recommended answer |
|---|---|---|
| 6 | How do seller and arbiter consent to terms? | **On-chain two-phase** (`propose` → `accept` ×2 → `fund`). EIP-712 signatures later (M2). |
| 7 | Review and arbitration periods: constants or per-deal? | **Per-deal agreed values within fixed bounds**, packed in one slot. |
| 8 | Backup arbiter | **Optional, M2.** Zero address = none. |
| 9 | Mutual settlement scope | **Open from `Funded` through any non-terminal state** (adds mutual cancel, answers F-09). |
| 10 | May the seller open a dispute on their own delivery (F-08)? | **No: only the buyer may open a dispute in M1.** The seller already has `cancelBySeller`, mutual settlement, and payment by timeout; a seller-opened dispute only blocks the buyer's `release` and forces arbitration. *This changes who may call `dispute` and needs your explicit call.* |
| 11 | Token enforcement | **Enforce on-chain what can be enforced** (constructor probes, deposit + payout delta checks, no role address equal to token/escrow) and **allow-list at deployment in `deploy.sh`**; document that blacklisting and upgradeability cannot be enforced. |
| 12 | Deposit size cap | **`uint128`** (enables packing the settlement proposal); validated at `propose`. |
| 13 | Where does the work happen? | **Branch `dispute-m1` cut from `81e37c6`**, never on the verified baseline; merge only with your approval. |

Implementation is blocked on your answers by design. See `DISPUTE-POLICY-COMPARISON.md` for the cost/security/incentive analysis of each preferred policy and `REMEDIATION-PLAN.md` for tests and acceptance criteria per finding.

## 6. Relationship to your preferred policies (summary)
The original proposal (§5) is a **subset** of your preferred set: it has the arbitration window, fallback, mutual settlement and pull payments, but lacks pre-funding consent, the 7-day review period, the 14-day window as the default, explicit (non-default) fallback, optional backup arbitration, explicit no-admin tests and enforced token checks. The comparison document recommends adopting all of them except the backup arbiter (deferred to M2).
