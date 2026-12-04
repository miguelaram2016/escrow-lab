#!/usr/bin/env bash
# Fetch the Solidity libraries at EXACT commits (no submodules, no network surprises) and install web deps from the lockfile.
set -euo pipefail
cd "$(dirname "$0")/.."
OZ_TAG=v5.4.0;  OZ_SHA=c64a1edb67b6e3f4a15cca8909c9482ad33a02b0
FS_TAG=v1.9.7;  FS_SHA=77041d2ce690e692d6e03cc812b57d1ddaa4d505
clone() { # name url tag sha
  if [ -d "lib/$1/.git" ] && [ "$(git -C "lib/$1" rev-parse HEAD)" = "$4" ]; then echo "lib/$1 already at $4"; return; fi
  rm -rf "lib/$1"; git clone --quiet --depth 1 --branch "$3" "$2" "lib/$1"
  [ "$(git -C "lib/$1" rev-parse HEAD)" = "$4" ] || { echo "lib/$1: tag $3 no longer points at $4 - refusing" >&2; rm -rf "lib/$1"; exit 1; }
  echo "lib/$1 -> $4"
}
mkdir -p lib
clone openzeppelin-contracts https://github.com/OpenZeppelin/openzeppelin-contracts.git "$OZ_TAG" "$OZ_SHA"
clone forge-std https://github.com/foundry-rs/forge-std.git "$FS_TAG" "$FS_SHA"
(cd web && npm ci --ignore-scripts --no-audit --no-fund)
