#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
RPC=http://127.0.0.1:8545
[[ $(cast chain-id --rpc-url "$RPC") == 31337 ]] || { echo 'Expected local Anvil chain 31337'; exit 1; }
# Only use unlocked disposable Anvil accounts, never real wallet secrets.
BUYER=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
SELLER=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
ARBITER=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC
TOKEN=$(forge create src/MockUSDC.sol:MockUSDC --rpc-url "$RPC" --from "$BUYER" --unlocked --broadcast --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["deployedTo"])')
ESCROW=$(forge create src/Escrow.sol:Escrow --rpc-url "$RPC" --from "$BUYER" --unlocked --broadcast --json --constructor-args "$TOKEN" | python3 -c 'import json,sys; print(json.load(sys.stdin)["deployedTo"])')
cast send "$TOKEN" 'mint(address,uint256)' "$BUYER" 10000000000 --rpc-url "$RPC" --from "$BUYER" --unlocked >/dev/null
mkdir -p web/lib
printf '{"token":"%s","escrow":"%s","buyer":"%s","seller":"%s","arbiter":"%s"}\n' "$TOKEN" "$ESCROW" "$BUYER" "$SELLER" "$ARBITER" > web/lib/deployment.json
cat web/lib/deployment.json
