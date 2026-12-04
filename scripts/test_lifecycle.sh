#!/usr/bin/env bash
# Lifecycle test for scripts/dev.sh and scripts/stop.sh. Needs ports 8545/3000 free. Exit non-zero on any failure.
# Cases: repeated start/stop cycles, double stop, stale pid files after a hard kill, refusal when a port is busy,
# stop leaves nothing listening, and the UI really serves + the chain really answers while up.
set -uo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
FAIL=0; ok() { echo "ok   - $1"; }; bad() { echo "FAIL - $1"; FAIL=1; }
up()   { curl -s -o /dev/null --max-time 3 -w "%{http_code}" http://127.0.0.1:3000 2>/dev/null; }
chain() { cast chain-id --rpc-url http://127.0.0.1:8545 2>/dev/null; }
listening() { netstat -ano 2>/dev/null | tr -d '\r' | awk -v p=":$1" '$2 ~ p"$" && $4=="LISTENING"{f=1} END{exit !f}'; }
bash scripts/stop.sh >/dev/null 2>&1; rm -rf .run
for n in 1 2 3; do
  bash scripts/dev.sh >/dev/null 2>&1 && [ "$(up)" = 200 ] && [ "$(chain)" = 31337 ] && ok "cycle $n: start -> UI 200, chain 31337" || bad "cycle $n start"
  bash scripts/stop.sh >/dev/null 2>&1; sleep 1
  if listening 3000 || listening 8545; then bad "cycle $n: ports still open after stop"; else ok "cycle $n: stop closed both ports"; fi
done
bash scripts/stop.sh >/dev/null 2>&1 && ok "double stop is harmless" || bad "double stop failed"
# start twice: second must refuse without disturbing the first
bash scripts/dev.sh >/dev/null 2>&1
if bash scripts/dev.sh >/dev/null 2>&1; then bad "second start should refuse"; else ok "second start refused"; fi
[ "$(up)" = 200 ] && ok "first stack unaffected by refused second start" || bad "first stack died"
# hard kill both, leaving stale pid files; start must self-heal
for p in web anvil; do w=$(cat .run/$p.winpid 2>/dev/null); [ -n "$w" ] && MSYS2_ARG_CONV_EXCL="*" taskkill /F /T /PID "$w" >/dev/null 2>&1; done
for port in 3000 8545; do pid=$(netstat -ano | tr -d '\r' | awk -v p=":$port" '$2 ~ p"$" && $4=="LISTENING"{print $5; exit}'); [ -n "$pid" ] && MSYS2_ARG_CONV_EXCL="*" taskkill /F /T /PID "$pid" >/dev/null 2>&1; done
sleep 1
bash scripts/dev.sh >/dev/null 2>&1 && [ "$(up)" = 200 ] && ok "start after hard kill with stale pid files self-heals" || bad "stale-state recovery failed"
bash scripts/stop.sh >/dev/null 2>&1; sleep 1
# busy port: something else owns 8545
python3 -c "import socket,time; s=socket.socket(); s.bind(('127.0.0.1',8545)); s.listen(); time.sleep(12)" & HOLD=$!
sleep 1
if bash scripts/dev.sh >/dev/null 2>&1; then bad "start should refuse when 8545 is busy"; else ok "refuses when a foreign process holds 8545"; fi
[ -f .run/anvil.pid ] && bad "left pid files after refusal" || ok "no pid files left after refusal"
kill $HOLD 2>/dev/null; wait $HOLD 2>/dev/null
bash scripts/stop.sh >/dev/null 2>&1
echo "--- lifecycle: $([ $FAIL = 0 ] && echo PASS || echo FAIL)"; exit $FAIL
