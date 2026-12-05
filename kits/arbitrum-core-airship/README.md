# Arbitrum Core Airship — Verified DeFi Coprocessors, Frontend Parity & BOLD Track

High-assurance Stylus WASM coprocessors and mechanized WASM execution-step semantics for **Arbitrum One** and **Arbitrum Nova**.

## 1. Verified DeFi Coprocessor Suite (Drop-In Solidity Interfaces)

| Contract | Brotli Size | Solidity Interface | Key Proven Invariants |
| :--- | :---: | :--- | :--- |
| **`amm_math.wasm`** | 1,617 B | `build/IVerifiedAmmMath.sol` | `k' ≥ k`, `amountOut < reserveOut` |
| **`vault_math.wasm`** | 1,006 B | `build/IVerifiedVaultMath.sol` | ERC-4626 `redeem(deposit(a)) ≤ a`, monotonicity |
| **`stableswap_math.wasm`** | 1,576 B | `build/IVerifiedStableswapMath.sol` | Bounded 64-iter Newton `getD` fixed-point |
| **`clmm_math.wasm`** | 1,411 B | `build/IVerifiedClmmMath.sol` | `roundUp ≥ roundDown`, zero-liquidity safety |
| **`perps_risk_engine.wasm`** | 1,363 B | `build/IVerifiedPerpsRiskEngine.sol` | `maxWithdrawable ≤ collateral`, `penalty ≤ equity`, CLOB conservation |

## 2. Proof-Carrying Frontend ↔ On-Chain Parity
- **`build/helium_pure.wasm`** (`3,177 B`, 0 imports) + **`build/helium_pure.d.ts`** compiles the **exact same Lean 4 math** for browser dApps and off-chain intent solvers — eliminating quote drift by construction.

## 3. BOLD / Fraud-Proof Execution-Step Semantics (`Helium/Verify/WasmSemantics.lean`)
- **15 mechanized, zero-`sorry` WASM semantics preservation theorems** covering scalar ALU (`i64Add`, `i64Sub`, `i64Mul`, `i64DivU` + div-by-zero trap), comparisons (`i64Eq`, `i64LtU`), locals (`localSet`/`localGet`), linear memory (`i64Store`/`i64Load` same & disjoint addresses), stack (`drop`, `nop`), and control flow (`ifElse`, `evalInstrs_append`).

```bash
python3 scripts/helium.py build
python3 scripts/helium.py audit
```
