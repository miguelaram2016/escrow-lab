#!/usr/bin/env bash
# Deploy MockUSDC + Escrow to a LOCAL Anvil node and write web/.env.local (git-ignored).
# Env overrides: RPC_URL (default http://127.0.0.1:8545), ENV_OUT (default web/.env.local).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d tools/foundry ] && export PATH="$PWD/tools/foundry:$PATH"
RPC="${RPC_URL:-http://127.0.0.1:8545}"
ENV_OUT="${ENV_OUT:-web/.env.local}"
case "$RPC" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "Refusing non-loopback RPC: $RPC" >&2; exit 1;; esac
[[ $(cast chain-id --rpc-url "$RPC") == 31337 ]] || { echo 'Expected local Anvil chain 31337' >&2; exit 1; }
# Only the unlocked, publicly known Anvil accounts #0-#2. Never put real keys here.
BUYER=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
SELLER=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
ARBITER=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC
addr() { python3 -c 'import json,sys; print(json.load(sys.stdin)["deployedTo"])'; }
TOKEN=$(forge create src/MockUSDC.sol:MockUSDC --rpc-url "$RPC" --from "$BUYER" --unlocked --broadcast --json | addr)
ESCROW=$(forge create src/Escrow.sol:Escrow --rpc-url "$RPC" --from "$BUYER" --unlocked --broadcast --json --constructor-args "$TOKEN" | addr)
cast send "$TOKEN" 'mint(address,uint256)' "$BUYER" 10000000000 --rpc-url "$RPC" --from "$BUYER" --unlocked >/dev/null
mkdir -p "$(dirname "$ENV_OUT")"
cat > "$ENV_OUT" <<EOF
NEXT_PUBLIC_RPC_URL=$RPC
NEXT_PUBLIC_TOKEN=$TOKEN
NEXT_PUBLIC_ESCROW=$ESCROW
NEXT_PUBLIC_BUYER=$BUYER
NEXT_PUBLIC_SELLER=$SELLER
NEXT_PUBLIC_ARBITER=$ARBITER
EOF
echo "token=$TOKEN"; echo "escrow=$ESCROW"; echo "wrote $ENV_OUT"
