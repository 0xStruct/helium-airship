# Robinhood Airship — Verified RWA & Tokenized Equity Kit (Robinhood Chain / Arbitrum Orbit)

Formally verified Stylus WASM stack purpose-built for **24/7 tokenized U.S. equities, ETFs, retail Passkey self-custody, and equity-backed DeFi** on Robinhood Chain.

## Stack Components

| Contract | Raw WASM | Brotli (24 KB limit) | Role |
| :--- | :---: | :---: | :--- |
| **`build/robinhood_stock_guard.wasm`** | 4,457 B | **1,176 B** (4.8%) | 1:1 custodial backing, market-halt freeze, Chainlink LULD oracle check, LTV haircut, dividends & splits |
| **`build/p256_passkey.wasm`** | 8,289 B | **2,123 B** (8.6%) | Drop-in RIP-7212 Face ID / Touch ID Passkey smart account verifier (~20× cheaper than Solidity) |
| **`build/perps_risk_engine.wasm`** | 5,208 B | **1,363 B** (5.5%) | 24/7 equity perps margin, liquidation solvency & CLOB fill conservation |
| **`foundry/src/RobinhoodStockVault.sol`** | Solidity | — | Reference vault composing `StockGuard` + `P256Passkey` for tokenized stocks |

## Proven Lean 4 Invariants (0 `sorry`, 0 custom axioms)
- `canMintStock_halted_zero`: NYSE/NASDAQ market halts unconditionally block minting.
- `canMintStock_respects_custody`: Minting can never exceed 1:1 off-chain custodial shares (`currentSupply + mintAmount ≤ custodialShares`).
- `checkOraclePrice_stale_zero`: Stale Chainlink equity feeds are unconditionally rejected.
- `maxBorrowable_halted_zero`: No new borrowing against stock collateral during market halts.
- `dividendPayout_zero_supply` & `applyStockSplit_zero_den`: Zero-division safe corporate actions with conservative floor rounding.

## Quickstart

```bash
python3 scripts/helium.py build
python3 scripts/helium.py audit
cd runner && cargo test --test robinhood_airship
```
