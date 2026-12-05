#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
LAKE="/Users/user/.elan/toolchains/leanprover--lean4---v4.14.0/bin/lake"
RUNNER="./runner/target/release/helium-runner"

echo "==> Building Helium (Lean 4 proofs + compiler)..."
"$LAKE" build

echo "==> Auditing zero-sorry & standard axioms across all theorems..."
"$LAKE" env lean --run scripts/check_axioms.lean

echo "==> Compiling Counter contract -> build/counter.wasm..."
"$LAKE" env lean --run Main.lean build

echo "==> Running Stylus vm_hooks test sequence..."
STATE_FILE="$(mktemp -t helium-state.XXXXXX)"
trap 'rm -f "$STATE_FILE"' EXIT
rm -f "$STATE_FILE"

echo "  1) get() -> expect 0"
"$RUNNER" build/counter.wasm --state "$STATE_FILE" --calldata 0x6d4ce63c

echo "  2) increment() -> expect 1"
"$RUNNER" build/counter.wasm --state "$STATE_FILE" --calldata 0xd09de08a

echo "  3) add(41) -> expect 42 (0x2a)"
"$RUNNER" build/counter.wasm --state "$STATE_FILE" --calldata 0x1003e2d20000000000000000000000000000000000000000000000000000000000000029

echo "  4) get() -> expect 42 (0x2a)"
"$RUNNER" build/counter.wasm --state "$STATE_FILE" --calldata 0x6d4ce63c

echo "==> Running Phase 2 differential fuzz suite (VaultMath + AmmMath)..."
"$RUNNER" build/vault_math.wasm --check-only
"$RUNNER" build/amm_math.wasm --check-only
cargo test --manifest-path runner/Cargo.toml --release --test phase2_fuzz -- --nocapture

echo "==> Running Phase 3 CircuitBreaker adversarial trace..."
"$RUNNER" build/circuit_breaker.wasm --check-only
cargo test --manifest-path runner/Cargo.toml --release --test phase3_circuit_breaker -- --nocapture

echo "==> Running Phase 8-10 Multi-WASM & Stateful Bridge tests (Pure, NEAR, Soroban, CosmWasm)..."
cargo test --manifest-path runner/Cargo.toml --release --test phase8_multi_wasm -- --nocapture
cargo test --manifest-path runner/Cargo.toml --release --test phase9_near_bridge -- --nocapture
cargo test --manifest-path runner/Cargo.toml --release --test phase10_soroban_full -- --nocapture
