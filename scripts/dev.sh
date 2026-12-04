#!/usr/bin/env bash
# One-command local stack: Anvil (127.0.0.1:8545) -> deploy -> Next.js (127.0.0.1:3000).
# Logs and PIDs live in .run/ (git-ignored). Stop with scripts/stop.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
mkdir -p .run
listening() { # is anything listening on 127.0.0.1:$1 ?
  if command -v netstat >/dev/null 2>&1 && command -v taskkill >/dev/null 2>&1; then
    netstat -ano | tr -d '\r' | awk -v p=":$1" '$2 ~ p"$" && $4=="LISTENING"{f=1} END{exit !f}'
  else (command -v lsof >/dev/null && lsof -ti "tcp:$1" -sTCP:LISTEN >/dev/null 2>&1) || (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; fi
}
if [ -f .run/anvil.pid ] || [ -f .run/web.pid ]; then
  if listening 8545 || listening 3000; then echo "Already running (see .run/). Run scripts/stop.sh first." >&2; exit 1; fi
  echo "Cleaning stale .run/ state from a previous crash"; rm -f .run/*.pid .run/*.winpid
fi
for port in 8545 3000; do
  if listening "$port"; then echo "Port $port is already in use by something this script did not start; refusing to continue." >&2; exit 1; fi
done
winpid() { ps -p "$1" 2>/dev/null | awk 'NR==2{print $4}'; }
cleanup_on_fail() { echo "Startup failed; stopping what was started" >&2; bash scripts/stop.sh || true; }
trap cleanup_on_fail ERR
# Every background job gets its own stdin/stdout/stderr so callers (CI, pipes, tool shells) never hang on them.
anvil --host 127.0.0.1 --port 8545 --chain-id 31337 --silent < /dev/null > .run/anvil.log 2>&1 &
echo "$!" > .run/anvil.pid; winpid "$!" > .run/anvil.winpid || true
up=0; for i in $(seq 1 60); do cast chain-id --rpc-url http://127.0.0.1:8545 >/dev/null 2>&1 && { up=1; break; }; sleep 0.25; done
[ "$up" = 1 ] || { echo "Anvil did not come up; see .run/anvil.log" >&2; exit 1; }
bash scripts/deploy.sh
# Run next directly (not via npm) so the recorded PID is the real server process.
(cd web && exec node node_modules/next/dist/bin/next dev --hostname 127.0.0.1 --port 3000) < /dev/null > .run/web.log 2>&1 &
echo "$!" > .run/web.pid; winpid "$!" > .run/web.winpid || true
up=0; for i in $(seq 1 120); do curl -sf http://127.0.0.1:3000 >/dev/null 2>&1 && { up=1; break; }; sleep 0.5; done
[ "$up" = 1 ] || { echo "Next.js did not come up; see .run/web.log" >&2; exit 1; }
trap - ERR
echo "Ready: http://127.0.0.1:3000   (Anvil 127.0.0.1:8545)   logs: .run/*.log   stop: bash scripts/stop.sh"
