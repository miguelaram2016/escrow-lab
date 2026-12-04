> **SUPERSEDED / historical (v0.1 baseline).** Addresses now live in `web/.env.local`, not `web/lib/deployment.json`. See `RESULTS-v0.2.md`.

# Escrow Lab v0.1 — local verification results

## Scope and decision

Educational local prototype, **not independently audited and not fit for real money**. No public network, testnet, production deployment, real keys or repository publication was used. Independent reviewers could not run: their configured provider returned HTTP 429. This is a targeted review and test exercise, not a comprehensive audit, formal verification, or proof of safety.

## Environment and reproducibility

- Workspace: `D:/AI/Escrow-Lab`; local Git only, no remote configured.
- Windows Foundry/Anvil 1.10.1, local `tools/foundry`; official GitHub release ZIP SHA-256 `997c006ff3ba51f685886c1cb4d4a81eae3643b531ede0a1b84b312507f46d8e`, checked against GitHub release API digest before extraction. Solidity compiler 0.8.30.
- Solidity dependencies: OpenZeppelin Contracts v5.4.0 commit `c64a1edb67b6e3f4a15cca8909c9482ad33a02b0`; forge-std v1.9.7 commit `77041d2ce690e692d6e03cc812b57d1ddaa4d505`. Both are ignored local clones; recreate at those exact revisions. Frontend lockfile records resolved npm dependencies.
- Node 26.10.0, npm 11.19.1. Packages installed with `npm install --ignore-scripts --no-audit --no-fund`; no lifecycle scripts ran. Next build nevertheless succeeded.
- Loopback checks while running showed Anvil `127.0.0.1:8545` and Next dev `127.0.0.1:3000`. The browser can access localhost; loopback is not a security boundary against malicious local software or necessarily malicious browser pages. Stop local demo services when not needed, using their owning terminal/process manager; do not expose or reuse these accounts.

Example in Git Bash, from project root (start the first command in a separate terminal and leave it running; never point it at a real chain):

```bash
export PATH="/d/AI/Escrow-Lab/tools/foundry:$PATH"
anvil --host 127.0.0.1 --port 8545 --chain-id 31337
# Separate terminal:
export PATH="/d/AI/Escrow-Lab/tools/foundry:$PATH"
forge build
FOUNDRY_INVARIANT_RUNS=64 FOUNDRY_INVARIANT_DEPTH=64 forge test -vv
bash scripts/deploy.sh
cd web
npm ci --ignore-scripts
npm run typecheck
npm run build
node local-workflows.mjs
npm run dev
```

The script checks chain ID and contract bytecode but does not establish that a service is genuinely Anvil; use only a node you started yourself on loopback. It sends mock transactions and advances the local chain clock, so run it on a disposable chain. Deployment writes ignored `web/lib/deployment.json`. Restarting Anvil loses state; redeploy and restart/rebuild the frontend. Original README has cross-platform setup; its older `forge install --no-git` syntax may not apply to current Foundry. For a fresh checkout, clone dependencies into `lib` at the revisions above before building.

## Measured results

- `forge build`: passed. Compiler/linter warned about timestamp dependence, strict token-balance equality and the `uint64` timestamp cast. They are assumptions and design choices to review, not proof of exploitability.
- Final `forge test -vv`: **12 passed, 0 failed, 0 skipped** across 3 suites; the original fuzz test used 256 cases. See `foundry-results.log`.
- New security tests: fee-on-deposit causes a full revert and no ID/balance change; callback attempted a nested settlement and received OpenZeppelin's reentrancy-guard error; one refunded deal rejects repeat release/refund/review/resolve. This does not establish safety against all malicious token behavior.
- New stateful invariant: with standard MockUSDC and generated handler actions, escrow balance equals total funded/delivered/disputed liabilities. **64 runs, 4,096 handler calls**, zero handler-level reverts. Handler catches expected unsuccessful contract actions; zero reverts does not mean all generated actions succeeded. This excludes unsolicited token transfers and arbitrary/malicious tokens and is not exhaustive.
- `npm run typecheck`: passed. `npm run build`: passed; Next 15.5.29 generated the static routes successfully. Build updated `tsconfig.json` with suggested `allowJs` and `incremental` values.
- Deployed MockUSDC and Escrow to the local node. `web/local-workflows.mjs` issued real local transactions, checked receipts/state/balance deltas: create → deliver → release; 40/60 dispute resolution; expiry refund triggered by third party; review-expiry release; seller cancellation; unauthorized delivery and settlement replay reverted. Transaction hashes and block numbers: `workflow-results.log`. An earlier trial left one 100 mUSDC funded deal; the successful run therefore verified the contract balance returned to its starting baseline, not zero.
- Browser smoke test on the local Next page: buyer funded deal #7, seller marked delivered, buyer released; UI displayed `Released · 100 mUSDC`. The other flows were verified through real RPC transactions, **not** individually through the browser. Refresh races, reload, failed RPC, rapid role changes and transaction retry UI were not fully tested.

## Findings and limitations

1. **Arbiter liveness and trust:** a disputed deal has no timeout or appeal. An absent arbiter can lock funds indefinitely; an active arbiter controls the entire split. This is intentional in the current design, not a test failure.
2. **Token assumptions:** incoming fee transfers are rejected, but outgoing fees, transfer restrictions, rebases, malicious balance reporting and pauses can still break promised payout or solvency. Direct token transfers can become stranded. Fixed token address is not equivalent to safe token behavior.
3. **Local demo security:** the browser controls unlocked public Anvil accounts. The script's chain ID check alone cannot prove the remote node is disposable. Contract addresses and frontend deployment data become stale after restart.
4. **Frontend correctness risks, source inspection not confirmed by a race test:** async refreshes can return out of order after changing role or ID; an RPC/refresh failure after a successful transaction may look like a failed operation and invite duplicate retry; create uses two separate transactions and can leave an allowance. No idempotency mechanism. Contract checks still govern actual on-chain transitions.
5. **Dependency advisories:** `npm audit --omit=dev` reported 4 package entries (1 moderate, 3 high), including Next's PostCSS 8.4.31 and viem's ws 8.21.0. Registry advisory severity is not proof that this app reaches an affected code path; reachability was not established. No forced major-version upgrade or advisory suppression was applied. See GHSA-qx2v-qp2m-jg93, GHSA-6g55-p6wh-862q, GHSA-fxqj-rqcc-2cmp, GHSA-r28c-9q8g-f849 and GHSA-37g9-w4hg-h9qr.
6. **Terms and timestamps:** terms hash is public, not encrypted, and terms are not persisted. Seller self-attests delivery. Deadlines need an external transaction and depend on block timestamp/inclusion. The buyer must monitor the review window.
7. **Coverage gaps:** no full role/state/time cross-product, outgoing fee/false-return/paused/rebasing-token matrix, comprehensive invariant terminal-state replay, formal specification or external audit. Current stateful handler is bounded, catches expected failures and tests only its selected actors/actions.

## Recommended next phase, in order

1. Keep localhost-only. Design and test transaction UX for pending/confirmed/failed/unknown outcomes, stale refresh cancellation, role/ID switches and explicit residual allowance handling. Add automated browser tests for all flows and RPC failure/reload scenarios.
2. Write a threat model and explicit token compatibility policy. Add adversarial outgoing-token, failed-transfer atomicity, replay across every terminal state, actor and exact-boundary tests; improve invariant handler action/transition coverage and include unauthorized actors.
3. Decide documented arbitration recovery and monitoring model before writing code. Explore costs, incentives, identity, dispute evidence and legal/compliance with qualified counsel; do not silently introduce an admin key.
4. Resolve and re-audit pinned dependency advisories, assess reachability, and use supported tool/runtime versions. Introduce CI and reproducible dependency pinning without including binaries or local deployment artifacts.
5. Before any public testnet, request explicit approval, isolate configuration and require actual user-signed disposable test wallets. Before real-value or commercial use, require independent smart-contract audit, economic/threat modeling, key management, and legal/compliance review. Passing these tests is not authorization to deploy.
