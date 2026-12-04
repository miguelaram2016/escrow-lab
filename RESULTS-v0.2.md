# Escrow Lab v0.2 — Phase 2B results (security hardening and reliability)

Branch `phase-2b-hardening`, baseline `9e84ff4` (v0.1). Date 2026-12-04. All numbers below were produced by `scripts/verify_all.sh` (evidence in `reports/`) unless marked otherwise. **Local only; fake money; no repository published; nothing deployed beyond 127.0.0.1.**

## 1. Bottom line
- The contracts are **unchanged** (deliberately): the dispute-settlement policy change is blocked on your approval. Everything around them was hardened and measured.
- **One High finding remains open by design: F-01** (plus two Medium design points R-4/R-5 from the independent review) — disputed funds lock forever if the arbiter never acts. It is now *demonstrated by a test*, and a fix is *designed but not implemented*.
- Passed: 55 Foundry tests, 20 browser tests, Slither (0 Medium/High), 0 npm advisories, 100% contract coverage, 19/20 mutants killed (the 20th is provably equivalent).
- Not passed / not done: no human audit, no independent review of substance yet (see §8), CI never ran on a runner, browser tests only in Chrome, no formal verification.

## 2. Scoreboard
| Area | Result | Evidence |
|---|---|---|
| `forge build` (solc 0.8.30) | **PASS** | `reports/forge-build.txt` |
| `forge test` | **PASS — 55 / 55** (0 failed, 0 skipped) in 5 suites | `reports/forge-test.txt` |
| Fuzz tests | 4 tests × **1,000 runs** each (was 256 × 1) | same |
| Invariant campaign | 5 model invariants × 256 runs × 128 depth = **32,768 random calls per invariant**, 0 violations, 0 handler reverts | same |
| Coverage (`forge coverage`) | `Escrow.sol` **100%** lines (57/57), statements (99/99), branches (23/23), functions (10/10); `MockUSDC.sol` 100% | `reports/coverage.txt` |
| Gas | `create` ≈ 233k, `markDelivered` ≈ 36k, `dispute` ≈ 33k, `release` ≈ 52k, `cancelBySeller` ≈ 57k, `refundExpired` ≈ 44k (success-path medians, unit suite); Escrow runtime 4,060 B (24,576 B limit), deployment ≈ 979k gas | `reports/gas-report-unit.txt`, `reports/gas-report.txt` |
| Slither 0.11.6 (102 detectors) | **0 High / 0 Medium**; 5 Low `timestamp` (accepted, F-07) | `reports/slither.txt`, `.json` |
| Mutation check (run on the final `src/`; 50 tests at the time, one coverage test added afterwards) | **19 / 20 killed**; survivor = `nonReentrant` on `release`, an *equivalent mutant* (state is written before transfers, so re-entry already fails) | `reports/mutation-results.md` |
| `npm audit` | **0 vulnerabilities** (baseline: 4 entries, 1 moderate + 3 high) | `reports/npm-audit*.txt` |
| Web `typecheck`, `build` | **PASS** | `reports/web-typecheck.txt`, `web-build.txt` |
| Playwright browser tests (Chrome) | **PASS — 20 / 20** in ~42 s, isolated chain `:8546` + server `:3100` | `reports/e2e.txt` |
| Start/stop scripts | `dev.sh` → Anvil+deploy+Next up (HTTP 200, chain 31337); `stop.sh` → both down and ports closed (**verified by hand**, not in an automated test) | session |
| CI workflow | **Written; never executed** on GitHub runners (no remote). Commands were run locally | `.github/workflows/ci.yml` |

## 3. What changed (commits on the branch)
| Commit | Content |
|---|---|
| `e76045c` | Dependency fixes: viem 2.58.10 (→ ws 8.23.1), `postcss` override 8.5.34, exact pins |
| `b195412` | Test suite: hardening (42), model-based invariants, hostile-token mocks |
| `8924c49` | UI rewrite for reliability + env-based config + 20 Playwright tests |
| `2ef1cb4` | Toolchain installers, dev/stop scripts, mutation checker, CI file, dispute design proposal |
| (this phase's later commits) | docs, LEARN.md, findings register, verification script, bundles tooling |

## 4. Objectives mapped to results
1. **Isolated workspace** — `D:\AI\Escrow-Lab`, own git branch; tools local to `tools/` (git-ignored); no global installs; no other project touched.
2. **Security assessment** — threat model + function-by-function review (`docs/THREAT-MODEL.md`), Slither, findings register (`docs/SECURITY-FINDINGS.md`) with provenance tags: **[A]** automated, **[S]** self-review, **[T]** test evidence, **[I]** independent LLM subagent.
3. **Dispute recovery design** — four options compared with incentive/attack analysis and a recommendation; **no code changed** (`docs/DISPUTE-RECOVERY-DESIGN.md`).
4. **Contract hardening** — multi-deal concurrency, conservation, terminal immutability, authorization matrix, exact-second boundaries and both orderings of every race, six hostile/odd token behaviours, ERC-777-style callbacks into buyer and seller contracts, donations, fuzz/invariants, coverage + gas reports, token policy (`docs/TOKEN-POLICY.md`).
5. **Dependency security** — all four advisory entries analysed (path, runtime reachability, fix); no `npm audit fix --force` (`docs/DEPENDENCY-AUDIT.md`).
6. **Frontend reliability** — rewritten; each listed scenario has a browser test: account switching, rejection, reverted tx, RPC failure, duplicate submission, reload during pending, stale state, wrong network, unauthorized actions, deadline transitions.
7. **Developer experience** — pinned toolchain table, hash-verified Foundry installer, exact-commit Solidity deps, one-command start/stop, `verify_all.sh`, CI file, `cast` inspection guide (`docs/DEVELOPMENT.md`).
8. **Education** — `LEARN.md` (16 lessons with exercises tied to real lines) and updated `ARCHITECTURE.md`.
9. **Bundles** — `dist/` (§9).

## 5. What the work actually found (honest list)
These are things that were wrong or weak, found *by* the new checks:
1. **Real UI bug, found by the first browser run:** after a page reload, a transaction stayed `pending` forever. Cause: viem's `waitForTransactionReceipt` waits for a *new block*, and a quiet Anvil never mines one. Fix: poll the receipt directly. (Evidence: `reports/history/…failed….log`, then 20/20.)
2. **Test-suite gap found by mutation testing:** changing the 2-day review period to 1 day *survived* until `testReviewPeriodIsExactlyTwoDays` was added.
3. **Weak browser tests found by mutating the UI:** the "out-of-order replies" test passed even with both race guards deleted (it only checked the final state). It now samples the screen throughout the window and fails when the guards are removed. The two duplicate-submission layers are redundant with each other (disabled button *and* a ref lock); the test only fails when *both* are removed — defence in depth, not a bug.
4. **Tooling bugs fixed:** `dev.sh` hung callers (background job inheriting a pipe) and `stop.sh` missed the real server PID on Windows (now stops via recorded PID plus port lookup, only for processes it started).
5. **Contract findings** F-01…F-11 — none are new code defects; they are design limits made visible and, where possible, reproducible by tests.

## 6. Verified vs assumed
| Claim | Status |
|---|---|
| Contract matches the model for 32k random calls/run, 19/20 mutants caught | **Verified** (mechanical) |
| No re-entrancy path with the tested hook token | **Verified for that token**; arbitrary malicious tokens are *not* covered |
| 100% coverage means correct | **No** — coverage shows lines executed, not that assertions are sufficient (hence mutation testing) |
| `npm audit` 0 ≠ safe | `npm audit` knows only published advisories |
| postcss override is harmless | **Assumed:** builds, dev server, 20 e2e pass; Next also vendors its own PostCSS and I did not establish which copy runs |
| UI works in browsers other than Chrome | **Unverified** |
| CI workflow works on GitHub | **Unverified** (never run); action versions unpinned by SHA |
| Node 22 compatibility | **Unverified:** developed and tested on Node 26.10.0; CI/`.nvmrc` say 22 |
| Windows-specific script behaviour on Linux/macOS | **Unverified**; scripts use portable constructs but only ran on Windows (Git Bash) |
| Browser tests prove the on-chain rules | They prove the UI reflects the chain; the rules are proven by Foundry tests |

## 7. Skipped / not done
Formal verification and symbolic execution; external fuzzers (Echidna/Medusa); Mythril; testnet; wallet-signature flow (UI still uses unlocked Anvil accounts by design); implementation of any dispute change (awaiting approval); human audit; legal/compliance; Firefox/Safari tests; screenshot/visual regression; accessibility audit (the UI uses labelled inputs and `role=status/alert`, but no axe scan was run).

## 8. Independent review
- **Phase 2A attempt:** failed instantly with a provider quota error (HTTP 429, MiniMax). Not retried in a loop.
- **Phase 2B attempt:** completed. One read-only MiniMax-M3.1-Flash subagent (an LLM, **not a human auditor**; static reading only, ~92 min) returned 7 findings and 5 documentation errors. I re-checked every claim: **5 reproduced or confirmed** (tests added: fee-on-top drain, Panic-instead-of-IncorrectDeposit, mid-deposit `markDelivered`, no buyer refund after delivery), 1 narrowed (the mid-deposit re-entry requires the *buyer* to name the token as seller), 1 overlaps an existing finding, 1 is a design point (buyer picks the arbiter). **All 5 documentation errors were real and are fixed**, including a dangling reference to a non-existent finding "F-19". Details: `docs/SECURITY-FINDINGS.md` section R-1…R-5.
- Claude and ChatGPT reviews are prepared (bundle + brief) but **not performed by me**; they need you to upload the bundle.

## 9. Bundles (`dist/`, git-ignored)
Built from committed `HEAD` by `python scripts/make_bundles.py` (refuses to run on a dirty tree; secret/path scan fails the build). Hashes are in `dist/BUNDLE-HASHES.txt` (they cannot live inside the bundle they describe).

| File | Content |
|---|---|
| `dist/escrow-lab-v0.2-source.zip` | Source only: contracts, tests, web source + lockfile, scripts, docs. No `node_modules`, `lib/`, `tools/`, `.env*`, reports, build output |
| `dist/escrow-lab-v0.2-review.zip` | Source + `reports/` evidence + `REVIEW-BRIEF.md` (what to attack, known issues, prompt) + v0.1 evidence logs |
| `dist/ESCROW-LAB-REVIEW-FLAT.md` | The key review material as one markdown file for chat UIs with file-count limits |

**Clean-room proof:** `bash scripts/verify_clean_room.sh` unpacks the source zip into an empty directory, installs pinned dependencies from scratch, and passed (55 Foundry tests, web `build` and `typecheck`). It found a real bug on its first run: `web/lib/chain.ts` had been silently excluded from git since v0.1 because `.gitignore` said `lib/` (fixed to `/lib/`). The e2e suite was *not* repeated inside the clean room.

## 10. Recommendations for the next phase
1. **Decide the dispute policy** (5 questions at the end of `docs/DISPUTE-RECOVERY-DESIGN.md`). F-01 is the only High; everything else waits on it because pull payments, the arbitration window and mutual settlement all rewrite `_settle`.
2. **Implement test-first:** extend `ModelHandler._model` with the new rules, watch the invariants fail, then change the contract; add mutants for each new rule to `mutation_check.py`.
3. **Get a real second pair of eyes:** send `dist/escrow-lab-v0.2-review.zip` (+ the flat file) to Claude and ChatGPT using the brief, *and* plan a human review before any value is at stake. Compare their findings against the register; track disagreements.
4. **Pin CI by SHA** and run it once (needs a remote → needs your approval); decide Node 22 vs 24 and test it.
5. **Wallet model** before testnet: replace unlocked accounts with user-signed transactions (wagmi/viem wallet client + injected wallet), a separate Sepolia config, and tests with a mock EIP-1193 provider.
6. **Product questions that change the contract:** arbiter compensation/bonds, per-deal fee, multiple milestones, allowed-token list, notifications for the buyer's review window (F-04).
7. **Small safe wins:** reorder `Deal` so `state` shares the deadlines' slot (−21,972 gas per `create`, measured; changes the `deals()` ABI order, so update the UI together); constructor token sanity check (F-10).
8. **Keep the lab honest:** commit `reports/` on each release; re-run `mutation_check.py` after every contract edit.
