#!/usr/bin/env bash
# Private EVM check: a Rayls Sovereign chain (official rayls CLI) bridged to the
# Rayls Public Chain testnet. Runs on a fresh GitHub Actions runner.
# Every step writes its raw output to results/<run-id>/ so readers can compare
# the published findings with the saved evidence.
set -uo pipefail

: "${TESTNET_KEY:?TESTNET_KEY (repository secret TESTNET_DEPLOYER_KEY) is required}"

RUN_ID="run-$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$GITHUB_WORKSPACE/results/$RUN_ID"
mkdir -p "$OUT"
echo "RUN_ID=$RUN_ID" >> "$GITHUB_ENV"

SOV=http://127.0.0.1:8545
PUB=https://testnet-rpc.rayls.com/
PUBID=7295799
# Publicly known Anvil dev account #0. The rayls CLI deploy pre-registers it
# as the approved user on the Sovereign, and `rayls verify public-chain` uses it.
ANVIL0=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
ANVIL0_PK=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
STACK="$HOME/rayls-stack"

log() { echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $*" | tee -a "$OUT/steps.log"; }
result() { echo "$1=$2" | tee -a "$OUT/results.env"; }
pub_block() { cast block-number --rpc-url "$PUB"; }
# Newer Foundry builds wrap some --json output as {"schema_version":1,"success":..,"data":..}.
# unwrap() returns the inner data either way.
unwrap() { jq -c 'if type=="object" and has("schema_version") then .data else . end'; }
rpc() { curl -s -X POST -H 'content-type: application/json' --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$2\",\"params\":$3}" "$1"; }
sov_block() { cast block-number --rpc-url "$SOV"; }

MY_ADDR=$(cast wallet address --private-key "$TESTNET_KEY")
result test_wallet "$MY_ADDR"
result utc_start "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
result cli_commit "${CLI_COMMIT:-unknown}"
result runner "$(uname -srm)"

{
  echo "== rayls version"; rayls version 2>&1
  echo "== docker"; docker version --format '{{.Server.Version}}' 2>&1
  echo "== compose"; docker compose version 2>&1
  echo "== cast"; cast --version 2>&1
} > "$OUT/tool-versions.txt"

B=$(pub_block)
result wallet_usdr_before "$(cast balance "$MY_ADDR" --rpc-url "$PUB" --block "$B" --ether)"
result wallet_usdr_before_block "$B"

# ---------------------------------------------------------------- T0 start
log "T0 rayls init (Sovereign bridged to rayls-testnet, hub-less default)"
mkdir -p "$STACK" && cd "$STACK"
PUBLIC_CHAIN_PRIVATE_KEY="$TESTNET_KEY" rayls init --public-chain rayls-testnet --no-blockscout \
  < /dev/null > "$OUT/T0-init.log" 2>&1
result T0_init_exit "$?"

log "T0 waiting for contracts (healthy), kos-a and pubrelayer-a (running), max 5 min"
# kos-a and pubrelayer-a have no Docker healthcheck, so "running" is the signal for them.
ok=0; W0=$(date +%s)
for i in $(seq 1 30); do
  c=$(docker inspect --format '{{.State.Health.Status}}' "$(docker compose ps -q contracts)" 2>/dev/null)
  k=$(docker inspect --format '{{.State.Status}}' "$(docker compose ps -q kos-a)" 2>/dev/null)
  p=$(docker inspect --format '{{.State.Status}}' "$(docker compose ps -q pubrelayer-a)" 2>/dev/null)
  if [ "$c" = "healthy" ] && [ "$k" = "running" ] && [ "$p" = "running" ]; then ok=1; break; fi
  sleep 10
done
sleep 20
result T0_wait_seconds "$(( $(date +%s) - W0 ))"
result T0_stack_healthy "$ok"
docker compose ps -a > "$OUT/T0-compose-ps.txt" 2>&1
docker images --digests --format '{{.Repository}}:{{.Tag}} {{.Digest}}' > "$OUT/T0-image-digests.txt" 2>&1
# Contract addresses written by the deploy (40-hex values only; keys are never copied)
docker compose exec -T contracts sh -c "grep -E '^[A-Z0-9_]+=0x[0-9a-fA-F]{40}$' .env" > "$OUT/T0-contract-addresses.txt" 2>&1

# ---------------------------------------------------------------- T1 facts
log "T1 Sovereign chain facts"
SOVID=$(cast chain-id --rpc-url "$SOV")
result T1_sovereign_chain_id "$SOVID"
result T1_sovereign_client "$(cast rpc web3_clientVersion --rpc-url "$SOV" 2>&1)"
SB=$(sov_block)
rpc "$SOV" eth_getBlockByNumber "[\"$(printf '0x%x' "$SB")\",false]" | jq '.result' > "$OUT/T1-sovereign-latest-block.json"
result T1_sovereign_block "$SB"
BF=$(jq -r '.baseFeePerGas // "none"' "$OUT/T1-sovereign-latest-block.json")
result T1_sovereign_base_fee "$BF"
[ "$BF" != "none" ] && result T1_sovereign_base_fee_dec "$(cast to-dec "$BF")"
result T1_sovereign_gas_price "$(cast gas-price --rpc-url "$SOV")"

# ---------------------------------------------------------------- T3 official bridge test
log "T3 rayls verify public-chain (official end-to-end bridge test, 100 DEMO)"
rayls verify public-chain < /dev/null > "$OUT/T3-verify-public-chain.log" 2>&1
result T3_verify_exit "$?"
TOKEN=$(grep -oE 'Privacy-node token: +0x[0-9a-fA-F]{40}' "$OUT/T3-verify-public-chain.log" | grep -oE '0x[0-9a-fA-F]{40}' | tail -1)
MIRROR=$(grep -oE 'Public-chain token: +0x[0-9a-fA-F]{40}' "$OUT/T3-verify-public-chain.log" | grep -oE '0x[0-9a-fA-F]{40}' | tail -1)
SYM=$(grep -oE 'Token symbol: +DEMO_[0-9A-F]+' "$OUT/T3-verify-public-chain.log" | awk '{print $NF}' | tail -1)
result T3_sovereign_token "${TOKEN:-none}"
result T3_public_mirror "${MIRROR:-none}"
result T3_symbol "${SYM:-none}"

if [ -z "${TOKEN:-}" ] || [ -z "${MIRROR:-}" ]; then
  log "T3 did not produce token addresses; later steps skipped"
  docker compose logs --no-color --tail=400 contracts pubrelayer-a > "$OUT/logs-tail.txt" 2>&1
  exit 0
fi

B=$(pub_block)
result T3_public_block "$B"
result T3_mirror_balance_anvil0 "$(cast call "$MIRROR" 'balanceOf(address)(uint256)' "$ANVIL0" --rpc-url "$PUB" --block "$B")"
result T3_mirror_total_supply "$(cast call "$MIRROR" 'totalSupply()(uint256)' --rpc-url "$PUB" --block "$B")"
S=$(sov_block)
result T3_sovereign_block "$S"
result T3_sov_balance_anvil0 "$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" --block "$S")"
result T3_sov_locked_anvil0 "$(cast call "$TOKEN" 'getLockedAmount(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" --block "$S")"

# ---------------------------------------------------------------- T2 gasless + T4 negative control
log "T2/T4 fresh unregistered account on the Sovereign"
# Throwaway Sovereign-only accounts. Their keys never leave the runner and are not saved.
RPK=0x$(openssl rand -hex 32)
R=$(cast wallet address --private-key "$RPK")
R2=$(cast wallet address --private-key "0x$(openssl rand -hex 32)")
result T2_fresh_account "$R"
result T2_fresh_native_balance "$(cast balance "$R" --rpc-url "$SOV")"
docker compose exec -T contracts npx hardhat tokens:erc20:mint --pn A --symbol "$SYM" --to "$R" --amount 5000000000000000000 \
  > "$OUT/T4-mint-to-fresh.log" 2>&1
result T4_fresh_demo_balance "$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$R" --rpc-url "$SOV")"

# T2: the zero-balance account sends 1 DEMO to a second fresh address with gas price 0
result T2_receiver "$R2"
cast send "$TOKEN" 'transfer(address,uint256)' "$R2" 1000000000000000000 --private-key "$RPK" --rpc-url "$SOV" \
  --legacy --gas-price 0 --gas-limit 200000 --json 2> "$OUT/T2-gasless-tx.err" | unwrap > "$OUT/T2-gasless-tx.json"
result T2_gasless_tx "$(jq -r '.transactionHash // "none"' "$OUT/T2-gasless-tx.json" 2>/dev/null)"
result T2_gasless_status "$(jq -r '.status // "none"' "$OUT/T2-gasless-tx.json" 2>/dev/null)"
result T2_gasless_effective_gas_price "$(jq -r '.effectiveGasPrice // "none"' "$OUT/T2-gasless-tx.json" 2>/dev/null)"
result T2_gasless_gas_used "$(jq -r '.gasUsed // "none"' "$OUT/T2-gasless-tx.json" 2>/dev/null)"
result T2_receiver_demo_after "$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$R2" --rpc-url "$SOV")"
result T2_fresh_native_balance_after "$(cast balance "$R" --rpc-url "$SOV")"

# T4: the unregistered account tries to teleport 1 DEMO to the public chain
cast call "$TOKEN" 'teleportToPublicChain(address,uint256,uint256)(bool)' "$R" 1000000000000000000 "$PUBID" \
  --from "$R" --rpc-url "$SOV" > "$OUT/T4-unregistered-call.txt" 2>&1
result T4_call_exit "$?"
result T4_expected_error_selector "$(cast sig 'RaylsApp__UserNotRegistered(address)')"
result T4_governance_error_selector "$(cast sig 'RNUserGovernanceV1__PrivateAddressNotMapped()')"
result T4_call_revert_data "$(grep -oE 'data: "0x[0-9a-fA-F]+' "$OUT/T4-unregistered-call.txt" | grep -oE '0x[0-9a-fA-F]+' | head -1)"
cast send "$TOKEN" 'teleportToPublicChain(address,uint256,uint256)' "$R" 1000000000000000000 "$PUBID" \
  --private-key "$RPK" --rpc-url "$SOV" --legacy --gas-price 0 --gas-limit 500000 --json \
  2> "$OUT/T4-unregistered-tx.err" | unwrap > "$OUT/T4-unregistered-tx.json"
result T4_unregistered_tx "$(jq -r '.transactionHash // "none"' "$OUT/T4-unregistered-tx.json" 2>/dev/null)"
result T4_unregistered_status "$(jq -r '.status // "none"' "$OUT/T4-unregistered-tx.json" 2>/dev/null)"
result T4_fresh_locked_after "$(cast call "$TOKEN" 'getLockedAmount(address)(uint256)' "$R" --rpc-url "$SOV")"
result T4_fresh_demo_after "$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$R" --rpc-url "$SOV")"
GOV=$(grep -E '^PRIVACY_NODE_A_RAYLS_NODE_USER_GOVERNANCE=' "$OUT/T0-contract-addresses.txt" | cut -d= -f2)
result T4_user_governance "${GOV:-none}"
if [ -n "${GOV:-}" ]; then
  cast call "$GOV" 'checkUserIsApprovedByPrivateAddress(address)(bool)' "$ANVIL0" --rpc-url "$SOV" > "$OUT/T4-approved-anvil0.txt" 2>&1
  cast call "$GOV" 'checkUserIsApprovedByPrivateAddress(address)(bool)' "$R" --rpc-url "$SOV" > "$OUT/T4-approved-fresh.txt" 2>&1
fi
sleep 30
B=$(pub_block)
result T4_mirror_balance_fresh "$(cast call "$MIRROR" 'balanceOf(address)(uint256)' "$R" --rpc-url "$PUB" --block "$B")"
result T4_public_block "$B"

# ---------------------------------------------------------------- T5 registered teleport to the test wallet
log "T5 registered account teleports 10 DEMO to the test wallet on the public chain"
docker compose exec -T contracts npx hardhat tokens:erc20:mint --pn A --symbol "$SYM" --to "$ANVIL0" --amount 10000000000000000000 \
  > "$OUT/T5-mint-to-anvil0.log" 2>&1
cast send "$TOKEN" 'teleportToPublicChain(address,uint256,uint256)' "$MY_ADDR" 10000000000000000000 "$PUBID" \
  --private-key "$ANVIL0_PK" --rpc-url "$SOV" --legacy --gas-price 0 --gas-limit 800000 --json \
  2> "$OUT/T5-teleport-tx.err" | unwrap > "$OUT/T5-teleport-tx.json"
T5TX=$(jq -r '.transactionHash // "none"' "$OUT/T5-teleport-tx.json" 2>/dev/null)
result T5_teleport_tx "$T5TX"
result T5_teleport_status "$(jq -r '.status // "none"' "$OUT/T5-teleport-tx.json" 2>/dev/null)"
T5B=$(jq -r '.blockNumber // "0"' "$OUT/T5-teleport-tx.json" 2>/dev/null)
result T5_teleport_sov_block "$T5B"
result T5_teleport_sov_time "$(rpc "$SOV" eth_getBlockByNumber "[\"$T5B\",false]" | jq -r '.result.timestamp // "none"' | xargs -I{} cast to-dec {} 2>/dev/null)"
arrived=0
for i in $(seq 1 100); do
  bal=$(cast call "$MIRROR" 'balanceOf(address)(uint256)' "$MY_ADDR" --rpc-url "$PUB" 2>/dev/null | awk '{print $1}')
  if [ "${bal:-0}" != "0" ]; then arrived=1; break; fi
  sleep 3
done
result T5_arrived "$arrived"
result T5_seen_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
result T5_seen_unix "$(date -u +%s)"
B=$(pub_block)
result T5_public_block "$B"
result T5_mirror_balance_wallet "$(cast call "$MIRROR" 'balanceOf(address)(uint256)' "$MY_ADDR" --rpc-url "$PUB" --block "$B")"
result T5_mirror_total_supply "$(cast call "$MIRROR" 'totalSupply()(uint256)' --rpc-url "$PUB" --block "$B")"
S=$(sov_block)
result T5_sov_locked_anvil0 "$(cast call "$TOKEN" 'getLockedAmount(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" --block "$S")"
result T5_sovereign_block "$S"
FROMB=$((B - 3000)); [ "$FROMB" -lt 0 ] && FROMB=0
cast logs --address "$MIRROR" --from-block "$FROMB" --to-block "$B" 'Transfer(address indexed,address indexed,uint256)' \
  --rpc-url "$PUB" --json > "$OUT/T5-mirror-transfer-logs.json" 2>&1

# ---------------------------------------------------------------- T6 return path
log "T6 test wallet burns 4 DEMO on the public chain to unlock them on the Sovereign"
before=$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" | awk '{print $1}')
result T6_sov_balance_anvil0_before "$before"
cast send "$MIRROR" 'teleportToPrivacyNode(address,uint256,uint256)' "$ANVIL0" 4000000000000000000 "$SOVID" \
  --private-key "$TESTNET_KEY" --rpc-url "$PUB" --json 2> "$OUT/T6-return-tx.err" | unwrap > "$OUT/T6-return-tx.json"
T6TX=$(jq -r '.transactionHash // "none"' "$OUT/T6-return-tx.json" 2>/dev/null)
result T6_return_tx "$T6TX"
result T6_return_status "$(jq -r '.status // "none"' "$OUT/T6-return-tx.json" 2>/dev/null)"
result T6_return_public_block "$(jq -r '.blockNumber // "none"' "$OUT/T6-return-tx.json" 2>/dev/null)"
unlocked=0
for i in $(seq 1 100); do
  b=$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" 2>/dev/null | awk '{print $1}')
  if [ -n "${b:-}" ] && [ "$b" != "$before" ]; then unlocked=1; break; fi
  sleep 3
done
result T6_unlocked "$unlocked"
result T6_seen_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
S=$(sov_block)
result T6_sovereign_block "$S"
result T6_sov_balance_anvil0 "$(cast call "$TOKEN" 'balanceOf(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" --block "$S")"
result T6_sov_locked_anvil0 "$(cast call "$TOKEN" 'getLockedAmount(address)(uint256)' "$ANVIL0" --rpc-url "$SOV" --block "$S")"
B=$(pub_block)
result T6_public_block "$B"
result T6_mirror_total_supply "$(cast call "$MIRROR" 'totalSupply()(uint256)' --rpc-url "$PUB" --block "$B")"
result T6_mirror_balance_wallet "$(cast call "$MIRROR" 'balanceOf(address)(uint256)' "$MY_ADDR" --rpc-url "$PUB" --block "$B")"

# ---------------------------------------------------------------- T7 visibility
log "T7 Sovereign transactions looked up on the public chain (expected: not found)"
SB=$(sov_block)
: > "$OUT/T7-sovereign-tx-hashes.txt"
START=$((SB > 3000 ? SB - 3000 : 0))
for n in $(seq "$START" "$SB"); do
  rpc "$SOV" eth_getBlockByNumber "[\"$(printf '0x%x' "$n")\",false]" | jq -r '.result.transactions[]?' >> "$OUT/T7-sovereign-tx-hashes.txt"
done
result T7_sovereign_blocks_scanned "$START-$SB"
result T7_sovereign_tx_count "$(wc -l < "$OUT/T7-sovereign-tx-hashes.txt")"
found=0; checked=0
while read -r h; do
  [ -z "$h" ] && continue
  r=$(rpc "$PUB" eth_getTransactionByHash "[\"$h\"]" | jq -r '.result')
  checked=$((checked+1))
  [ "$r" != "null" ] && { found=$((found+1)); echo "$h" >> "$OUT/T7-found-on-public.txt"; }
done < "$OUT/T7-sovereign-tx-hashes.txt"
result T7_checked_on_public "$checked"
result T7_found_on_public "$found"
# Control 1: a Sovereign tx (T5) is found on the Sovereign itself
[ "$T5TX" != "none" ] && result T7_control_sov_tx_on_sovereign "$(rpc "$SOV" eth_getTransactionByHash "[\"$T5TX\"]" | jq -r 'if .result==null then "not-found" else "found" end')"
# Control 2: the public return tx is found on the public chain and not on the Sovereign
if [ "$T6TX" != "none" ]; then
  result T7_control_public_tx_on_public "$(curl -s -X POST -H 'content-type: application/json' --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_getTransactionByHash\",\"params\":[\"$T6TX\"]}" "$PUB" | jq -r 'if .result==null then "not-found" else "found" end')"
  result T7_control_public_tx_on_sovereign "$(curl -s -X POST -H 'content-type: application/json' --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_getTransactionByHash\",\"params\":[\"$T6TX\"]}" "$SOV" | jq -r 'if .result==null then "not-found" else "found" end')"
fi

# ---------------------------------------------------------------- wrap up
B=$(pub_block)
result wallet_usdr_after "$(cast balance "$MY_ADDR" --rpc-url "$PUB" --block "$B" --ether)"
result wallet_usdr_after_block "$B"
docker compose logs --no-color --timestamps --tail=600 pubrelayer-a > "$OUT/logs-pubrelayer-a.txt" 2>&1
docker compose logs --no-color --timestamps --tail=600 contracts > "$OUT/logs-contracts.txt" 2>&1
result utc_end "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
log "done"
