# Dependency security audit (npm) — 2026-12-04

Scope: `web/` production + dev dependencies. Tool: `npm audit` (registry advisory database) plus manual dependency-path and reachability analysis.
Baseline (commit `9e84ff4`): `npm audit --omit=dev` → **4 entries (1 moderate, 3 high)**. After this phase: **0 vulnerabilities** (`reports/npm-audit.txt`, `reports/npm-audit-all.txt`).

## The four entries

| # | Package (installed) | Severity | Advisories | Dependency path | Direct? |
|---|---|---|---|---|---|
| 1 | `next` 15.5.29 | moderate | inherits postcss | `escrow-lab-web → next` | yes |
| 2 | `postcss` 8.4.31 | high | GHSA-qx2v-qp2m-jg93 (XSS via unescaped `</style>` in stringify output, CVSS 6.1), GHSA-6g55-p6wh-862q (arbitrary file read via attacker-controlled `sourceMappingURL`, 7.5), GHSA-fxqj-rqcc-2cmp (incomplete fix of the previous, `from` unset), GHSA-r28c-9q8g-f849 (path traversal in previous-source-map auto-loading, 7.5) | `escrow-lab-web → next → postcss` | no (exact-pinned by Next) |
| 3 | `viem` 2.58.8 | high | inherits ws | `escrow-lab-web → viem` | yes |
| 4 | `ws` 8.21.0 | high | GHSA-37g9-w4hg-h9qr (memory-exhaustion DoS via unbounded automatic pong responses; affects `>=8.0.0 <8.23.0`, CVSS 7.5) | `escrow-lab-web → viem → ws` (also via `isows`) | no |

## Runtime exposure assessment (what an attacker could actually reach here)

| Entry | Where the code runs | Attacker-controlled input? | Assessment |
|---|---|---|---|
| ws | Only used by viem's **WebSocket transport**. This app creates `http()` transports only (`web/lib/chain.ts`); in the browser `isows` resolves to the native `WebSocket`. The Node-side e2e helper also uses `http()`. | The advisory needs a hostile WebSocket **peer** | **Not reachable** in this app as written. Fixed anyway because a future `webSocket()` switch would silently become reachable. |
| postcss | Build/dev-time CSS processing of `web/app/style.css`. | The advisories involve attacker-supplied CSS/source-map comments. The only CSS processed is our own committed file. | **Build-time only, trusted input.** Practical risk very low; still removed. |
| next | Server + build. Advisory is transitive (postcss). | n/a | Same as postcss. |

`npm audit` severity is a property of the package version, not proof of exploitability here. The reachability column is my analysis (self-review), not an independent assessment.

## Fixes applied (no `npm audit fix --force`)

| Change | Why it is safe | Verification |
|---|---|---|
| `viem` `^2.37.0` (resolved 2.58.8) → exact `2.58.10` | Patch-level bump inside the same minor; 2.58.10 declares `ws@8.23.1`, which is outside the vulnerable range `<8.23.0`. | typecheck, `next build`, 20/20 browser tests, `node local-workflows.mjs`-equivalent flows in e2e |
| `overrides: { "postcss": "8.5.34" }` | Next pins `postcss@8.4.31` *exactly*, so no Next 15.x release can fix this by itself. Overriding to the latest 8.5.x (all advisories are `<=8.5.22`) removes the vulnerable copy. | `npm ls postcss` shows `postcss@8.5.34 overridden` under `next`; `next build` and the dev server (which compiles CSS) both succeed; 20/20 e2e |
| All other dependencies pinned to the exact versions already in the lockfile (`next 15.5.29`, `react/react-dom 19.3.1`, `typescript 5.9.3`, `@types/*`, `@playwright/test 1.65.2`) | Reproducibility; no behaviour change | `npm ci` from the lockfile, then the full suite |

Rejected alternative: upgrading `next` to 16.x (what `npm audit` calls `fixAvailable`, a semver-major). It would also clear the advisory but changes the framework major version under a lab that currently works; not justified by a build-time-only, trusted-input issue. Revisit at the next planned framework upgrade, and **remove the `postcss` override when Next ships a fixed pin** (an override is technical debt: it forces a version Next was not tested against).

## Residual / unresolved
- **None reported by `npm audit`** as of this run.
- Unverified: I did not diff Next's behaviour under `postcss@8.5.34` beyond building, running dev mode and the e2e suite. Next also vendors a compiled copy of PostCSS internally; I did not establish which copy handles CSS at runtime.
- `npm audit` only knows published advisories. It does not cover malicious-package/typosquat risk; installs used `--ignore-scripts`, so no install scripts ran (Playwright's browser download is a separate, explicit step; locally the system Chrome is used).
- Solidity dependencies (OpenZeppelin v5.4.0 @ `c64a1ed…`, forge-std v1.9.7 @ `77041d2…`) are outside npm's scope: they are pinned by commit in `scripts/install-deps.sh`, which refuses to continue if a tag moves. I did not review OpenZeppelin v5.4.0's own advisory list.
