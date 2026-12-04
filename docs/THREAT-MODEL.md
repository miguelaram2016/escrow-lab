# Threat model — Escrow Lab v0.2 (phase 2B)

Method: self-review by function and actor, cross-checked with Slither (automated) and the test/mutation evidence. Independent reviewer status is stated in `SECURITY-FINDINGS.md`. Scope is the educational local lab; mainnet/real-value threats are listed only to show what a commercial version must still address.

## Assets
1. Tokens held by `Escrow` (sum of open-deal amounts).
2. Correctness/finality of each deal's state machine.
3. Liveness: every deal can eventually be settled.
4. (Local demo) the integrity of the browser's view of chain state.

## Actors and trust
| Actor | Trusted for | Can do | Must not be able to do |
|---|---|---|---|
| Buyer | Funding; releasing | create, release, dispute | Take funds back before deadline/without seller or arbiter |
| Seller | Honest delivery claim (self-attested) | markDelivered, cancelBySeller, dispute | Release to self, resolve |
| Arbiter | **Fully trusted for disputes** (no stake, no deadline) | resolve any split | Pay itself; act outside `Disputed` |
| Anyone | Nothing | refundExpired, claimAfterReview (fixed destinations) | Redirect funds |
| Token contract | Standard ERC-20 behaviour | Anything its code does during transfers | (cannot be constrained — see TOKEN-POLICY) |
| Block producer | Honest time ±~seconds | Nudge `block.timestamp` slightly | Move time across a day-scale deadline |

## Function-by-function review

Legend: **Auth** = who may call; **Guards** = state/time checks; **Ext** = external calls; **Risk notes** = what I checked / what remains.

| Function | Auth | Guards | Ext | Risk notes |
|---|---|---|---|---|
| `constructor(token_)` | deployer | token has code | `code.length` read | Accepts any contract (F-10). Token fixed forever. |
| `create(...)` | anyone becomes buyer | 3 distinct non-zero addresses (none = escrow), amount>0, termsHash≠0, deadline in (now, now+365d] | `transferFrom`, `balanceOf` ×2 | State written before the pull (CEI) + `nonReentrant`; exact-delta check rejects fee tokens; reverts are atomic incl. `nextId`. Buyer chooses seller/arbiter — a hostile *buyer* cannot hurt others; a hostile *seller/arbiter address* named by a victim buyer is the buyer's own risk. Seller may be a contract. |
| `markDelivered` | seller | Funded, `now < deliveryDeadline` | none | Sets `reviewDeadline = now+2d`. Self-attested (F-04). No external call ⇒ no guard needed. |
| `release` | buyer | Delivered | `_settle` | Early exit for a satisfied buyer. |
| `refundExpired` | anyone | Funded, `now >= deliveryDeadline` | `_settle` | Pays buyer only — caller cannot redirect. Exclusive boundary with `markDelivered` (tested at ±1s and fuzzed). |
| `claimAfterReview` | anyone | Delivered, `now >= reviewDeadline` | `_settle` | Pays seller only. Exclusive boundary with `dispute`. Buyer must watch the window (F-04). |
| `cancelBySeller` | seller | Funded or Delivered | `_settle` | Voluntary refund; cannot hurt the buyer. Can pre-empt a pending buyer `dispute` by transaction ordering (benign: buyer is refunded). |
| `dispute` | buyer or seller | Delivered, `now < reviewDeadline` | none | Free to call ⇒ delay griefing (F-09). Either party may call, including the seller on their own delivery. |
| `resolve` | arbiter | Disputed, `buyerAmount ≤ amount` | `_settle` | **Single point of trust & liveness** (F-01, F-03). Arbiter cannot pay itself (tested). |
| `_settle` (private) | internal | — | up to 2 `safeTransfer` | State set to terminal **before** transfers; zero legs skipped; a reverting leg reverts everything (F-02). |

## Risk classes requested, with disposition

| Class | Status | Evidence |
|---|---|---|
| Access control | Matrix tested for every function × {buyer, seller, arbiter, stranger, escrow itself}; model-based invariant cross-checks 32k calls/run | `testAuthorizationMatrix`, `invariant_matchesReferenceModel`; mutation: dropping any auth check is caught |
| Reentrancy | Contained: CEI + `nonReentrant`; hostile hook recipients (buyer and seller roles) cannot make any call succeed | four `testHook*` tests, `testCallbackCannotReenterSettlement`; mutation "state after transfers + guards off" is caught |
| Accounting / solvency | `balance == Σ open amounts + donations`; Σ all balances == minted | invariants `solvencyAndNoLeak`, `conservation` |
| Transaction ordering / front-running | Windows are mutually exclusive at exact boundaries; both orderings of dispute/cancel/release/deliver/refund tested with snapshots; no function's outcome depends on a mempool-visible parameter that an attacker could swap | `testOrdering*`, `testFuzzDisputeXorClaim`, `testFuzzDeliverXorRefund` |
| Signatures | **None exist** in v0.2. No `ecrecover`, permits or EIP-712. Introducing them (mutual settlement variant C2) needs domain separation + nonce + deadline — see design doc | n/a |
| Timestamp | Only used for day-scale deadlines; strict `<`/`>=` pairs. Slither flags 5 Low `timestamp` — accepted (F-07) | `reports/slither.json` |
| Denial of service | (a) arbiter silence ⇒ permanent lock (F-01); (b) blacklisted/reverting payee ⇒ settlement frozen (F-02); (c) free disputes delay (F-09). No unbounded loops or storage growth per call. | tests above |
| Token-related | See `TOKEN-POLICY.md` | tests above |
| Integer overflow | Solidity 0.8 checked arithmetic; one `uint64` cast of `now+2d` is safe until year ~584 billion (lint warning acknowledged) | compiler lint |
| Upgrade / admin | None: no owner, no proxy, no fee, no pause | by inspection |
| Front-end | See SECURITY-FINDINGS section "Frontend"; stale-state, race, duplicate, network, RPC-failure behaviours are covered by 20 browser tests | `web/e2e/escrow.spec.ts` |

## Out of scope / not assessed
Formal verification; gas-griefing analysis beyond measurement; MEV beyond ordering conflicts above; legal enforceability of terms; off-chain evidence handling; key management (the lab uses public Anvil keys by design); cross-chain or L2 behaviour (timestamps/reorg assumptions differ).
