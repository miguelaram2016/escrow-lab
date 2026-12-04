# Dispute policy comparison — existing proposal vs preferred policies

Status: **analysis only. No contract code is changed by this document.** Baseline: commit `81e37c6` (tag `verified-baseline-81e37c6`).
Companion documents: `DISPUTE-RECOVERY-DESIGN.md` (original options A/B/C/D + recommended answers), `REMEDIATION-PLAN.md` (R-1…R-5, F-01).

## 0. How to read the numbers
- **Gas** figures are **estimates** from EVM storage costs, anchored on two things I *measured* on this code: a fresh storage slot costs ≈ **22k** gas (moving `state` into an existing slot saved exactly 21,972 gas in `create`), and today's `create` ≈ **233k**, `release` ≈ **52k**, `markDelivered` ≈ **36k**, `dispute` ≈ **33k** (unit-suite medians). Rule of thumb used: new slot 22.1k; rewrite of an existing slot ≈ 5k; each extra transaction adds 21k intrinsic gas; an ERC-20 transfer ≈ 30–46k. They carry roughly ±30%. **Nothing below was implemented or measured.** Real numbers come from the prototype phase.
- **LOC** is added Solidity lines on top of today's 110; also an estimate.
- "Existing" = the proposal in `DISPUTE-RECOVERY-DESIGN.md` §5: arbitration window (default 7 d) + per-deal fallback split (default 50/50) + propose/accept settlement + pull payments, no backup arbiter, no consent phase.
- "Preferred" = your nine policies.

## 1. Side-by-side

| # | Policy | Existing proposal | Preferred | Verdict (my recommendation) |
|---|---|---|---|---|
| P1 | Mutual consent to terms and arbiter **before funding** | none: buyer names seller and arbiter alone (R-5) | seller **and arbiter** accept the exact terms before money moves | **Adopt.** Closes R-5; also makes arbiter liveness a *consented* duty |
| P2 | Delivery review period | constant 2 days (v0.1) | 7 days | **Adopt as an agreed per-deal value, bounded 1–30 d, default 7** |
| P3 | Primary arbitration period | 7 days (default) | 14 days | **Adopt as agreed per-deal value, bounded 3–30 d, default 14** |
| P4 | Backup arbitration | not included (design option B deferred) | optional, pre-approved | **Adopt as optional, in a second milestone** |
| P5 | Mutual settlement | propose/accept in `Delivered` and `Disputed` | throughout an unresolved dispute | **Adopt; extend to `Funded` (mutual cancel) and keep open until terminal** |
| P6 | Final fallback | default 50/50, per-deal override | explicitly agreed, never an unconditional 50/50 | **Adopt: no default on-chain; value is part of the accepted terms** |
| P7 | Pull payments | included | included | **Adopt** (already in both) |
| P8 | No unrestricted admin withdrawal | implicit (no admin) | explicit requirement | **Adopt as a tested invariant, not just an absence** |
| P9 | Enforced supported-token restrictions | policy doc only (`TOKEN-POLICY.md`) | enforced | **Adopt the enforceable part; be honest about the rest** |

## 2. Policy-by-policy assessment

### P1 — Mutual consent to terms and arbiter selection before funding
**Mechanism options**
1. **On-chain two-phase (recommended).** `propose(...)` by the buyer stores the full parameter set and a hash, state `Proposed`, **no funds**. `accept(id, paramsHash)` by the seller and by the arbiter (each only their own role). Once both have accepted, the buyer calls `fund(id)` (pulls tokens) → `Funded`. Authentication is `msg.sender`; no signatures. Proposal expires after N days (cleanup by anyone, nothing to refund).
2. **EIP-712 signed acceptance** carried inside `create` (seller+arbiter sign off-chain; buyer submits one transaction). Fewer transactions but adds signatures: domain separation, nonce/expiry, malleability, ERC-1271 for contract wallets, UI signing flow.

| Dimension | On-chain two-phase | EIP-712 |
|---|---|---|
| Added LOC | ~35–45 | ~60–80 (+ OZ `ECDSA`/`SignatureChecker` use) |
| New states | `Proposed` (and "ready" derived from two flags) | none (acceptance is off-chain) |
| Gas (estimate) | propose ≈ 200–230k (stores params; no token pull) + 2 × accept ≈ 28–35k + fund ≈ 65–80k ⇒ **≈ +110–150k total, 3 extra tx vs. today** | one tx ≈ create + ~10–15k signature checks ⇒ **≈ +20–35k, 0 extra tx** |
| Security | Simple. Risks: griefing by spam proposals (cost = gas, no funds locked); accept must bind to `paramsHash` so terms can't change after acceptance; expiry needed | Replay (cross-chain/cross-contract/stale), conflicting signatures, phishing of what is signed; more code to audit |
| Incentives | Seller/arbiter must *spend gas to consent* ⇒ credible commitment; arbiter who never accepts never gets a deal ⇒ **removes "unwilling arbiter" liveness failure** | Same commitment, cheaper, but a signature is easier to give carelessly |
| UX | 3 more steps; needs notifications | Off-chain message exchange to collect signatures |

**Recommendation:** on-chain two-phase now (teaches `msg.sender` auth, zero signature surface); keep EIP-712 as a later optimisation once the state machine is stable.
**Residual:** consent does not make the arbiter *honest*, only *known and willing*. Buyer+arbiter collusion remains possible if the seller accepts an arbiter that is secretly the buyer's friend; the seller's protection is *choosing* not to accept.

### P2 — Seven-day delivery review period
- **Today:** `REVIEW_PERIOD = 2 days` constant. R-4 shows the buyer's only protection after delivery is to dispute inside that window.
- **Change:** make it a per-deal agreed value `reviewPeriod` (bounded 1–30 days) with default 7. Packed in the params slot (uint32) ⇒ **no extra slot**; `markDelivered` reads it (+~2.1k cold SLOAD if separate slot; ~0 if packed with other fields already loaded).
- **Security:** longer window = more time for an inattentive buyer (good for R-4). Cost lands on the seller: payment delayed up to 7 days after delivery. A *constant* 7 days is simpler (no per-deal parameter, no bounds checks, ~−10 LOC) but inflexible.
- **Incentives:** seller may *prefer* a short window with a trusted buyer, hence "agreed" matters. A malicious buyer cannot lengthen it after consent.
- **Worst-case time to funds (seller paid, no dispute):** delivery deadline (≤365 d) → deliver → +7 d review.

### P3 — Fourteen-day primary arbitration
- Records `arbitrationDeadline = dispute time + window` (one `uint64`, packed into the deadlines slot). `resolve` requires `now < deadline`; after it, `settleExpiredDispute` (anyone) applies the agreed fallback (P6). **Closes F-01.**
- **Complexity:** ~20 LOC, +1 function, +1 error, +1 event. **Gas:** `dispute` +~0–5k (writes the deadline into an already-written slot ≈ 2.9–5k); `settleExpiredDispute` ≈ resolve cost ≈ 55–70k (credits, see P7).
- **Security:** exclusive boundary like the existing pairs (`resolve` iff `t < D`, expiry iff `t ≥ D`), testable with the same fuzz/snapshot pattern. Risk: arbiter censorship near the boundary (arbiter's transaction not included before `D`) ⇒ choose a window long enough (14 d is ample), keep mutual settlement open (P5).
- **Incentives:** too short ⇒ arbiter rushed, fallback decides disputes by default; too long ⇒ capital locked (14 d is the lock *cap* per arbitration stage). The fallback (P6) is the arbiter's **threat point**: if the fallback strongly favours one side, that side benefits from arbiter silence (and may try to cause it).

### P4 — Optional pre-approved backup arbitration
- `backupArbiter` (address; zero = none), `backupWindow` (uint32). Timeline: primary `[d, d+14d)`, backup `[d+14d, d+14d+backupWindow)`, fallback after. Backup must `accept` during the consent phase (P1), exactly like the primary.
- **Storage:** pack `backupArbiter` (160 bits) + three `uint32` windows (96 bits) into **one** slot ⇒ one new slot at propose (≈ +22k) and none afterwards.
- **Complexity:** +~40–50 LOC; `resolve` needs `msg.sender == (now < primaryEnd ? arbiter : backup)`; more input validation (4 distinct roles); 4-way collusion matrix; more tests (handover boundary: primary at `t < P`, backup at `P ≤ t < B`, fallback `t ≥ B`; three-way exclusivity).
- **Gas:** `resolve` + ~0.3–1k (extra comparisons/SLOAD); +1 accept tx at consent (~30k).
- **Security:** conflicting resolutions impossible (state machine allows one terminal transition). Risk: **primary and backup both reachable by the same party**; backup acts only after primary lapses, so a primary that *wants* to delay can hand victory to a friendly backup (collusion path) — consent by both parties limits this.
- **Incentives:** reduces the chance the fallback (a mechanical outcome) decides a dispute; costs time (worst-case lock grows by `backupWindow`).
- **Recommendation:** second milestone. With P3+P5+P6 funds are already never locked indefinitely; B only improves *quality* of resolution.

### P5 — Mutual settlement throughout an unresolved dispute
- `proposeSettlement(id, buyerAmount)` (buyer or seller), `acceptSettlement(id, buyerAmount)` (the *other* party). Argument must equal the stored proposal (blocks swap-under-accept front-running). Valid in `Funded` (mutual cancel, answers F-09), `Delivered`, `Disputed` — until terminal. It **pre-empts the arbiter and the fallback at any moment**, including after the arbitration deadline has passed but before anyone calls `settleExpiredDispute`.
- **Storage:** proposal = `uint128 buyerAmount` + proposer flag + valid flag ⇒ 1 slot (cap deposit at `uint128`, validated at propose). **Gas:** first propose ≈ 21k + 22.1k + ~5k ≈ **48–55k**; later proposals overwrite (≈ 30–35k); accept ≈ settle cost (55–70k).
- **Complexity:** +~35 LOC, 2 functions, 2 events, 3 errors. **Tests:** both orderings (propose/accept vs. arbiter resolve race), expiry, overwrite, "accept amount mismatch", proposer cannot self-accept, no funds move on propose.
- **Security:** no signatures ⇒ no replay. Ordering races are benign (first terminal transition wins). Griefing: a party can spam proposals — cost gas, no effect on state. Must clear proposal on terminal.
- **Incentives:** gives both sides a cheap, always-available exit, so the arbiter is a *backstop*, not a monopoly. Rational parties settle near the expected arbitration outcome (saves the arbiter fee, if any, and time).

### P6 — Explicitly agreed final fallback instead of an unconditional 50/50
- Per-deal `fallbackBuyerBps ∈ [0, 10000]`, **part of the accepted terms** (so it is seen and consented to by seller and arbiter at P1). No contract default: the propose call must supply it; UI refuses to submit without an explicit choice (and shows what it means in tokens).
- **Storage:** `uint16` packed; **0 extra slots**. **LOC:** ~5 (validation + use in `settleExpiredDispute`).
- **Security:** none new; payout arithmetic `buyer = amount * bps / 10000`, remainder to seller, tested with the same conservation properties (rounding goes to seller; assert sum == amount).
- **Incentives (the interesting part):**
  | Fallback | Who gains from arbiter silence | Typical use |
  |---|---|---|
  | 10000 bps (refund buyer) | buyer: disputes everything and waits | buyer-protective escrow (goods not yet delivered) |
  | 0 bps (pay seller) | seller: delivers junk and waits | seller-protective, trusted buyers |
  | 5000 bps | nobody wins outright; both lose half ⇒ pressure to settle | symmetric defaults |
  | Chosen to match expected judged outcome | minimal | best, but needs thought |
  An **unconditional** 50/50 is a bad *default* because it silently decides the economics for everyone; making it a visible, negotiated value turns it into a price both parties accept. It is **not** forbidden as a *chosen* value.

### P7 — Pull-payment settlement
- `_settle` credits `claimable[payee] += x`; `withdraw()` transfers the caller's credit (state-before-transfer, `nonReentrant`). A global invariant: `balance == Σ open deal amounts + Σ claimable + donations`.
- **Gas (estimate):** settle: state write ≈ 5k + two credit writes (new slot 22.1k each, or 5k if payee already has a credit) vs. two ERC-20 transfers ≈ 60–90k today ⇒ settle **≈ −10k to +10k**; withdraw ≈ **55–70k per payee** including the extra transaction's 21k. Net: payees pay ≈ **+50–70k** each, once.
- **Security:** fixes **F-02** (a blacklisted payee blocks only their own withdrawal) and removes re-entrancy from settlement. Adds a new surface: `withdraw` (guarded, CEI). Contract payees that can't receive tokens just never withdraw — their problem, not the counterparty's. Fee-on-top tokens: withdraw checks the escrow balance delta equals the credit (P9) ⇒ R-1 contained to the one payee.
- **Incentives:** payees must act to receive funds; a forgotten credit sits forever (no sweep — P8). UI should show "claimable" prominently.
- **Complexity:** +~30 LOC, 1 function, 1 event, 1 mapping; frontend gets a withdraw button and balance panel.

### P8 — No unrestricted administrative withdrawal authority
- Already true (no owner, no proxy, no fee, no pause). The requirement should become **tested**, not just assumed:
  1. a test that enumerates every external function selector (`forge inspect … methodIdentifiers`) against an allow-list, so a future function that can move tokens must be added deliberately;
  2. an invariant: token balance never decreases except by `withdraw` (credits) and never increases except by `fund`/donations — checked by ghost accounting;
  3. a CI grep gate for `owner`, `onlyOwner`, `delegatecall`, `selfdestruct`, `sweep`, `rescue`, `upgrade`.
- Cost: 0 contract LOC; ~40 LOC of tests. **Trade-off:** stray tokens and abandoned credits are permanently unrecoverable (accepted; documented F-06).
- **Do not add a "rescue surplus" function:** even a permissioned one is an administrative authority; a permissionless one needs a destination and is a footgun.

### P9 — Enforced supported-token restrictions
What a contract **can** enforce, and what it **cannot**:
| Property | Enforceable on-chain? | How | Cost |
|---|---|---|---|
| Exactly one immutable token | yes (today) | `immutable token` | 0 |
| Address is a contract | yes (today) | `code.length` | 0 |
| Looks like an ERC-20 | mostly | constructor `staticcall` of `totalSupply()`, `decimals()`, `balanceOf(this)`; reject on failure | ~+15 LOC, one-time deploy gas ≈ +5k |
| Deposits are exact | yes (today, fixed for R-2) | before/after delta with underflow guard | +~100 gas |
| **Payouts are exact (no fee-on-top/out)** | yes | on `withdraw`: escrow balance delta == credit **and** (optionally) payee delta == credit; revert `IncorrectPayout` | +2 SLOAD-type reads ≈ +2–5k per withdraw |
| Not fee-on-transfer / not rebasing | detect-on-use only | the two delta checks catch it per transaction; rebasing *between* transactions is invisible | — |
| Not blacklisting/pausable | **no** | can't be known statically; pull payments limit the damage to the blocked party | — |
| Not upgradeable proxy | **no** | proxies share a code hash; owner can change behaviour later | — |
| Specific vetted token | yes, off-chain | deploy script allow-list of (chainId, address, codehash) + `TOKEN-POLICY.md`; contract stays admin-free | script only |
- **Recommendation:** enforce what is enforceable on-chain (constructor probes, deposit *and* payout delta checks, role-address ≠ token/escrow), and enforce the rest *at deployment* by an allow-list in `deploy.sh` that refuses unknown tokens. Say plainly in docs that "enforced" cannot cover blacklisting or upgradeability.
- **Security win:** closes R-1 and R-2; role ≠ token check closes R-3 for the self-inflicted case.

## 3. Aggregate comparison: Existing vs Preferred

| Metric | Today (v0.2) | Existing proposal | Preferred (full) | Preferred, staged (M1 only; no backup) |
|---|---|---|---|---|
| Solidity LOC (src) | 110 | ≈ 200–220 | ≈ 330–390 | ≈ 290–340 |
| States | 7 | 8 (+ proposal state is a field, not a state) | ≈ 9–10 (+`Proposed`) | ≈ 9 |
| External functions | 10 | ≈ 14 | ≈ 18–20 | ≈ 17–18 |
| Storage slots per deal | 7 | ≈ 8–9 | ≈ 10–11 | ≈ 9–10 |
| `create`-equivalent total gas (propose+accepts+fund) | ≈ 233k (+approve) | ≈ 255k | ≈ 360–420k over 3–4 tx | ≈ 350–400k |
| Settlement tx (release-equivalent) | ≈ 52k | ≈ 45–60k | ≈ 45–60k | ≈ 45–60k |
| Payee's extra cost | 0 | +~55–70k (withdraw) | +~55–70k | +~55–70k |
| Worst-case time funds can be held after a dispute | **infinite** | 7 d | 14 d (+ backup window if used) | 14 d |
| Fixes F-01 / F-02 / R-1 / R-2 / R-3 / R-4 / R-5 | – | F-01, F-02, partly R-1 | **all**, R-4 partly (7 d window) | all except backup-quality |
| Test surface (est. new tests) | 55 | ≈ 90 | ≈ 140–160 | ≈ 120–130 |
| Attack surface added | – | `propose/accept`, `withdraw`, expiry | + consent phase, backup handover, probes | same minus backup |

## 4. Security implications — summary
1. **Every extra state or role multiplies the interaction matrix.** The existing model-based invariant harness scales (add the rule to `_model`), but each new function needs mutants and boundary tests; plan the test work as at least as large as the contract work (this repo's v0.2 added 45 tests and 20 mutants around a 110-line contract).
2. **Consent (P1) is the highest-value change** per unit of complexity: it converts three of the review's findings (R-3 partially, R-5, the "unwilling arbiter" part of F-01) into impossibilities rather than mitigations.
3. **Pull payments (P7) + delta checks (P9) together** shrink the token trust surface from "the whole pool" to "one payee's one withdrawal".
4. **Backup arbitration (P4) is the least cost-effective** policy: more roles and a collusion path for modest benefit once P3/P5/P6 exist.
5. **Timestamps stay day-scale**; all new boundaries must use exclusive pairs and the same fuzz/snapshot property tests.
6. Nothing here removes the **fundamental trust in the arbiter** (F-03). It bounds the *duration* and *consent*, not the *wisdom*, of an arbiter's decision.

## 5. Economic-incentive summary
| Actor | Today | After preferred policies |
|---|---|---|
| Buyer | Can name any arbiter; free disputes; no exit after delivery except dispute | Must obtain seller+arbiter consent; dispute still free but bounded by windows; fallback known in advance |
| Seller | No say in arbiter; can be griefed into a dispute with no timeout | Consents to arbiter and fallback; sees max wait (7 d + 14 d [+ backup]); can propose settlement any time |
| Arbiter | No stake, no duty, no deadline | Consented duty with deadline; **still no pay** (fee/bond deliberately out of scope — open question) |
| Third parties | Anyone can trigger timeouts (no reward) | Same; gas cost borne by caller; consider a keeper tip later (out of scope) |
| Griefer | Free indefinite lock | Lock capped at 14 d (+backup) and settleable by mutual agreement |

## 6. Recommended staging
- **M1 (recommended first):** P1 (on-chain consent), P2, P3, P5, P6, P7, P8 (tests), P9 (enforceable part) + fixes R-1/R-2/R-3.
- **M2 (optional):** P4 backup arbitration; EIP-712 signed acceptance; arbiter fee/bond experiments.
- **Gate:** your sign-off on this comparison before any M1 code. Prototyping happens test-first on a branch (`REMEDIATION-PLAN.md`).
