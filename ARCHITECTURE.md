# Escrow Lab architecture and Solidity guide

**Learning prototype only.** The token is fake, accounts are publicly known, and contracts are not audited. Nothing here authorizes real-value use.

## How the pieces fit

The Next.js page talks directly to Anvil at `127.0.0.1:8545` via viem. It selects one of three Anvil-controlled unlocked addresses; it does not use a wallet signature or authenticate a user. `MockUSDC` is a token ledger. `Escrow` holds tokens and tracks agreements. Each deployment points at a single immutable token. The node, balances and deployments are ephemeral unless separately persisted. `deployment.json` is generated locally and must match the running chain; a new chain requires redeployment and frontend rebuild/restart.

An ERC-20 balance is measured in integer base units. MockUSDC reports six decimals, so one mUSDC equals 1,000,000 base units. Approval grants an allowance; it is a separate transaction from funding and can remain if the second transaction fails. A transaction either completes all state changes or reverts them. A receipt shows whether it succeeded. A `view` call reads state without a transaction. `msg.sender` identifies the immediate caller; it is not a legal identity.

## State machine

`None → Funded → Delivered → Released` is the normal path. From `Funded`, expiry or seller cancellation goes to `Refunded`. From `Delivered`, seller cancellation goes to `Refunded`, timeout goes to `Released`, or either participant disputes before the review deadline: `Disputed → Resolved` by the arbiter. The terminal states do not transition again. Timeouts do not run themselves; someone must send a transaction. The exact deadline belongs to the timeout side of the boundary.

## MockUSDC functions

- `constructor()`: configures the token name and symbol. It does not fund anyone.
- `decimals()`: returns 6 for display and unit conversion; arithmetic still uses integers.
- `mint(to, amount)`: creates fake tokens for any address. Anyone can call it. This is intentionally unsafe for a real currency.
- Inherited OpenZeppelin ERC-20 functions include `balanceOf`, `transfer`, `approve`, `allowance` and `transferFrom`: they maintain the ledger and allowances. Their implementation comes from the pinned library, not this project.

## Escrow functions

- `constructor(token_)`: requires an address with code and stores it immutably. Code existing does not prove it is an honest or even conforming token.
- `create(seller, arbiter, amount, deliveryDeadline, termsHash)`: buyer supplies distinct nonzero counterparties, positive amount and nonzero terms hash, with a future deadline at most 365 days away. It assigns an ID, records `Funded`, calls `transferFrom`, verifies the exact incoming balance increase, and emits `Created`. Any failed check or transfer reverts the entire transaction, including ID and deal changes. Buyer must approve first.
- `markDelivered(id)`: only the seller, only while funded, and strictly before delivery deadline. Changes the state to `Delivered`, sets a two-day review deadline and emits `Delivered`. This is seller self-attestation, not proof of work.
- `release(id)`: only the buyer on a delivered deal. Moves the deal to `Released` and pays the full amount to the seller.
- `refundExpired(id)`: anyone may trigger this at or after the delivery deadline while still funded. The buyer receives all funds; the caller cannot redirect them.
- `claimAfterReview(id)`: anyone may trigger this at or after the review deadline while still delivered. The seller receives all funds. If disputed in time, the state check blocks this route.
- `cancelBySeller(id)`: only the seller, in `Funded` or `Delivered`, can voluntarily refund the buyer. Not available once disputed.
- `dispute(id)`: buyer or seller, only while delivered and strictly before review deadline, changes state to `Disputed`. No funds move. If the designated arbiter disappears, there is no recovery timeout.
- `resolve(id, buyerAmount)`: only the arbiter for a disputed deal; `buyerAmount` cannot exceed the deposit. Pays that amount to buyer and the remainder to seller. Arbiter cannot choose a third payout address but has complete discretion over the split.
- `_settle(...)`: private shared logic computes the split, updates the terminal state **before** external token transfers, and emits `Settled`. If a transfer reverts, all effects in this transaction revert. `nonReentrant` protects the public settlement entry points and creation against nested calls.
- Solidity also creates public getter functions for `token`, `REVIEW_PERIOD`, `nextId` and `deals(id)`. They disclose stored information; `termsHash` is not encryption. Guessable terms may be recovered by hashing guesses, and the original terms must be stored elsewhere.

## Trust boundaries and limitations

Only predictable, non-rebasing tokens with honest `balanceOf` and exact transfers are in scope. The incoming balance check rejects the tested fee-on-deposit token, but it cannot make an arbitrary token safe: outgoing fees, blacklists, pauses, rebases, callbacks and dishonest accounting can alter or freeze payouts. Tokens sent directly to the contract are not assigned to a deal and have no recovery function. Deadline behavior depends on chain timestamps and transaction inclusion. Anvil's unlocked accounts and RPC are deliberately insecure: loopback binding reduces network exposure but does not make untrusted browser content safe. No automatic keeper, authentication, privacy, legal enforcement, fee, upgrade, dispute appeal or independent arbitration guarantee exists.
