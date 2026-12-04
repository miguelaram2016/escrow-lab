# Development guide

Everything is local. Nothing in this repo needs a key, an account, or a network service beyond `127.0.0.1`.

## 1. Toolchain (pinned)

| Tool | Version | How it is pinned |
|---|---|---|
| Foundry (forge/anvil/cast) | 1.10.1 (`7c15a1d`) | `scripts/install-foundry.sh` verifies the release archive's SHA-256 before extracting into `tools/foundry/` |
| Solidity | 0.8.30 | `foundry.toml` `solc_version` |
| OpenZeppelin Contracts | v5.4.0 @ `c64a1edb67b6e3f4a15cca8909c9482ad33a02b0` | `scripts/install-deps.sh` (refuses if the tag moves) |
| forge-std | v1.9.7 @ `77041d2ce690e692d6e03cc812b57d1ddaa4d505` | same |
| Node.js | CI/`.nvmrc`: 22; developed on 26.10.0 | `engines: >=22` |
| npm packages | exact versions in `web/package.json` + `package-lock.json` | `npm ci --ignore-scripts` |
| Next / React / viem / TypeScript / Playwright | 15.5.29 / 19.3.1 / 2.58.10 / 5.9.3 / 1.65.2 | exact |
| Slither | 0.11.6 | `uv venv tools/venv && uv pip install slither-analyzer==0.11.6` (optional) |

**Node 22 verified:** `.nvmrc`/CI say 22; I ran typecheck, `next build` and a viem import under Node **22.23.5** (obtained locally via `npm install node@22` in a scratch directory) and everything passed; the project is otherwise developed on 26.10.0. The Playwright e2e suite itself ran only on 26.10.0.

Not pinned by hash: Node itself and the CI action versions (`actions/*@v4`, `foundry-toolchain@v1`). Pin to commit SHAs before this runs anywhere that matters.

## 2. Fresh machine

```bash
bash scripts/install-foundry.sh     # or install Foundry 1.10.1 yourself and put it on PATH
bash scripts/install-deps.sh        # Solidity libs at exact commits + `npm ci`
```

Windows: use Git Bash. All scripts are LF (`.gitattributes`); CRLF breaks them.

## 3. Start / stop the local stack

```bash
bash scripts/dev.sh     # Anvil 127.0.0.1:8545 -> deploy -> Next.js 127.0.0.1:3000
bash scripts/stop.sh    # stops exactly what dev.sh started (via .run/*.pid)
```

- `dev.sh` writes `web/.env.local` (git-ignored) with the freshly deployed addresses. **Restarting Anvil wipes the chain**, so always use `stop.sh` then `dev.sh`; do not restart only one half.
- Logs: `.run/anvil.log`, `.run/web.log`.
- The UI refuses non-loopback RPC URLs and the wrong chain id; `scripts/deploy.sh` refuses non-loopback RPCs and chain ids other than 31337.
- The e2e suite uses its **own** chain and server (Anvil `:8546`, Next `:3100`, build dir `.next-e2e`) so it never disturbs a running demo.

## 4. Verify everything

```bash
bash scripts/verify_all.sh          # build, tests, coverage, gas, slither, web typecheck/build, npm audit, 20 browser tests
python scripts/mutation_check.py    # ~10 min: breaks Escrow.sol 20 ways, checks the tests notice (restores the file afterwards)
FOUNDRY_PROFILE=deep forge test     # long fuzz/invariant soak (10k fuzz runs, 1000 x 300 invariant)
cd web && npx playwright test --headed -g "Lab 1"   # watch a browser test run
E2E_BROWSER=firefox npx playwright test              # also: webkit | chromium | chrome (default). First: npx playwright install firefox webkit
E2E_ALL=1 FORMAL=1 bash scripts/verify_all.sh        # adds Firefox + WebKit + Halmos symbolic checks
bash scripts/test_lifecycle.sh                         # start/stop reliability: 3 cycles, double stop, stale PIDs after a hard kill, busy port
bash scripts/verify_formal.sh                          # Halmos (see docs/FORMAL-AND-STRONGER-TESTING.md)
```
Evidence is written to `reports/`. Do not run `mutation_check.py` and `verify_all.sh` at the same time (the first edits `src/Escrow.sol` in place).

## 5. Inspecting transactions and events (all commands verified against the local stack)

```bash
export PATH="$PWD/tools/foundry:$PATH"; set -a; . web/.env.local; set +a
R=$NEXT_PUBLIC_RPC_URL; E=$NEXT_PUBLIC_ESCROW; T=$NEXT_PUBLIC_TOKEN

# current state of deal 1 (tuple order = buyer, seller, arbiter, amount, deliveryDeadline, reviewDeadline, termsHash, state)
cast call $E 'deals(uint256)(address,address,address,uint256,uint64,uint64,bytes32,uint8)' 1 --rpc-url $R
# state codes: 0 None, 1 Funded, 2 Delivered, 3 Disputed, 4 Released, 5 Refunded, 6 Resolved

# balances
cast call $T 'balanceOf(address)(uint256)' $NEXT_PUBLIC_SELLER --rpc-url $R

# events, decoded (the signature MUST include the `indexed` keywords, or decoding fails)
cast logs --rpc-url $R --address $E --from-block 0 --to-block latest \
  'Created(uint256 indexed id,address indexed buyer,address indexed seller,address arbiter,uint256 amount,uint64 deliveryDeadline,bytes32 termsHash)'
cast logs --rpc-url $R --address $E --from-block 0 --to-block latest \
  'Settled(uint256 indexed id,uint8 state,uint256 buyerAmount,uint256 sellerAmount)'

# one transaction: receipt, input, and a full call trace (every internal call, transfer and event)
cast receipt <txhash> --rpc-url $R
cast tx      <txhash> --rpc-url $R
cast run     <txhash> --rpc-url $R

# decode a revert selector, or find a selector for an error name
cast sig 'WrongState()'                       # 0xde4168ba
cast decode-error 0xde4168ba --sig 'WrongState()'
```
Custom-error selectors: `InvalidInput b4fa3fb3`, `Unauthorized 82b42900`, `WrongState de4168ba`, `WrongTime 28d77164`, `IncorrectDeposit d6584c7c`.

Move the local clock (affects only your own Anvil):
```bash
cast rpc evm_increaseTime 86400 --rpc-url $R && cast rpc evm_mine --rpc-url $R
```
In the UI, buttons are enabled by *simulating* each action against the **next** block, so an expired-deadline action lights up as soon as the clock is moved, even before a block is mined.

In the browser: the "03 / LIFECYCLE" panel lists recent transactions with hash, block and a status of `pending`, `confirmed`, `reverted` or `unknown`. Pending hashes survive a page reload (localStorage key `escrow-lab:pending-txs`).

## 6. CI

`.github/workflows/ci.yml` runs three jobs: **contracts** (build, test, coverage, gas, Slither `--fail-medium`), **web** (`npm ci`, build, typecheck, `npm audit --omit=dev --audit-level=high`), **e2e** (Foundry + Playwright Chromium). It is **inactive**: the repository has no remote and publishing needs explicit approval. It has never executed on GitHub's runners; I validated its commands locally only (see RESULTS-v0.2).

## 7. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| UI says "No deployment configured" | `web/.env.local` missing: run `scripts/dev.sh` (or `deploy.sh` then restart Next) |
| UI says "Cannot reach the local RPC" | Anvil stopped. `stop.sh` then `dev.sh` |
| UI says "Wrong network: chain N" | Something other than Anvil 31337 is on the RPC port |
| Contract addresses look stale after restarting Anvil | Chain was wiped; redeploy via `stop.sh`/`dev.sh` |
| `forge`/`anvil` not found | `export PATH="$PWD/tools/foundry:$PATH"` |
| Port 3000/8545 already in use | Another stack is running; `bash scripts/stop.sh` (only stops what dev.sh started) |
| `npm ci` fails with "file in use" on Windows | A dev server still holds `node_modules`; stop it first |
