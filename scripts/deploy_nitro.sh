#!/usr/bin/env bash
set -euo pipefail

# Deploy Helium-compiled Stylus contracts to a local Arbitrum Nitro devnode
# (default: http://localhost:8547) or Arbitrum Sepolia (--endpoint <RPC_URL>).
ENDPOINT="${STYLUS_RPC:-http://localhost:8547}"
PRIV_KEY="${STYLUS_PRIV_KEY:-0xb6b15c8cb491557369f3c7d2c287b053eb229daa9c22138887752191c9520659}"

cd "$(dirname "$0")/.."

for wasm in build/counter.wasm build/vault_math.wasm build/amm_math.wasm build/stableswap_math.wasm build/clmm_math.wasm build/uint256_math.wasm build/circuit_breaker.wasm build/poseidon.wasm; do
  echo "==> Checking & deploying $wasm to $ENDPOINT..."
  cargo stylus check --wasm-file "$wasm" --endpoint "$ENDPOINT"
  cargo stylus deploy --wasm-file "$wasm" --endpoint "$ENDPOINT" --private-key "$PRIV_KEY"
done
