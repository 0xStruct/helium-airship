# Airship 4: NEAR Intents & Chain Signatures Airship

> **One formally verified Lean 4 policy (`contracts/NearIntents/IntentPolicy.lean`) compiled to BOTH `near_intent_policy.wasm` (NEAR Protocol — 1,770 B) and `stylus_intent_policy.wasm` (Arbitrum / Robinhood Chain — 3,803 B raw / 1,156 B Brotli).**

---

## Why Helium Airship + NEAR Intents + Chain Signatures (`v1.signer`) Is a Natural Fit

**NEAR Intents (`intents.near`)** separates *what* a user wants (a signed swap/transfer intent) from *how* solvers settle it across chains. **NEAR Chain Signatures (`v1.signer` MPC)** lets any NEAR smart contract hold derived ECDSA (`secp256k1`) and EdDSA (`Ed25519`) keys and sign native transactions for **Arbitrum, Robinhood Chain, Ethereum, Bitcoin, Solana, Stellar, and Cosmos** without a trusted multisig bridge.

Two major risks remain in cross-chain intents + MPC signing today — and Helium Airship eliminates both:

1. **MPC Signing Policy Bugs on NEAR (`v1.signer`):**
   If the NEAR contract calling `v1.signer.sign(...)` has an overflow, missing chain-domain check, or broken daily limit, the MPC network faithfully signs a draining transaction on Arbitrum or Bitcoin.
   - **Helium Fix:** Compile the MPC signing guardrail (`canSignMpcTx`) from **Lean 4** directly to a **1,770 B** NEAR WASM module (`near_intent_policy.wasm`) with zero-`sorry` proofs of kill-switch, chain-domain isolation, per-tx cap, and overflow-safe daily cap.
2. **Cross-Chain Spec Drift & Signature Verification on Arbitrum / Orbit / Robinhood Chain:**
   Solvers and destination vaults on Arbitrum/Robinhood must enforce the *exact same* slippage, deadline, and fee math as NEAR — and verify NEAR/Solana/Stellar `Ed25519` or Passkey `P-256` user intents on-chain.
   - **Helium Fix:**
     - `stylus_intent_policy.wasm` — bit-for-bit twin of `near_intent_policy.wasm` compiled from the **same Lean 4 source** to Arbitrum Stylus.
     - `ed25519_precompile.wasm` (3,382 B Brotli) — verifies NEAR `Ed25519` user intents & MPC EdDSA signatures directly on Arbitrum/Robinhood Chain.
     - `p256_passkey.wasm` (2,123 B Brotli) — verifies WebAuthn / Face ID / Touch ID intents on Arbitrum/Robinhood Chain.
     - `near_circuit_breaker.wasm` (2,635 B, live on `helium-airship-01.testnet`) + `circuit_breaker.wasm` (Stylus) — twin outflow & replay guardrails on both ends.

---

## Architecture: Unified NEAR ↔ Arbitrum / Robinhood Chain / Stellar Flow

```
User (Passkey P-256 or NEAR Ed25519)
   │  Signs Intent (minOut, deadline, maxFeeBps, dstChainId)
   ▼
NEAR Protocol (`intents.near` + `near_intent_policy.wasm` — 1,770 B)
   │  1. verify_swap_intent(...) == 1        [Proved in Lean 4]
   │  2. can_sign_mpc_tx(dstChainId, ...) == 1 [Proved in Lean 4]
   │  3. CPI promise_batch_action -> `v1.signer.sign(payload, path, key_version)`
   ▼
NEAR MPC Network (`v1.signer`)
   │  Produces threshold secp256k1 (EVM/Arbitrum) or Ed25519 (Solana/Stellar) signature
   ▼
Arbitrum / Robinhood Chain (Stylus)
   │  - `stylus_intent_policy.wasm` (3,803 B raw) enforces bit-identical intent bounds
   │  - `ed25519_precompile.wasm` (3,382 B Brotli) verifies NEAR Ed25519 user/MPC sigs
   │  - `robinhood_stock_guard.wasm` (1,176 B Brotli) gates tokenized equity settlement
   └─ Settles trade atomically to user's destination address
```

---

## Verified Artifacts & Formal Guarantees

| Artifact | Target | Size | Verified Properties (0 `sorry`, 0 custom axioms) |
|---|---|---|---|
| `build/near_intent_policy.wasm` | NEAR Protocol (Borsh LE) | **1,770 B** | Live on `intent.helium-airship-01.testnet` (`0.713 Tgas` deploy) |
| `build/near_mpc_guard.wasm` | NEAR Protocol (`v1.signer` CPI) | **2,077 B** | Stateful admin/daily-cap/kill-switch + `promise_batch_action_function_call` to `v1.signer-prod.testnet.sign` |
| `build/stylus_intent_policy.wasm` | Arbitrum / Orbit / Robinhood Stylus | **3,803 B** raw / **1,156 B Brotli** | `canSignMpcTx_paused_zero`, `canSignMpcTx_wrong_chain_zero`, `canSignMpcTx_exceeds_tx_cap_zero` |
| `build/INearIntentPolicy.sol` | Solidity ABI interface | generated | Selectors `0x1e410001`..`0x1e410004` |

---

## Reproduce & Verify Dual-Chain Parity

```bash
# 1. Build both NEAR + Stylus twins from contracts/NearIntents/IntentPolicy.lean
lake build NearIntents.IntentPolicy Contracts
lake env lean --run Main.lean build

# 2. Audit all 90 Lean 4 theorems (0 sorry, 0 custom axioms)
lake env lean --run scripts/check_axioms.lean

# 3. Run dual-chain NEAR <-> Arbitrum Stylus bit-exact parity tests
cd runner && cargo test --test near_intents_airship
```
