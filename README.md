# Helium (`lean-stylus`)

**Helium** is a zero-dependency **Lean 4 → minimal WebAssembly (WASM)** compiler and formal verification framework targeting **Arbitrum Stylus**. It compiles monomorphic Lean 4 LCNF directly to compact WASM binaries (`514 B – 1.6 KB` Brotli-compressed, < 7% of Stylus's 24 KB limit) with zero-`sorry` Lean 4 proofs and standard Solidity ABI interfaces.

## Quick Start (Sub-2s Local Dev Loop)

```bash
./scripts/dev.sh
```

This builds all Lean 4 proofs + the Helium compiler, emits `.wasm` binaries and `.sol` interfaces into `build/`, and runs the local `wasmtime` `vm_hooks` test & differential fuzz suites.

## Compiled Contracts & Verification Summary

| Contract | Raw WASM | Brotli | % of 24 KB Limit | Verified Invariants (Zero `sorry`) |
|---|---:|---:|---:|---|
| `counter.wasm` | 1,605 B | 514 B | 2.1% | `stepInc_spec`, `stepAdd_spec` |
| `uint256_math.wasm` | 3,037 B | 595 B | 2.4% | 4-limb `UInt256` `addWithCarry_spec`, `eq_iff`, `lt_iff` |
| `circuit_breaker.wasm` | 7,651 B | 921 B | 3.7% | Inductive supply cap, replay, window limit, pause, admin invariants |
| `vault_math.wasm` | 3,337 B | 1,032 B | 4.2% | ERC-4626 no-leak (`deposit/redeem`, `mint/withdraw`) & monotonicity |
| `poseidon.wasm` | 2,101 B | 1,094 B | 4.5% | Goldilocks `F_p` canonicalization & 8-round bounded permutation |
| `clmm_math.wasm` | 3,406 B | 1,401 B | 5.7% | `roundUp >= roundDown`, zero-liquidity safety |
| `circuit_breaker_lcnf.wasm` | 19,009 B | 1,436 B | 5.8% | Compiled directly from Lean 4 LCNF via `Helium.Stylus.Intrinsics` |
| `stableswap_math.wasm` | 3,685 B | 1,571 B | 6.4% | Bounded 64-iter Newton loop + equal-reserves fixed-point theorem |
| `amm_math.wasm` | 3,795 B | 1,611 B | 6.6% | Constant-product $k' \ge k$ & `out < reserveOut` |

See [benchmarks/README.md](benchmarks/README.md) for head-to-head comparisons against a `#![no_std]` Rust `wasm32-unknown-unknown` baseline, and [scripts/deploy_nitro.sh](scripts/deploy_nitro.sh) for Arbitrum Nitro / Sepolia deployment.
