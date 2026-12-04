# Agent handoff — Escrow Lab

Standing rules (from the project brief): work only in this directory; never touch unrelated projects, agent configs or production services; localhost and disposable Anvil accounts only; no mainnet, real funds, paid providers or real keys; **ask before publishing a repository or deploying anywhere beyond localhost**; report passed/failed/skipped/unverified honestly; never claim audit completion.

## State (phase 2B, branch `phase-2b-hardening`, baseline `9e84ff4`)
Read `RESULTS-v0.2.md` first (measured numbers), then `docs/SECURITY-FINDINGS.md`, `docs/DISPUTE-RECOVERY-DESIGN.md`, `LEARN.md`.

- Contracts `src/Escrow.sol`, `src/MockUSDC.sol` are **unchanged** from the baseline on purpose: the dispute-settlement policy change is blocked until Miguel approves a design (open decisions are listed at the end of the design doc).
- Everything else for phase 2B is done: tests (55 Foundry incl. model-based invariants, 20 Playwright browser tests), mutation check, Slither, coverage/gas reports, npm advisories cleared, dev/stop/verify scripts, CI file (never run on GitHub), docs, LEARN.md, bundles (`dist/`).

## Live stack
`bash scripts/dev.sh` / `bash scripts/stop.sh` (Anvil :8545, Next :3000). The e2e suite uses its own :8546/:3100 and does not touch it. `web/.env.local` is generated; restart both halves together.

## Next steps (in order)
1. Miguel answers the 5 decisions at the end of `docs/DISPUTE-RECOVERY-DESIGN.md`.
2. Implement the approved subset (arbitration window + fallback, propose/accept settlement, pull payments) test-first; extend `ModelHandler._model` *before* the contract change; re-run `scripts/mutation_check.py` (add mutants for the new rules).
3. Update the UI (new states/buttons) and `web/lib/chain.ts` ABI; add e2e for each new path; update LEARN.md lesson 16 and ARCHITECTURE.md.
4. Only then consider remote hosting (needs approval), then a Sepolia configuration with user-signed wallets. No real-value use without an independent human audit and legal review.

## Gotchas learned
- `forge`/`anvil` live in `tools/foundry` (git-ignored; reinstall with `scripts/install-foundry.sh`). `scripts/mutation_check.py` edits `src/Escrow.sol` in place and restores it; never run it concurrently with other forge commands.
- Windows git-bash: use LF scripts (`.gitattributes`); `taskkill` needs `MSYS2_ARG_CONV_EXCL="*"`; background jobs need their stdio redirected or callers hang.
- viem's `waitForTransactionReceipt` waits for a new block; Anvil without `--block-time` mines none, so the UI polls receipts itself.
- `next dev` rewrites `web/next-env.d.ts`/`tsconfig.json`; the e2e build dir is `.next-e2e` (git-ignored).
- External LLM reviewer (MiniMax subagent) hit quota (HTTP 429) once; not a human audit either way.
