#!/usr/bin/env bash
# Symbolic verification with Halmos (free, local). Proves test/formal/EscrowSymbolic.t.sol `check_*` properties for ALL argument values.
# Install once:  uv venv tools/venv && uv pip install --python tools/venv/Scripts/python.exe halmos==0.3.3   (bin/ on Linux/macOS)
# Two gotchas found the hard way:
#  1. Foundry >= 1.x rewrites `new X()` in tests into vm.deployCode (dynamic test linking), which Halmos cannot execute -> disable it.
#  2. A leaked PYTHONPATH (e.g. from another Python app) can break Halmos' console UI -> run isolated (-I) with PYTHONPATH unset.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
PY=tools/venv/Scripts/python.exe; [ -x "$PY" ] || PY=tools/venv/bin/python
unset PYTHONPATH
export FOUNDRY_DYNAMIC_TEST_LINKING=false
mkdir -p reports
"$PY" -I -m halmos --contract EscrowSymbolic --solver-timeout-assertion 120000 2>&1 | sed -n '/^Running/,$p' | grep -vE "^(warning|   |    |$)" | tee reports/halmos.txt
grep -q "0 failed" reports/halmos.txt
