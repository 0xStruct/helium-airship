# Helium Airship

[![Helium Airship CI](https://github.com/0xStruct/helium-airship/actions/workflows/ci.yml/badge.svg)](https://github.com/0xStruct/helium-airship/actions/workflows/ci.yml)

**Zero-LLVM Lean 4 → Minimal WebAssembly (WASM) Compiler & Formally Verified Multi-Chain Smart Contract Suite**

Write your protocol math, risk engine, bridge guardrail, or cryptographic precompile **once in Lean 4**, formally prove its invariants with **zero `sorry`**, and compile directly to tiny, heap-free WASM binaries (`298 B – 2,127 B` Brotli) targeting:

- **Arbitrum Stylus** (primary — `0xEFF00000` + Brotli, Solidity ABI + `vm_hooks` + CPI)
- **NEAR Protocol** (`env` register + Borsh LE ABI + Promise Batch CPI)
- **Stellar Soroban** (64-bit tagged `Val` + XDR `contractenvmetav0`/`contractspecv0` + `d._` CPI)
- **CosmWasm v8** (`allocate`/`deallocate`/`interface_version_8`)
- **Pure / Browser WASM** (`helium_pure.wasm`, 0 imports + TypeScript `.d.ts` for bit-exact frontend ↔ on-chain parity)

> **Formal Verification Audit:** **108 kernel-checked Lean 4 theorems · 0 `sorry` · 0 custom axioms** (verified via `scripts/check_axioms.lean`).

---

## Architecture

```
Lean 4 Source + Formal Proofs (92 theorems, 0 sorry)
        │
        ├──▶ Lean 4 LCNF → Helium WasmIR (proof/typeclass erasure, loop lowering, static ink bounds)
        │         │
        │         ├──▶ Arbitrum Stylus / Orbit / Robinhood Chain (.wasm + .sol + 0xEFF00000 Brotli)
        │         ├──▶ NEAR Protocol   (.wasm, register + Borsh LE + v1.signer MPC Promise CPI)
        │         ├──▶ Stellar Soroban (.wasm, Val-64 + XDR metadata + d._ CPI)
        │         ├──▶ CosmWasm v8     (.wasm)
        │         └──▶ Browser / Solver (`helium_pure.wasm` + `.d.ts`, 0 imports)
        │
        └──▶ Mechanized IR Semantics (`Helium/Verify/WasmSemantics.lean` — 15 BOLD step proofs)
```

---

## Verified Contract & Airship Benchmarks

| Contract / Airship | Target | Raw WASM | Brotli (24 KB Stylus Limit) | Proven Invariants / Capability |
| :--- | :--- | :---: | :---: | :--- |
| **`ed25519_precompile`** (Kit 1 RFC 8032) | Stylus | 10,221 B | **3,382 B** (13.8%) | Full RFC 8032 SHA-512 + Curve25519 decompression |
| **`p256_passkey`** (Kit 1 RIP-7212) | Stylus | 8,289 B | **2,123 B** (8.6%) | Drop-in RIP-7212 `verifyP256(hash, r, s, qx, qy)` |
| **`perps_risk_engine`** (Kit 2) | Stylus | 5,208 B | **1,363 B** (5.5%) | Asymmetric rounding, liquidation solvency, CLOB matching |
| **`robinhood_stock_guard`** (Airship 1) | Stylus / Orbit | 4,457 B | **1,176 B** (4.8%) | 1:1 custody mint cap, LULD oracle, LTV & stock-split guards |
| **`privacy_nullifier`** (Airship 5) | Stylus / Orbit | 4,254 B | **1,360 B** (5.5%) | Goldilocks Poseidon Merkle inclusion + nullifier replay guard |
| **`stylus_intent_policy`** (Airship 4) | Stylus / Orbit | 3,803 B | **1,156 B** (4.7%) | Bit-exact NEAR Intents slippage, fee & MPC cap policy |
| **`near_mpc_guard`** (Airship 4 CPI) | NEAR (`v1.signer`) | 2,305 B | — | Stateful 24h auto-rolling cap, replay guard & `v1.signer` CPI |
| **`near_intent_policy`** (Airship 4) | NEAR Protocol | 1,770 B | — | NEAR register/Borsh twin of `stylus_intent_policy` |
| **`stylus_cpi_router`** (Kit 3) | Stylus | 528 B | **294 B** (1.2%) | `call_contract` + `read_return_data` CPI proxy |
| **`circuit_breaker`** (Kit 3) | Stylus / NEAR / Soroban / CosmWasm | 7,651 B / 2,635 B / 1,960 B / 2,103 B | **921 B** (3.7%) | Supply cap, rolling window limit, replay protection |
| **`amm_math`** | Stylus / NEAR / Soroban / Pure | 3,795 B | **1,617 B** (6.6%) | `k' ≥ k`, `amountOut < reserveOut` |
| **`vault_math`** | Stylus / NEAR / Soroban / Pure | 3,337 B | **1,006 B** (4.1%) | ERC-4626 `redeem(deposit(a)) ≤ a` |
| **`stableswap_math`** | Stylus / Pure | 3,685 B | **1,576 B** (6.4%) | Bounded 64-iter Newton invariant `getD` |
| **`poseidon`** | Stylus / Pure | 2,101 B | **1,094 B** (4.5%) | Goldilocks ZK hash `poseidonHash2` |

---

## Live Multi-Chain Testnet Deployments (18 Live Contracts)

Full deployment manifest, gas costs, and explorer links are in [DEPLOYMENTS.md](DEPLOYMENTS.md):

- **NEAR Testnet (3 contracts + live ECDSA & EdDSA MPC cross-chain execution):**
  - `helium-airship-01.testnet` (`near_circuit_breaker.wasm` — `0.774 Tgas` deploy)
  - `intent.helium-airship-01.testnet` (`near_intent_policy.wasm` — `1,770 B`, `0.713 Tgas` deploy)
  - `mpc.helium-airship-01.testnet` (`near_mpc_guard.wasm` — `3,831 B`, ECDSA + EdDSA `v1.signer-prod.testnet` CPI guard):
    - **Arbitrum Sepolia (ECDSA `domain_id = 0`):** [`0x26b77c...c89b6`](https://sepolia.arbiscan.io/tx/0x26b77c8d71955a8878bd7c6111899346aa7a7d53e790ab58db9f27c00adc89b6) (`from: 0xa976...9c62`, `status: 0x1`)
    - **Stellar Testnet (EdDSA `domain_id = 1`):** [`164b0f30...9457`](https://stellar.expert/explorer/testnet/tx/164b0f30790e28cfb768dccf840f5215d25d21570f7ff9b9dcfa0390dfad9457) (ledger `6056917`, `successful: true`)
    - **Solana Devnet (EdDSA `domain_id = 1`):** [`5RHT7sQ8...DxkJ5tx`](https://explorer.solana.com/tx/5RHT7sQ8yZhyFppY2rsvwnceqrGAu8kSwg7KRpanU4ZhH5H9Tqku3D8LzzB9ReMn68hUotseo9BJoHZedDxkJ5tx?cluster=devnet) (NEAR TX [`9Ffw95YL...s25Tx`](https://explorer.testnet.near.org/transactions/9Ffw95YLWSnck4AXucGeajfwzwviAR7vb65pmRSs25Tx))
- **Stellar Soroban Testnet (2 contracts):**
  - `CCCZTSFRBWTYKUHGLGH2V4FC5PCUPMZTCF6IAQ6R4OWHPXRS6QRYYWE5` (`soroban_circuit_breaker.wasm` — live `global_supply() → 0`)
  - `CDI7CY6JTFXW7YQTQR6W2KDMNTLNZH45NCSFRKNBWE27US7W4NLBK73S` (`soroban_math.wasm` — live `get_amount_out(1000, 100000, 100000, 30) → 987`)
- **Arbitrum Sepolia (13 contracts):** All 13 Stylus `0xEFF00000` + Brotli contracts (including `stylus_intent_policy`, `robinhood_stock_guard`, and `privacy_nullifier` at `0xd33e...1338`) deployed and 100% bit-for-bit verified via `eth_getCode` + `helium_verify --onchain-hex` (`0.000484 ETH` total across all 13 contracts).

---

## Quickstart

```bash
# 1. Build all Lean 4 proofs & emit all 25 Multi-WASM binaries
python3 scripts/helium.py build

# 2. Run the 92-theorem zero-sorry axiom audit
python3 scripts/helium.py audit

# 3. Generate Arbitrum Orbit zero-fork genesis precompile pack + DoS certificates
python3 scripts/helium.py orbit-pack

# 4. Run all Rust/Wasmtime differential, crypto, and multi-chain parity tests
python3 scripts/helium.py test

# 5. Launch the interactive Multi-Chain Browser Control Deck (Passkey + NEAR Intents)
./scripts/serve_web.sh
```

## Starter Kits & Airship Fleet
- [Airship 1: Robinhood Chain RWA Equity Guardrails](kits/robinhood-airship/README.md) · [Interactive Robinhood Demo](robinhood/README.md)
- [Airship 2: Arbitrum Orbit Zero-Fork Genesis Precompile Pack](kits/orbit-airship/README.md)
- [Airship 3: Arbitrum Core BOLD Semantics & DeFi Parity](kits/arbitrum-core-airship/README.md)
- [Airship 4: NEAR Intents & Chain Signatures (`v1.signer` MPC)](kits/near-intents-airship/README.md)
- [Airship 5: ZK / Privacy Airship (Poseidon Merkle + Nullifier)](kits/privacy-airship/README.md)
- [External SDK Quickstart (`lake` dependency)](examples/README.md)
- [Kit 1: Verified Passkey & Bridge Crypto](kits/passkey-crypto/README.md)
- [Kit 2: Verified Perps & CLOB Risk Engine](kits/perps-risk/README.md)
- [Kit 3: Multi-WASM Twin Guardrail Bridge](kits/bridge-guardrail/README.md)
