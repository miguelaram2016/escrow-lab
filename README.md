# Escrow Lab

Educational AzTech smart-contract escrow lab. **Local Anvil only. Fake money. Not audited. Not for real funds.** Version **v0.2** (phase 2B: security hardening and reliability) on branch `phase-2b-hardening`; the verified v0.1 baseline is commit `9e84ff4`.

> Local-only repository: no remote, nothing published. Publishing or deploying beyond localhost requires explicit approval.

## What you learn
- ERC-20 balances, approvals and `transferFrom` (approval and funding are distinct transactions).
- State machines, role-based authorization, events, block timestamps and hashing agreement terms.
- Foundry unit, fuzz and **model-based invariant** tests; hostile-token tests; mutation testing.
- Browser tests for a viem/Next.js front end (stale state, RPC failures, duplicate clicks, reloads).

Start with **[LEARN.md](LEARN.md)** (16 hands-on lessons using this very code) and **[ARCHITECTURE.md](ARCHITECTURE.md)** (every contract function explained).

## Quick start (Windows via Git Bash, Linux, macOS)
```bash
bash scripts/install-foundry.sh      # pinned Foundry 1.10.1, SHA-256 verified, into tools/foundry
bash scripts/install-deps.sh         # OpenZeppelin v5.4.0 + forge-std v1.9.7 at exact commits, then `npm ci`
export PATH="$PWD/tools/foundry:$PATH"
forge test                           # 55 tests
bash scripts/dev.sh                  # Anvil :8545 -> deploy -> Next.js http://127.0.0.1:3000
bash scripts/stop.sh                 # stop exactly what dev.sh started
bash scripts/verify_all.sh           # full verification, evidence in reports/
```
Details, troubleshooting and `cast` commands to inspect transactions and events: **[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)**.

## Safety rules
- The demo signs with Anvil's **public** accounts #0-#2. Never fund them on any real chain; never expose Anvil or the Next.js server beyond loopback.
- `scripts/deploy.sh` and the UI refuse non-loopback RPC URLs and any chain id other than 31337.
- No private keys, `.env` files or credentials belong in this repo. `web/.env.local` (generated, git-ignored) holds only public test addresses.

## First lab (still valid)
1. As buyer, enter terms and 100 mUSDC → **Approve & fund escrow** (two transactions; a sufficient existing allowance is reused).
2. As seller **Mark delivered**; as buyer **Approve & release**; the seller's balance rises by 100.
3. New agreement → deliver → buyer **Open dispute** → as arbiter **Resolve split** with 40 → buyer gets 40, seller 60.
4. New agreement with a 1-day window; move the local clock (`cast rpc evm_increaseTime 86400` then `evm_mine`) → **Refund expired** becomes available to anyone.
5. New agreement, deliver, move the clock 2 days → **Finalize after review** pays the seller; disputing is no longer possible.
Every one of these is automated in `web/e2e/escrow.spec.ts`.

## Contract design (unchanged from v0.1)
- Buyer funds a deal in one escrow transaction after approving. Three distinct non-zero participants; fixed token; no admin, upgrades or fees.
- Seller may deliver strictly before the deadline, or refund voluntarily. A missed deadline lets *anyone* refund the buyer.
- Buyer may release; either party may dispute strictly before the two-day review deadline; after it *anyone* may release to the seller.
- Only the designated arbiter resolves a dispute (buyer refund amount; remainder to seller). **Known flaw:** no timeout — see finding F-01 and the proposed fix.
- Terms are hashed, not stored. State is written before transfers; every token-moving entry point uses `nonReentrant` (`markDelivered`/`dispute` do not: no external calls); token support is limited (see [docs/TOKEN-POLICY.md](docs/TOKEN-POLICY.md)).

## Documents
| Document | Purpose |
|---|---|
| [RESULTS-v0.2.md](RESULTS-v0.2.md) | Measured results of phase 2B, what passed/failed/was skipped, next-phase recommendations |
| [docs/SECURITY-FINDINGS.md](docs/SECURITY-FINDINGS.md) | Severity-ranked findings register with provenance |
| [docs/THREAT-MODEL.md](docs/THREAT-MODEL.md) | Actors, assets, function-by-function review |
| [docs/DISPUTE-RECOVERY-DESIGN.md](docs/DISPUTE-RECOVERY-DESIGN.md) | **Proposal awaiting approval** — not implemented; ends with decisions + recommended answers |
| [docs/DISPUTE-POLICY-COMPARISON.md](docs/DISPUTE-POLICY-COMPARISON.md) | Existing proposal vs the nine preferred policies: complexity, gas, security, incentives |
| [docs/REMEDIATION-PLAN.md](docs/REMEDIATION-PLAN.md) | F-01 and R-1…R-5: regression tests and acceptance criteria |
| [docs/INDEPENDENT-REVIEW-RAW.md](docs/INDEPENDENT-REVIEW-RAW.md) | The independent reviewer's output with my disposition of each claim |
| [docs/FORMAL-AND-STRONGER-TESTING.md](docs/FORMAL-AND-STRONGER-TESTING.md) | Halmos, soak runs, SMTChecker, what else exists |
| [docs/TOKEN-POLICY.md](docs/TOKEN-POLICY.md) | Supported / unsupported token behaviour, with tests |
| [docs/DEPENDENCY-AUDIT.md](docs/DEPENDENCY-AUDIT.md) | npm advisories: path, exposure, fix |
| [RESULTS.md](RESULTS.md) | v0.1 baseline results (historical) |
| [HANDOFF.md](HANDOFF.md) | Agent/maintainer handoff |

## Layout
`src/` contracts · `test/` Foundry tests (+ `test/mocks/`) · `scripts/` deploy, dev/stop, verify, mutation, installers · `web/` Next.js UI (+ `web/e2e/` Playwright) · `docs/` · `reports/` generated evidence · `.github/workflows/ci.yml` (inactive until a remote exists).
