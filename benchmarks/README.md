# Helium Benchmarks (`lean-stylus`)

Measured locally using `helium-runner` (`wasmtime` 27.0 + `brotli` quality 11) and `cargo build --target wasm32-unknown-unknown --release` (`opt-level = "z"`, `lto = true`, `strip = true`, `#![no_std]` without `stylus-sdk` allocator/ABI bloat).

## 1. Binary Size vs. Stylus 24 KB Limit

| Contract / Target | Raw WASM | Brotli Size | % of 24 KB Limit | Formal Guarantees (Zero `sorry`) |
|---|---:|---:|---:|---|
| `counter.wasm` (Helium) | 1,605 B | 514 B | 2.1% | `stepInc_spec`, `stepAdd_spec` |
| `circuit_breaker.wasm` (Helium) | 7,651 B | 921 B | 3.7% | Inductive cap, replay, window, pause, admin invariants |
| `vault_math.wasm` (Helium) | 3,291 B | 1,018 B | 4.1% | ERC-4626 `deposit/redeem` & `mint/withdraw` no-leak + monotonicity |
| `clmm_math.wasm` (Helium) | 3,360 B | 1,386 B | 5.6% | `roundUp >= roundDown`, zero-liquidity safety |
| `stableswap_math.wasm` (Helium) | 3,639 B | 1,556 B | 6.3% | Bounded 64-iter Newton convergence + fixed-point theorem |
| `amm_math.wasm` (Helium) | 3,749 B | 1,596 B | 6.5% | Constant-product $k' \ge k$ + `out < reserveOut` |
| `rust_stylus_baseline.wasm` (`no_std` Rust) | 3,453 B | 1,361 B | 5.5% | None (unverified) |

## 2. Execution Fuel (`wasmtime` Metering)

| Call | Helium Fuel | `no_std` Rust Fuel | Output Match |
|---|---:|---:|---|
| `Counter.add(41)` | 323 | 284 | `0x...29` (100% match) |
| `VaultMath.convertToShares(1000, 500, 1000)` | 6,387 | 438 | `0x...7ce` (100% match) |
| `AmmMath.getAmountOut(1000, 100000, 100000, 30)` | 6,492 | 650 | `0x...3db` (100% match) |

### Key Takeaway & Next Optimization
- **Binary size:** Helium emits **514 B – 1.6 KB Brotli** binaries (< 6.5% of Stylus's 24 KB limit) directly from Lean 4 LCNF without LLVM.
- **Fuel optimization:** `Counter.add` is within ~1.14× of hand-optimized `no_std` Rust. `mulDiv` currently runs a 64-step binary long-division loop (`~6,400` fuel); adding a 1-line `if hi == 0 then lo / d` fast path in `Helium/Math/MulDiv.lean` will drop common 64-bit `mulDiv` calls to ~`400–600` fuel.

## 3. Running `cargo stylus check`
`cargo stylus check --wasm-file build/counter.wasm` reports `contract size: 527 B`; full on-chain activation verification requires a running Arbitrum Nitro devnode at `http://localhost:8547` (or `--endpoint <ARBITRUM_SEPOLIA_RPC>`).
