# Mutation check results

20 hand-written mutants; killed = at least one test failed.

| Mutant | Result | Caught by |
|---|---|---|
| deliver boundary >= -> > | KILLED | invariant_matchesReferenceModel, testDeliveryDeadlineBoundary, testFuzzDeliverXorRefund, testRefundAtDeadline |
| refund boundary < -> <= | KILLED | invariant_matchesReferenceModel, testDeliveryDeadlineBoundary, testFuzzDeliverXorRefund, testRefundAtDeadline |
| claim boundary < -> <= | KILLED | testBlacklistedSellerFreezesReleaseUntilUnblocked, testFuzzDisputeXorClaim, testNoRefundPathAfterDeliveryClaimPaysSellerInFull, testReviewDeadlineExactSecondOnlyClaimWorks |
| dispute boundary >= -> > | KILLED | invariant_matchesReferenceModel, testFuzzDisputeXorClaim, testReviewDeadlineExactSecondOnlyClaimWorks, testReviewTimeout |
| release: drop buyer check | KILLED | invariant_matchesReferenceModel, testAuthorizationMatrix, testTwoBuyersSameSellerIndependentDeals, testUnauthorizedActions |
| resolve: drop arbiter check | KILLED | invariant_matchesReferenceModel, testAuthorizationMatrix, testDisputedFundsLockedForeverIfArbiterSilent, testFuzzDisputeSplit |
| resolve: drop split bound | KILLED | testFuzzDisputeSplit, testResolveBoundaries |
| markDelivered: drop seller check | KILLED | invariant_matchesReferenceModel, testAuthorizationMatrix, testUnauthorizedActions |
| cancelBySeller: allow Disputed | KILLED | invariant_matchesReferenceModel, testDisputedFundsLockedForeverIfArbiterSilent, testOrderingDisputeVsSellerCancel, testSellerCannotCancelAfterDispute |
| refundExpired pays seller | KILLED | invariant_matchesReferenceModel, testRefundAtDeadline |
| create: drop deposit-delta check | KILLED | testFeeDepositRevertsAtomically, testFeeOnTransferTokenRejectedAtDeposit, testShrinkingBalanceTokenRevertsAtomically |
| settle: pay seller full amount | KILLED | invariant_matchesReferenceModel, invariant_solvencyAndNoLeak, testCallbackCannotReenterSettlement, testCannotReplayAnyTerminalSettlement |
| settle: state written after transfers + guards off | KILLED | testCallbackCannotReenterSettlement, testHookSellerCannotReenterOnRelease |
| dispute: allow arbiter | KILLED | invariant_matchesReferenceModel, testAuthorizationMatrix |
| create: allow zero terms hash | KILLED | testCreateRejectsEveryInvalidInput |
| create: allow seller == buyer | KILLED | testInvalidInput |
| claim: also from Disputed | KILLED | invariant_matchesReferenceModel, testDisputedFundsLockedForeverIfArbiterSilent, testFuzzDisputeSplit |
| review period 2d -> 1d | KILLED | testReviewPeriodIsExactlyTwoDays |
| max deadline 365d -> 3650d | KILLED | testCreateDeadlineBoundaries |
| remove nonReentrant from release (equivalent mutant) | SURVIVED |  |

**Killed 19 / 20.** Surviving: remove nonReentrant from release (equivalent mutant).
