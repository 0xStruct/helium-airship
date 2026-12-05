# Robinhood Chain — Formally Verified RWA Equity & Passkey Vault Demo

> **Zero-LLVM Lean 4 → Arbitrum Stylus (`1,176 B` Brotli) for Robinhood Chain (Arbitrum Orbit)**

This folder contains a self-contained, end-to-end **Robinhood Ecosystem Demo** built on **Helium Airship**:

---

## What It Demonstrates

| Component | Lean 4 Spec & Proofs | Compiled Stylus Binary | Live Arbitrum Sepolia Address |
|---|---|---|---|
| **RWA Equity Guardrails** (`canMintStock`, `checkOraclePrice`, `maxBorrowableAgainstStock`, `dividendPayout`, `applyStockSplit`) | [`contracts/Robinhood/StockGuard.lean`](../contracts/Robinhood/StockGuard.lean) (6 theorems, 0 `sorry`) | `robinhood_stock_guard.wasm` (**1,176 B Brotli**) | [`0x4ae65dc9818907136c585d6b508ed9614e7d0312`](https://sepolia.arbiscan.io/address/0x4ae65dc9818907136c585d6b508ed9614e7d0312) |
| **WebAuthn Passkey Custody** (Touch ID / Face ID `secp256r1` RIP-7212) | [`contracts/Crypto/Secp256r1.lean`](../contracts/Crypto/Secp256r1.lean) (12 theorems, 0 `sorry`) | `p256_passkey.wasm` (**2,123 B Brotli**) | [`0xff112480b7b82c4e38c8ce7c60d2e59d70739006`](https://sepolia.arbiscan.io/address/0xff112480b7b82c4e38c8ce7c60d2e59d70739006) |
| **Cross-Chain Intent Policy** (Slippage, deadline, fee cap) | [`contracts/NearIntents/IntentPolicy.lean`](../contracts/NearIntents/IntentPolicy.lean) (10 theorems, 0 `sorry`) | `stylus_intent_policy.wasm` (**1,156 B Brotli**) | [`0x552a265a8dfe0de01ad5ca4cbb52c96ea330611f`](https://sepolia.arbiscan.io/address/0x552a265a8dfe0de01ad5ca4cbb52c96ea330611f) |
| **Solidity Vault Integration** | [`foundry/src/RobinhoodStockVault.sol`](../foundry/src/RobinhoodStockVault.sol) | EVM wrapper (`0x70b10001`..`0x70b10005`) | [`0xC9A0A47272D4Fc084aE90de41d6FB4875c615c54`](https://sepolia.arbiscan.io/address/0xC9A0A47272D4Fc084aE90de41d6FB4875c615c54) |

**Live Vercel Control Deck:** **https://robinhood-blush.vercel.app**

---

## 5 Scenarios Covered in This Demo

1. **1:1 Broker-Dealer Custody Cap (`canMintStock`):** Blocks any `rHOOD` / `rNVDA` mint that exceeds verified off-chain custody reserves or occurs during an SEC/NYSE trading halt (`halted != 0`).
2. **Chainlink LULD Price Band & Staleness Guard (`checkOraclePrice`):** Rejects stale oracle feeds (`nowTs - oracleTs > maxAge`) and >5% LULD volatility spikes.
3. **50% Reg-T Margin LTV (`maxBorrowableAgainstStock`):** Enforces `floor(shares * price * ltvBps / 10000)` and drops borrow power to `0` when halted.
4. **Pro-Rata Dividend & Reverse/Forward Stock Split (`dividendPayout`, `applyStockSplit`):** Overflow-safe 128-bit `mulDivDown` accounting for corporate actions.
5. **Touch ID Passkey + Dual-Chain Settlement:** Hardware-backed P-256 Passkey verification (`p256_passkey.wasm`) + `stylus_intent_policy.wasm` settlement.

---

## Quick Run

```bash
# 1. Run the end-to-end Rust/Wasmtime + Lean verification suite
python3 robinhood/demo.py

# 2. Launch the interactive Robinhood Chain RWA Control Deck in browser
python3 -m http.server 8099 --directory robinhood
# Open http://localhost:8099
```
