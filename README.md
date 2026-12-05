# Helium Airship

**Zero-LLVM Lean 4 → Minimal WebAssembly (WASM) Compiler & Formally Verified Multi-Chain Smart Contract Suite**

Write your protocol math, risk engine, bridge guardrail, or cryptographic precompile **once in Lean 4**, formally prove its invariants with **zero `sorry`**, and compile directly to tiny, heap-free WASM binaries (`298 B – 2,127 B` Brotli) targeting:

- **Arbitrum Stylus** (primary — `0xEFF00000` + Brotli, Solidity ABI + `vm_hooks` + CPI)
- **NEAR Protocol** (`env` register + Borsh LE ABI + Promise Batch CPI)
- **Stellar Soroban** (64-bit tagged `Val` + XDR `contractenvmetav0`/`contractspecv0` + `d._` CPI)
- **CosmWasm v8** (`allocate`/`deallocate`/`interface_version_8`)
- **Pure / Browser WASM** (`helium_pure.wasm`, 0 imports + TypeScript `.d.ts` for bit-exact frontend ↔ on-chain parity)

> **Formal Verification Audit:** **69 kernel-checked Lean 4 theorems · 0 `sorry` · 0 custom axioms** (verified via `scripts/check_axioms.lean`).

---

## Architecture

```
Lean 4 Source + Formal Proofs (69 theorems, 0 sorry)
        │
        ├──▶ Lean 4 LCNF → Helium WasmIR (proof/typeclass erasure, loop lowering, static ink bounds)
        │         │
        │         ├──▶ Arbitrum Stylus (.wasm + .sol + 0xEFF00000 Brotli)
        │         ├──▶ NEAR Protocol   (.wasm, register + Borsh LE + Promise CPI)
        │         ├──▶ Stellar Soroban (.wasm, Val-64 + XDR metadata + d._ CPI)
        │         ├──▶ CosmWasm v8     (.wasm)
        │         └──▶ Browser / Solver (`helium_pure.wasm` + `.d.ts`, 0 imports)
        │
        └──▶ Mechanized IR Semantics (`Helium/Verify/WasmSemantics.lean`)
```

---

## Verified Contract & Kit Benchmarks

| Contract / Kit | Target | Raw WASM | Brotli (24 KB Stylus Limit) | Proven Invariants / Capability |
| :--- | :--- | :---: | :---: | :--- |
| **`ed25519_precompile`** (Kit 1) | Stylus | 4,661 B | **1,542 B** (6.3%) | Full 256-bit Curve25519 + `[s]B == R + [h]A` |
| **`p256_passkey`** (Kit 1) | Stylus | 8,289 B | **2,123 B** (8.6%) | Drop-in RIP-7212 `verifyP256(hash, r, s, qx, qy)` |
| **`perps_risk_engine`** (Kit 2) | Stylus | 5,208 B | **1,363 B** (5.5%) | Asymmetric rounding, liquidation solvency, CLOB matching |
| **`stylus_cpi_router`** (Kit 3) | Stylus | 528 B | **294 B** (1.2%) | `call_contract` + `read_return_data` CPI proxy |
| **`circuit_breaker`** (Kit 3) | Stylus / NEAR / Soroban | 7,651 B / 2,635 B / 1,960 B | **921 B** (3.7%) | Supply cap, rolling window limit, replay protection |
| **`amm_math`** | Stylus / NEAR / Soroban / Pure | 3,795 B | **1,617 B** (6.6%) | `k' ≥ k`, `amountOut < reserveOut` |
| **`vault_math`** | Stylus / NEAR / Soroban / Pure | 3,337 B | **1,006 B** (4.1%) | ERC-4626 `redeem(deposit(a)) ≤ a` |
| **`stableswap_math`** | Stylus / Pure | 3,685 B | **1,576 B** (6.4%) | Bounded 64-iter Newton invariant `getD` |
| **`poseidon`** | Stylus / Pure | 2,101 B | **1,094 B** (4.5%) | Goldilocks ZK hash `poseidonHash2` |

---

## Live Multi-Chain Testnet Deployments

Full deployment manifest, gas costs, and explorer links are in [DEPLOYMENTS.md](DEPLOYMENTS.md):

- **NEAR Testnet:** `helium-airship-01.testnet` (`near_circuit_breaker.wasm` — deployed in `0.774 Tgas`, live stateful `set_limits` in `1.9 Tgas`)
- **Stellar Soroban Testnet:**
  - `CCCZTSFRBWTYKUHGLGH2V4FC5PCUPMZTCF6IAQ6R4OWHPXRS6QRYYWE5` (`soroban_circuit_breaker.wasm` — live `global_supply() → 0`)
  - `CDI7CY6JTFXW7YQTQR6W2KDMNTLNZH45NCSFRKNBWE27US7W4NLBK73S` (`soroban_math.wasm` — live `get_amount_out(1000, 100000, 100000, 30) → 987`)
- **Arbitrum Sepolia:** 9 Stylus `0xEFF00000` + Brotli contracts deployed and 100% bit-for-bit verified via `eth_getCode` + `helium_verify --onchain-hex` (`0.000278 ETH` total across all 9 contracts!).

---

## Quickstart

```bash
# 1. Build all Lean 4 proofs & emit all 19 Multi-WASM binaries
python3 scripts/helium.py build

# 2. Run the 69-theorem zero-sorry axiom audit
python3 scripts/helium.py audit

# 3. Validate Soroban host imports against Stellar's canonical env.json
python3 scripts/sync_soroban_env.py

# 4. Run all Rust/Wasmtime differential, crypto, and 4-chain parity tests
python3 scripts/helium.py test

# 5. Launch the interactive Multi-Chain Browser Control Deck
./scripts/serve_web.sh
```

## Starter Kits
- [Kit 1: Verified Passkey & Bridge Crypto](kits/passkey-crypto/README.md)
- [Kit 2: Verified Perps & CLOB Risk Engine](kits/perps-risk/README.md)
- [Kit 3: Multi-WASM Twin Guardrail Bridge](kits/bridge-guardrail/README.md)
