# Escrow Lab

Educational AzTech smart-contract escrow prototype. Local Anvil only. No real funds, no mainnet deployment, no custody service. Tested locally as documented below; not independently audited or suitable for real funds.

## Windows workspace and results

The isolated AORUS workspace is `D:/AI/Escrow-Lab`. Foundry 1.10.1 is installed in `tools/foundry` rather than system-wide. The exact Solidity dependency revisions, measured results, risks, and reproducible local commands are in [RESULTS.md](RESULTS.md); the function-by-function Solidity walkthrough is in [ARCHITECTURE.md](ARCHITECTURE.md). The local Git repository has no remote; publishing requires separate approval.

The browser uses public, unlocked Anvil accounts and a hardcoded localhost RPC. This is a toy, not a wallet or secure custody architecture. The browser can control the local node; keep it isolated, and do not use real credentials or real funds.

## What you learn
- ERC-20 balances, approvals and `transferFrom` (approval and funding are distinct transactions).
- State machines, role-based authorization, events, block timestamps and hashing agreement terms.
- Contract tests, fuzz testing and frontend reads/writes through viem.

## Run locally (WSL2 recommended on Windows)
Install Node.js 22+, Python 3, Git and Foundry from https://getfoundry.sh/introduction/installation/ . Use the same WSL environment for Anvil and the frontend. Run these commands in the extracted project directory:

```bash
# Initialize a local repository so Foundry can install dependencies.
git init
forge install OpenZeppelin/openzeppelin-contracts@v5.4.0 --no-git
forge install foundry-rs/forge-std@v1.9.7 --no-git
forge build
forge test -vvv
```

Terminal 1 (keep running; bind only to loopback):

```bash
anvil --host 127.0.0.1 --chain-id 31337
```

Terminal 2:

```bash
bash scripts/deploy.sh
cd web
npm install
npm run typecheck
npm run build
npm run dev
```

Open http://localhost:3000. The script uses the first three default Anvil unlocked accounts. Do not change the default Anvil mnemonic for this demo; these accounts are public test accounts, not secure wallets. Never fund them on a public chain. Do not expose Anvil to a LAN, tunnel, or the internet. The deployment script writes the ABI-compatible addresses to `web/lib/deployment.json`; rerun it after restarting a fresh Anvil node. If port 3000 is busy use the port printed by Next.js. Dependencies are not vendored; an npm lockfile should be generated and committed after successful installation.

## First lab
1. Choose buyer, enter terms and 100 mUSDC, click Approve & fund escrow. This sends two transactions; if funding fails after approval, the allowance may remain until changed. The escrow does not have a separate arbitrary transfer method.
2. Switch to seller, mark delivered. Switch to buyer, approve and release. Confirm seller balance increases by 100.
3. Create another agreement. Mark delivered, dispute as buyer, switch to arbiter and resolve by refunding 40 mUSDC; the seller receives 60.
4. Create a new agreement with a one-day deadline. Before delivery, in a separate terminal run `cast rpc evm_increaseTime 86400 --rpc-url http://127.0.0.1:8545` and `cast rpc evm_mine --rpc-url http://127.0.0.1:8545`. Refresh; refund expired. These commands change the local chain clock only.
5. Create a new agreement, deliver, increase local time by 172800 seconds and mine. Refresh; finalize after review.

## Contract design
- Buyer creates and funds a deal in one escrow transaction after approval.
- Three distinct nonzero participant addresses; fixed token; no global admin, upgrades or protocol fee.
- Seller may deliver strictly before deadline, or voluntarily refund before dispute. A missed delivery deadline permits anyone to trigger a refund, paid only to the buyer.
- Buyer can approve delivery and release funds. Either participant can dispute strictly before the two-day review deadline. After that deadline anyone may trigger release to the seller.
- Only the designated arbiter resolves a disputed deal, specifying the buyer refund; the balance goes to the seller. The arbiter cannot pay itself via resolution. No automatic dispute timeout is implemented: if the arbiter disappears, funds may be stuck indefinitely.
- Terms are hashed, not stored in plaintext. A hash does not prove that work was done, prevent guessing low-entropy text or establish legal enforceability. Participants must preserve the exact terms separately. The demo UI does not yet persist terms or allow custom participants.
- Funds transfer after state is updated, using OpenZeppelin SafeERC20 and ReentrancyGuard. This design assumes a standard non-rebasing token with predictable transfers. Do not substitute arbitrary tokens.
- Deadlines require someone to send a transaction; contracts do not wake up by themselves. Delivery is self-attested by seller. The review window requires the buyer to monitor it.

## Acceptance gate before calling this runnable
- `forge build` and `forge test -vvv` pass; add stateful invariant testing for escrow liabilities, nonstandard token tests and adversarial/reentrancy tests.
- `npm install`, `npm run typecheck`, `npm run build` pass; review resolved versions and advisories, commit lockfile.
- Run all five labs in browser and verify receipts, balances and role/state guards. Test page reload, rapid role changes, failed RPC and failed transactions.
- Only after these checks, consider a separate Sepolia testnet configuration with user-signed wallet transactions and test assets. Never reuse local account credentials. No real-value deployment without independent security review and legal/compliance assessment.

## Files
`src/` contracts; `test/` Foundry tests; `scripts/deploy.sh` local deploy; `web/` Next.js interface. No database or private keys needed. The generated deployment file and dependency folders are ignored.
