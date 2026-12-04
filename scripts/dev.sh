#!/usr/bin/env bash
# One-command local stack: Anvil (127.0.0.1:8545) -> deploy -> Next.js (127.0.0.1:3000).
# Logs and PIDs live in .run/ (git-ignored). Stop with scripts/stop.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
mkdir -p .run
[ -f .run/anvil.pid ] && { echo "Already started (.run/anvil.pid exists). Run scripts/stop.sh first." >&2; exit 1; }
winpid() { ps -p "$1" 2>/dev/null | awk 'NR==2{print $4}'; }
# Every background job gets its own stdin/stdout/stderr so callers (CI, pipes, tool shells) never hang on them.
anvil --host 127.0.0.1 --port 8545 --chain-id 31337 --silent < /dev/null > .run/anvil.log 2>&1 &
echo "$!" > .run/anvil.pid; winpid "$!" > .run/anvil.winpid || true
for i in $(seq 1 40); do cast chain-id --rpc-url http://127.0.0.1:8545 >/dev/null 2>&1 && break; sleep 0.25; done
bash scripts/deploy.sh
# Run next directly (not via npm) so the recorded PID is the real server process.
(cd web && exec node node_modules/next/dist/bin/next dev --hostname 127.0.0.1 --port 3000) < /dev/null > .run/web.log 2>&1 &
echo "$!" > .run/web.pid; winpid "$!" > .run/web.winpid || true
for i in $(seq 1 120); do curl -sf http://127.0.0.1:3000 >/dev/null 2>&1 && break; sleep 0.5; done
echo "Ready: http://127.0.0.1:3000   (Anvil 127.0.0.1:8545)   logs: .run/*.log   stop: bash scripts/stop.sh"
