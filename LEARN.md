# LEARN.md — Solidity through Escrow Lab

A hands-on course that uses **this repository** as the textbook. Each lesson: the idea, the exact code to read, why it matters, and an exercise you run yourself. Every command below was run against this repo (outputs quoted where they matter), but the *exercises* are yours to do.

**Ground rules:** local Anvil only; fake money; do exercises on a scratch branch (`git switch -c scratch/learn`) and `git restore .` when done. Line numbers refer to `src/Escrow.sol` at v0.2 (the contract is unchanged from the v0.1 baseline).

Setup once:
```bash
export PATH="$PWD/tools/foundry:$PATH"     # forge, anvil, cast
forge test                                  # should end with: 55 tests passed
bash scripts/dev.sh                         # stack up (see docs/DEVELOPMENT.md)
set -a; . web/.env.local; set +a            # gives you $NEXT_PUBLIC_ESCROW etc.
R=$NEXT_PUBLIC_RPC_URL; E=$NEXT_PUBLIC_ESCROW; T=$NEXT_PUBLIC_TOKEN
```

---
## Lesson 1 — Contracts, state variables and storage
**Idea.** A contract is code + persistent *storage*: an array of 2^256 slots of 32 bytes. State variables get slots in declaration order. Reading/writing storage is the expensive part of Solidity.

**Read.** `Escrow.sol` L21-24: `token` (immutable: baked into bytecode, **not** in storage), `REVIEW_PERIOD` (constant: also not in storage), `nextId`, `deals`.

**See it.**
```bash
forge inspect src/Escrow.sol:Escrow storageLayout
```
Verified output: slot **0** `_status` (the re-entrancy lock inherited from OpenZeppelin), slot **1** `nextId`, slot **2** `deals` (a mapping — its slot only seeds where entries live).

**Exercise 1.1 (predict, then check).** Deal #1 lives at `keccak256(1 . 2)` (key 1, mapping slot 2). Print its seven slots:
```bash
B=$(cast index uint256 1 2)
for i in 0 1 2 3 4 5 6; do cast storage $E $(cast --to-hex $(python3 -c "print(int('$B',16)+$i)")) --rpc-url $R; done
```
On a fresh stack after one funded-and-released deal you should see: buyer, seller, arbiter (one address per slot), amount (`0x5f5e100` = 100e6), **one slot holding two numbers** (`reviewDeadline` in the high half, `deliveryDeadline` in the low half — two `uint64`s share a slot), the terms hash, and `state` alone in the last slot (`4` = Released). Question: why does `state` get its own slot when it is only one byte?
*Answer:* the compiler packs neighbours only if they fit; `state` follows a full 32-byte `bytes32`, so it starts a new slot.

**Exercise 1.2 (measure a layout optimisation).** Copy `Escrow.sol` to a scratch file, move `State state;` *above* `bytes32 termsHash;` in the struct, and update the positional constructor call `Deal(msg.sender, …, 0, termsHash, State.Funded)` to the new order. Compare `create` gas. I measured **233,328 → 211,356 gas (−21,972)**: one whole storage slot fewer to write. Catch: the public `deals()` getter now returns fields in a different order, which would break `web/lib/chain.ts` — layout is part of your interface.

---
## Lesson 2 — Structs, enums and default values
**Read.** L10 `enum State { None, Funded, … }`, L11-20 `struct Deal`.

**Idea.** An enum is a small integer (`None`=0 … `Resolved`=6). Every storage slot starts as zero, so a deal that was never created reads as `state == None`. The contract leans on this: `markDelivered(999)` fails the `d.state != State.Funded` test and reverts `WrongState` — no "does it exist?" lookup needed.

**Exercise 2.1.** `cast call $E 'deals(uint256)(address,address,address,uint256,uint64,uint64,bytes32,uint8)' 999 --rpc-url $R` → all zeros. Then call `markDelivered(999)` through `cast send` from the seller account and read the error with `cast decode-error` (see Lesson 6).

**Exercise 2.2.** In `test/EscrowHardening.t.sol` find `testNonexistentDealRejectsEverything`. Predict which error `resolve(999, 0)` gives *before* reading the test. (It checks state first, so `WrongState`, not `Unauthorized`.)

---
## Lesson 3 — Mappings and IDs
**Read.** L23 `uint256 public nextId = 1;`, L24 `mapping(uint256 => Deal) public deals;`, L40 `id = nextId++;`.

**Idea.** A mapping is a hash table with no length and no iteration. `nextId++` returns the *old* value then increments. IDs start at 1 so that `0` can mean "no deal". `public` auto-generates the getter `deals(id)`.

**Exercise 3.1.** Read `testManyConcurrentDealsStayIsolated`. Change the number of deals from 12 to 40 and the loop pattern `i % 4` to `i % 5` with a new path of your own. Does `assertEq(t.balanceOf(address(e)), 0)` still hold?

**Exercise 3.2 (think).** Why can't the contract list "all deals for this buyer"? What would you add (an event, which the UI or an indexer reads) rather than a storage array?

---
## Lesson 4 — `msg.sender` and authorization
**Read.** L51 `if (msg.sender != d.seller) revert Unauthorized();` in `markDelivered`; L61 buyer-only `release`; L98 arbiter-only `resolve`.

**Idea.** `msg.sender` is the address that *directly* called this function (a wallet, or another contract). The EVM guarantees it: nobody can forge it without that address's signature. All of this contract's security rests on comparing `msg.sender` with addresses stored at `create` time. (`tx.origin` — the original wallet — is a different, dangerous thing to authorize on.)

**Exercise 4.1 (break it on purpose).** Delete the line at L51. Run `forge test`. Count which tests fail and read their names — that is the safety net doing its job. Restore with `git restore src/Escrow.sol`.

**Exercise 4.2.** Read `testAuthorizationMatrix`. Add `address(0)` to the list of non-sellers and predict the result before running. (`vm.prank(address(0))` works in tests; on a real chain nobody controls it.)

---
## Lesson 5 — Modifiers
**Idea.** A *modifier* wraps a function body: `_;` marks where the body runs. Escrow uses one imported modifier, `nonReentrant` (L37, 58, 65 …), from OpenZeppelin `ReentrancyGuard`: it sets a lock in slot 0, runs the function, clears it, and reverts if the lock is already set.

**Exercise 5.1 (write your own).** The pattern `if (msg.sender != d.buyer) revert Unauthorized();` repeats. In a *scratch copy*, write
```solidity
modifier onlyBuyer(uint256 id) { if (msg.sender != deals[id].buyer) revert Unauthorized(); _; }
```
and use it on `release` (delete the old sender check there). Run the tests. I ran this: exactly one test fails, `testNonexistentDealRejectsEverything` (`Unauthorized() != WrongState()`). Work out why. (The original checks **state first, then sender**; for a deal that does not exist the stored buyer is `address(0)`, so the modifier now reports `Unauthorized` first. Error *order* is observable behaviour — and notice that no *other* test pins it down; that is a small gap in the suite you could close.)

---
## Lesson 6 — Custom errors
**Read.** L25-29, e.g. `error WrongState();` and `revert WrongState();`.

**Idea.** Cheaper and typed compared to `require(cond, "string")`: a revert is just a 4-byte selector (+ arguments). The selector is the first 4 bytes of `keccak256("WrongState()")`.

**Exercise 6.1.**
```bash
cast sig 'WrongState()'                       # 0xde4168ba
cast sig 'Unauthorized()'                     # 0x82b42900
cast call $E 'release(uint256)' 1 --from $NEXT_PUBLIC_BUYER --rpc-url $R 2>&1 | tail -1
cast decode-error 0xde4168ba --sig 'WrongState()'
```
(Deal 1 is already Released if you ran the demo flow, hence `WrongState`.) The browser shows these names too because `web/lib/chain.ts` lists the errors in its ABI.

**Exercise 6.2.** Add a new error `error DealTooSmall();` and revert with it in `create` when `amount < 1e6`. Write a test with `vm.expectRevert(Escrow.DealTooSmall.selector)`. Remember the mutation-check lesson: also test `amount == 1e6` succeeds.

---
## Lesson 7 — Events
**Read.** L30-33 and the `emit` lines (L45, 55, 92, 108).

**Idea.** Events write to the *transaction receipt's log*, not to contract storage: far cheaper and perfect for UIs and indexers, but a contract can never read them. `indexed` parameters become searchable "topics" (max 3).

**Exercise 7.1.** Run the decoded query (the signature must include `indexed`, otherwise cast cannot decode):
```bash
cast logs --rpc-url $R --address $E --from-block 0 --to-block latest \
  'Created(uint256 indexed id,address indexed buyer,address indexed seller,address arbiter,uint256 amount,uint64 deliveryDeadline,bytes32 termsHash)'
```
**Exercise 7.2.** Why is `arbiter` *not* indexed in `Created` while `buyer` and `seller` are? (Three-topic limit: id, buyer, seller are already indexed — the first topic is always the event signature hash.) What would you change to let a UI list "deals I arbitrate"?

---
## Lesson 8 — ERC-20: balances, allowance, `transferFrom`
**Read.** `src/MockUSDC.sol` (the whole file is 10 lines), `Escrow.sol` L43 `token.safeTransferFrom(msg.sender, address(this), amount);`.

**Idea.** An ERC-20 is *a contract that keeps a ledger* `address → balance`. A contract cannot reach into your wallet. You first call `approve(spender, amount)` — which records an **allowance** — and only then may the spender call `transferFrom(you, …)`. That is why the UI sends **two** transactions to fund a deal, and why a failure between them can leave an allowance behind (the UI now reuses a sufficient existing allowance on retry).

**Exercise 8.1.** With no allowance, ask the node to simulate funding:
```bash
DL=$(( $(cast block latest -f timestamp --rpc-url $R) + 86400 ))
cast call $E 'create(address,address,uint256,uint64,bytes32)' $NEXT_PUBLIC_SELLER $NEXT_PUBLIC_ARBITER 1000000 $DL $(cast keccak x) --from $NEXT_PUBLIC_BUYER --rpc-url $R 2>&1 | tail -1
```
You get `0xfb8f41b2…` — OpenZeppelin's `ERC20InsufficientAllowance(spender, allowance, needed)`: spender = the escrow, allowance = 0, needed = `0xf4240` = 1,000,000 (1 mUSDC; 6 decimals). Now `cast send $T 'approve(address,uint256)' $E 1000000 --from $NEXT_PUBLIC_BUYER --unlocked --rpc-url $R` and repeat the `cast call`: it succeeds.

**Exercise 8.2.** Why does `create` re-read `balanceOf` before and after the pull (L42, L44)? Run `testFeeOnTransferTokenRejectedAtDeposit` and read `FeeOnTransferToken` in `test/mocks/BadTokens.sol`.

**Exercise 8.3 (decimals).** `decimals()` is only a *display hint*. 100 mUSDC is the integer `100_000_000`. Find where `web/app/page.tsx` converts with `parseUnits(s, 6)`.

---
## Lesson 9 — `block.timestamp` and deadlines
**Read.** L39 (deadline window at creation), L52 (`>=` in `markDelivered`), L68 (`<` in `refundExpired`), L75, L90.

**Idea.** `block.timestamp` is the current block's time in seconds. Block producers can nudge it slightly, so never rely on it for second-level fairness; it's fine for day-scale deadlines. The design uses **mutually exclusive boundaries**: at time `t`, `markDelivered` needs `t < deadline` and `refundExpired` needs `t >= deadline`. Exactly one of them works at any instant, so there is no ordering race at the boundary.

**Exercise 9.1 (the lab).** In the browser (or via `cast`), fund a deal with a 1-day window as the buyer, then
```bash
cast rpc evm_increaseTime 86400 --rpc-url $R && cast rpc evm_mine --rpc-url $R
```
and watch "Refund expired" light up while "Mark delivered" goes dark.

**Exercise 9.2 (mutation by hand).** In L52 change `>=` to `>`. Run `forge test`. Which tests catch the off-by-one? (`testDeliveryDeadlineBoundary`, the fuzz test `testFuzzDeliverXorRefund`, and the invariant.) This is exactly what `python scripts/mutation_check.py` automates 20 times.

---
## Lesson 10 — Gas
**Idea.** Every EVM operation costs gas; storage dominates. A *new* storage slot costs ≈22,100 gas, an update ≈5,000, a read ≈2,100 (cold). `create` writes 7 new slots, which is why it costs ≈230k while `markDelivered` costs ≈35k.

**Exercise 10.1.**
```bash
forge test --match-contract EscrowTest --gas-report
```
Compare `create` vs `markDelivered` vs `release` (`reports/gas-report.txt` has the full table). Note that "Min" often equals a *reverted* call — read the median of the success path.

**Exercise 10.2.** Explain why `resolve` (~57k avg, 150k max) costs more than `markDelivered`. (Two token transfers + a deal-state write; the max is the first-time-balance-slot case.) Do Exercise 1.2 and quote your own number.

---
## Lesson 11 — Checks-Effects-Interactions and re-entrancy
**Read.** `_settle`, L103-109.
```solidity
uint256 sellerAmount = d.amount - buyerAmount;   // checks/math
d.state = state;                                  // EFFECT first
if (buyerAmount != 0) token.safeTransfer(...);    // INTERACTION last
```
**Idea.** Calling another contract hands it control. If that contract calls you back before you finished updating your books, it can act on stale state (the 2016 DAO hack). Two defences are used together: *update state before the call*, and `nonReentrant`.

**Exercise 11.1 (watch the defence work).** Read `HookToken` and `Party` in `test/mocks/BadTokens.sol`: the token pings a contract recipient **after** crediting it, and `Party` then tries all eight escrow calls. Run `forge test --match-test testHookSellerCannotReenterOnRelease -vv`: `attempts == 8`, `successes == 0`.

**Exercise 11.2 (build the bug).** In a scratch copy move `d.state = state;` below the transfers *and* delete `nonReentrant` from `release`, `resolve`, `claimAfterReview`, `cancelBySeller`, `refundExpired`. Re-run the hook tests: they fail — that is the vulnerability, demonstrated. (This is mutant #13 in `reports/mutation-results.md`.)
Then restore only `nonReentrant` on `release` while keeping state-before-transfer: all tests still pass — the guard is a second wall behind the first (mutant #20, the *equivalent* survivor). Why is it still worth keeping?

---
## Lesson 12 — Unit tests and fuzz tests
**Read.** `test/Escrow.t.sol` (v0.1 unit tests) and `testFuzzDisputeXorClaim` in `test/EscrowHardening.t.sol`.

**Idea.** A unit test checks *one* scenario you thought of. A **fuzz test** takes inputs (`uint32 dt`) and Foundry tries hundreds of values hunting for a counterexample; `bound(x, lo, hi)` squeezes the random value into a valid range. The strongest fuzz tests assert a *property* ("exactly one of dispute/claim works at any time") rather than a single answer.

**Exercise 12.1.** Run the property test with more runs: `forge test --match-test testFuzzDisputeXorClaim --fuzz-runs 20000`.

**Exercise 12.2 (write one).** Property: *for any amount a ∈ [1, 1e12], fund → deliver → release leaves the escrow's balance at 0 and the seller +a.* Start from `testFundingAndRelease`, add a parameter `uint256 a`, `a = bound(a, 1, 1e12)`, and make sure the buyer has `a` minted (`t.mint(buyer, a)`).

---
## Lesson 13 — Invariants and model-based testing
**Read.** `test/EscrowInvariant.t.sol`: `ModelHandler` (the random actor), `_model` (an independent re-statement of the rules), and the `invariant_*` functions.

**Idea.** An **invariant** is something that must hold after *any* sequence of calls (e.g. `escrow balance == Σ open deal amounts + donations`). Foundry builds random call sequences against the *handler* and re-checks the invariants after each. The handler here is also a **reference model**: for every random call it predicts "should this succeed? what should it pay?" from first principles and flags any disagreement. Randomness without a model only finds crashes; a model finds *wrong behaviour*.

**Exercise 13.1 (plant a bug and catch it).** In a scratch copy change `_settle` so the seller gets `d.amount` instead of `d.amount - buyerAmount` (mutant #12). Run only the invariants: `forge test --match-contract EscrowModelInvariantTest`. Read which invariant trips and the counter-example sequence Foundry prints.

**Exercise 13.2.** Why does the invariant allow the escrow balance to be *higher* than liabilities by exactly `donated`, not by "something"? Find `donate` in the handler.

**Exercise 13.3 (strengthen it).** `afterInvariant` prints how many times each function succeeded vs reverted in the *last* run. If one shows `ok = 0`, the harness is not exercising that path — that is why the handler has a workflow-biased `step`. Adjust the weights and watch the counters.

---
## Lesson 14 — Reading a transaction trace
**Exercise 14.1.**
```bash
cast run $(cat .run/tx) --rpc-url $R     # if you made the deal with the commands in docs/DEVELOPMENT.md
forge test --match-test testFundingAndRelease -vvvv
```
Find: the `balanceOf` read before and after `transferFrom` (Lesson 8.2), the `Transfer` event, and the `Created` event. Count the storage writes (`SSTORE`) in the `-vvvv` output and compare with Lesson 1.

---
## Lesson 15 — Hostile and odd tokens
**Read.** `docs/TOKEN-POLICY.md` and the tests it cites.

**Exercise 15.1.** `testBlacklistedSellerFreezesReleaseUntilUnblocked`: why can *neither* the buyer's `release` nor anyone's `claimAfterReview` pay out? What design change (hint: `docs/DISPUTE-RECOVERY-DESIGN.md` §4) would stop one blocked address from freezing the other party's money?

**Exercise 15.2.** Write `OutgoingFeeToken`-style behaviour for *deposits* of 2 units instead of 1 and check `IncorrectDeposit` still triggers.

---
## Lesson 16 — Capstone (do NOT merge without approval)
Dispute settlement policy changes are **blocked pending Miguel's approval** of `docs/DISPUTE-RECOVERY-DESIGN.md`. You may still *prototype* on a scratch branch to learn: implement proposal A (arbitration window + fallback split):
1. add `uint64 arbitrationDeadline` to `Deal` (pack it next to the other `uint64`s — Lesson 1.2);
2. set it in `dispute()`; require `block.timestamp < arbitrationDeadline` in `resolve()`;
3. add `settleExpiredDispute(id)` callable by anyone at/after the deadline, paying a split fixed at creation;
4. extend `_model` in the handler with the new rule and run the invariants;
5. prove the exact boundary with a snapshot test like `testFuzzDisputeXorClaim`.
Success = all old tests still pass, plus `testDisputedFundsLockedForeverIfArbiterSilent` is *replaced* by a test that the funds are recoverable.

---
## Glossary
**ABI** the typed description of a contract's functions/events/errors. **Allowance** permission for a spender to move your tokens. **CEI** checks-effects-interactions. **Gas** unit of computation cost. **Invariant** property that must always hold. **Mutation testing** deliberately breaking code to prove tests notice. **Selector** first 4 bytes of the hash of a signature. **Slot** a 32-byte storage cell. **Topic** an indexed event parameter.
