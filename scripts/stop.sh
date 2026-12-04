#!/usr/bin/env bash
# Stop the stack started by scripts/dev.sh. Safe to run twice. Only acts if .run/<name>.pid exists,
# i.e. only on processes this project started; the port fallback exists because Windows PIDs from
# MSYS shells do not always map to the real child.
cd "$(dirname "$0")/.."
port_pid() { # Windows: netstat; elsewhere: lsof
  if command -v netstat >/dev/null 2>&1 && command -v taskkill >/dev/null 2>&1; then
    netstat -ano | tr -d '\r' | awk -v p=":$1" '$2 ~ p"$" && $4=="LISTENING"{print $5; exit}'
  else lsof -ti "tcp:$1" -sTCP:LISTEN 2>/dev/null | head -n1; fi
}
kill_pid() {
  if command -v taskkill >/dev/null 2>&1; then MSYS2_ARG_CONV_EXCL="*" taskkill /F /T /PID "$1" >/dev/null 2>&1 || true
  else kill "$1" 2>/dev/null || true; fi
}
stop_one() { # name port
  [ -f ".run/$1.pid" ] || return 0
  win=$(cat ".run/$1.winpid" 2>/dev/null || true)
  [ -n "$win" ] && kill_pid "$win"
  kill "$(cat ".run/$1.pid")" 2>/dev/null || true
  p=$(port_pid "$2"); [ -n "$p" ] && kill_pid "$p"
  rm -f ".run/$1.pid" ".run/$1.winpid"; echo "stopped $1 (port $2)"
}
stop_one web 3000; stop_one anvil 8545
