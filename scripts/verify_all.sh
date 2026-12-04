#!/usr/bin/env bash
# Full local verification. Writes evidence to reports/. Exit code is non-zero if ANY stage fails.
# Needs: Anvil NOT required (e2e starts its own on :8546). Do not run while scripts/mutation_check.py is running.
set -uo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
[ -d tools/venv/Scripts ] && export PATH="$PWD/tools/venv/Scripts:$PATH"
[ -d tools/venv/bin ] && export PATH="$PWD/tools/venv/bin:$PATH"
mkdir -p reports; FAIL=0; rm -f reports/slither.json
stage() { # name logfile cmd...
  local name=$1 log=$2; shift 2
  "$@" > "reports/$log" 2>&1; local rc=$?
  echo "$([ $rc -eq 0 ] && echo PASS || echo FAIL) rc=$rc  $name  -> reports/$log"; [ $rc -eq 0 ] || FAIL=1
}
stage "forge build"            forge-build.txt     forge build --sizes
stage "forge test"             forge-test.txt      forge test
stage "forge coverage"         coverage.txt        forge coverage --report summary --no-match-coverage 'test|lib'
stage "forge gas report"       gas-report.txt      forge test --gas-report
if command -v slither >/dev/null 2>&1; then
  stage "slither (json)"       slither.txt         slither . --filter-paths "lib|test" --json reports/slither.json --fail-none
else echo "SKIP slither (not installed: uv pip install slither-analyzer==0.11.6)"; fi
stage "web typecheck"          web-typecheck.txt   bash -c 'cd web && npm run build >/dev/null 2>&1; npm run typecheck'
stage "web build"              web-build.txt       bash -c 'cd web && npm run build'
stage "npm audit (prod)"       npm-audit.txt       bash -c 'cd web && npm audit --omit=dev'
stage "npm audit (all)"        npm-audit-all.txt   bash -c 'cd web && npm audit'
stage "playwright e2e"         e2e.txt             bash -c 'cd web && npx playwright test'
echo "--- done; failures=$FAIL"; exit $FAIL
