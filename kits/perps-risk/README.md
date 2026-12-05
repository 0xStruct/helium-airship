# Helium Airship — Kit 2: Verified Perps & CLOB Risk Engine

Formally verified perpetuals margin, liquidation solvency, and price-crossing CLOB matching compiled directly from Lean 4 LCNF → minimal Stylus WASM (**1,363 B Brotli**).

## Proven Invariants (0 `sorry`, 0 custom axioms)
- **Asymmetric Conservative Rounding:** Unrealized profit rounds DOWN (`mulDivDown`), unrealized loss & margin requirements round UP (`mulDivUp`).
- **No Over-Withdrawal:** `maxWithdrawable_le_collateral` (`∀ c s e m l imr, maxWithdrawable ≤ c`).
- **No Bad-Debt Liquidation Fee:** `liquidationPenalty_le_equity` (`∀ notional fee equity, penalty ≤ equity`).
- **CLOB Conservation & Price Priority:** `matchOrderFill_le_taker`, `matchOrderFill_le_maker`, `matchOrderFill_zero_if_buy_no_cross`, `matchOrderFill_zero_if_sell_no_cross`.

## Quickstart

```bash
python3 scripts/helium.py build
cd runner && cargo test --test kit2_perps
```

## Solidity Interface
- `build/IVerifiedPerpsRiskEngine.sol` (`computeEquity`, `isLiquidatable`, `maxWithdrawable`, `matchOrderFill`, `liquidationPenalty`)
