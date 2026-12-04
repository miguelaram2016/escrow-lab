#!/usr/bin/env bash
# Clean-room check: unpack the SOURCE bundle into a brand-new empty directory, install pinned deps from scratch,
# and prove it builds and tests. Catches "works on my machine" bugs (e.g. files ignored by .gitignore).
# Needs network for `git clone` of the two Solidity libs and `npm ci`; Foundry must be on PATH or in tools/foundry.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
ZIP=$(ls -t dist/escrow-lab-*-source.zip | head -n1)
[ -d tools/foundry ] && export PATH="$ROOT/tools/foundry:$PATH"
WORK="${CLEANROOM_DIR:-$ROOT/../Escrow-Lab-cleanroom}"
[ ! -e "$WORK" ] || { echo "$WORK already exists; remove it or set CLEANROOM_DIR" >&2; exit 1; }
mkdir -p "$WORK"
native() { cygpath -m "$1" 2>/dev/null || echo "$1"; }   # native Python on Windows cannot read /d/... paths
python3 -I -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$(native "$ZIP")" "$(native "$WORK")"
cd "$WORK"/*/
bash scripts/install-deps.sh
forge test 2>&1 | tail -3
(cd web && npm run build && npm run typecheck)
echo "CLEAN-ROOM PASS from $(basename "$ZIP")"
rm -rf "$WORK"
