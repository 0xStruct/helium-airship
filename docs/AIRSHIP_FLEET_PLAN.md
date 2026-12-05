# Helium Airship Fleet Plan — Arbitrum, Orbit & Robinhood Chain

Three purpose-built **Airships** built on one zero-LLVM **Lean 4 → Minimal WASM** compiler and formally verified proof base (**74+ audited theorems · 0 `sorry`**).

```mermaid
flowchart TD
  Core["Helium Airship Core<br/>(Lean 4 LCNF -> WasmIR, 0 LLVM, 0 sorry)"]
  Core --> RH["Airship 1: Robinhood Airship<br/>(Tokenized Stocks, Passkeys, LULD Oracles)"]
  Core --> ORB["Airship 2: Orbit Airship<br/>(Zero-Fork Verified Precompiles for Orbit L2/L3s)"]
  Core --> ARB["Airship 3: Arbitrum Core Airship<br/>(DeFi Coprocessors, Frontend Parity & BOLD)"]
```

---

## Airship 1: **Robinhood Airship** *(Building Now)*
**Target:** Robinhood Chain (Arbitrum Orbit L2 for 24/7 tokenized U.S. equities, ETFs & RWAs)

### Problem Solved
Tokenized equities (AAPL, NVDA, SPY) face four existential engineering risks that standard Solidity contracts struggle with:
1. **Retail self-custody UX:** Mainstream mobile users need Face ID / Touch ID without seed phrases, at ~20× lower gas than Solidity P-256.
2. **1:1 Custodial backing & NYSE/NASDAQ market halts:** Minting must never exceed off-chain custodial reserves and must freeze deterministically during market halts.
3. **24/7 Oracle & LULD (Limit Up-Limit Down) safety:** Stale Chainlink equity feeds or flash spikes must never trigger bad-debt liquidations.
4. **Pro-rata dividends, stock splits & lending LTV:** Zero rounding leaks across millions of retail accounts.

### Components
| Module | Artifact | Role |
| :--- | :--- | :--- |
| **StockGuard** *(new)* | `build/robinhood_stock_guard.wasm` | 1:1 custody mint guard, Chainlink staleness + LULD price-band check, LTV haircut, pro-rata dividend math, stock split scaling |
| **Passkey Wallet** | `build/p256_passkey.wasm` (2,123 B Brotli) + `PasskeyAccount.sol` | Drop-in RIP-7212 WebAuthn Face ID / Touch ID 1-tap trading |
| **24/7 Equity Margin** | `build/perps_risk_engine.wasm` (1,363 B Brotli) | Asymmetric-rounding equity, liquidation & CLOB matching |
| **Stock Vault Router** *(new)* | `foundry/src/RobinhoodStockVault.sol` | Composes Passkey + StockGuard + PerpsRiskEngine for tokenized equities |
| **Cross-Chain USDC/RWA** | `build/ed25519_precompile.wasm` (3,382 B Brotli) | Direct Stellar USDC & NEAR Intents signature verification |

---

## Airship 2: **Orbit Airship**
**Target:** Arbitrum Orbit L2/L3 Appchains (Perps DEXs, RWA Chains, Gaming, DePIN)

### Problem Solved
Orbit operators want custom crypto & math precompiles (P-256, Ed25519, Poseidon, CLOB matching) **without forking Nitro/Geth** and **without hand-crafted WASM DoS risks**.

### Components & Deliverables
1. **Zero-Fork Verified Precompile Pack:** Drop-in genesis Stylus contracts (`p256_passkey.wasm`, `ed25519_precompile.wasm`, `poseidon.wasm`, `perps_risk_engine.wasm`, `stylus_cpi_router.wasm`) — all `< 3.4 KB` Brotli.
2. **Static Ink & Bounded-Loop DoS Certificates:** Compile-time `Helium.Analysis.InkBounds` certificates proving zero heap allocation and statically bounded execution loops on every contract.
3. **One-Command Orbit Genesis Installer:** `scripts/helium.py` extended with `helium orbit-pack` generating a complete genesis deployment manifest + `attestations.json` for any Orbit chain.

---

## Airship 3: **Arbitrum Core Airship**
**Target:** Arbitrum One & Arbitrum Nova DeFi + Protocol Security (BOLD)

### Problem Solved
High-TVL Arbitrum DeFi protocols suffer from subtle Solidity rounding exploits, frontend-vs-contract quote drift, and multi-million-dollar audit cycles; meanwhile, Stylus needs stronger formal guarantees for WASM execution steps.

### Components & Deliverables
1. **Verified DeFi Coprocessor Suite:** `amm_math.wasm` (1.6 KB), `vault_math.wasm` (1.0 KB), `stableswap_math.wasm` (1.5 KB), `clmm_math.wasm` (1.4 KB), `perps_risk_engine.wasm` (1.3 KB) with drop-in `IVerified*.sol` interfaces.
2. **Proof-Carrying Frontend ↔ On-Chain Parity:** `helium_pure.wasm` (3.1 KB, 0 imports + `.d.ts`) guarantees bit-for-bit identical math in browser dApps, off-chain intent solvers, and on-chain Stylus contracts.
3. **BOLD / Fraud-Proof Verification Track:** Extend `Helium/Verify/WasmSemantics.lean` (currently 11 mechanized IR/memory/div preservation theorems) toward full Stylus WASM execution-step refinement proofs.
