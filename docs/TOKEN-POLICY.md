# Token policy: what Escrow supports

`Escrow` holds ONE immutable ERC-20 per deployment. It is written for **plain, non-rebasing, non-fee, non-pausable, non-blacklisting tokens that return `bool` or nothing** (e.g. OpenZeppelin `ERC20`, MockUSDC). Each row below is backed by a test in `test/EscrowHardening.t.sol` unless marked "not tested".

| Behaviour | Supported? | What happens | Evidence |
|---|---|---|---|
| Standard ERC-20 (returns `true`) | **Yes** | Full lifecycle works | `EscrowTest`, invariants |
| `transfer`/`transferFrom` return nothing (USDT-style) | **Yes** | OpenZeppelin `SafeERC20` accepts it | `testNoReturnValueTokenFullFlowWorks` |
| Fee on transfer (deposit side) | **Rejected safely** | `create` reverts `IncorrectDeposit`; no id consumed, no funds move | `testFeeOnTransferTokenRejectedAtDeposit`, `testFeeDepositRevertsAtomically` |
| Fee only on payouts (escrow → payee) | **Unsupported, NOT detected** | Deposit looks fine; the payee silently receives less (finding F-05) | `testOutgoingFeeTokenShortsRecipient` |
| Returns `false` instead of reverting | **Safe failure** | `SafeERC20FailedOperation`; settlement reverts, state unchanged | `testFalseReturningTokenRevertsSettlementAtomically` |
| Blacklist / freeze (USDC-style) on a party | **Unsupported — funds freeze** | Settlement reverts atomically; funds stay held until unblocked; one blocked payee blocks the whole settlement (F-02) | `testBlacklistedSellerFreezesReleaseUntilUnblocked`, `testBlacklistedBuyerBlocksRefundButArbiterCanPaySellerOnly` |
| Callback tokens (ERC-777-style hooks to recipients) | **Not recommended; re-entrancy contained** | Hooks cannot double-pay: state is written before transfers and entry points are `nonReentrant` | four `testHook*` tests |
| Unsolicited transfers / "donations" to the escrow | **Harmless but unrecoverable** | Deposit check is delta-based, payouts use the stored amount; surplus stays forever (F-06) | `testDonationBeforeCreateDoesNotBreakDeposit`, `testDonationCannotChangePayouts`, invariant `solvencyAndNoLeak` |
| Rebasing / elastic-supply tokens | **Unsupported** | Balances change without transfers; liabilities and balance can diverge. **Not tested.** | — |
| Pausable tokens | **Unsupported** | Behaves like a freeze while paused. Not tested separately (same mechanism as blacklist). | — |
| Tokens with `decimals() != 6` | Works; UI assumes 6 | The contract is decimals-agnostic; `web/` hardcodes 6 | not tested |
| Upgradeable-proxy tokens | **Unsupported** | The token owner can change transfer semantics after deployment | not tested |
| Token address with no code | **Rejected** | Constructor reverts `InvalidInput` | `testConstructorRejectsNonContractToken` |
| An address with code that is not an ERC-20 | **Accepted (gap)** | Constructor only checks `code.length`; calls would revert later | not tested (F-19) |

## Rules of thumb
1. Pick the token yourself and verify its source; do not let counterparties choose it (the token is fixed per deployment — good).
2. Anything an admin can pause, blacklist, upgrade or tax can break settlement. For real value, restrict deployments to an allow-list and have an independent review of that token.
3. These tests prove the *stated* behaviours of *these* mock tokens. They are not a proof about every real token.
