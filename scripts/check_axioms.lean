import Lean
import Helium
import Contracts

/-! Automated zero-`sorry` & standard-axiom audit for all Helium verified theorems.
    Fails with exit code 1 if any theorem depends on `sorryAx` or non-standard axioms. -/

open Lean

def allowedAxioms : List Name := [``propext, ``Quot.sound, ``Classical.choice]

def theoremsToAudit : List Name := [
  ``Contracts.Counter.stepInc_spec,
  ``Contracts.Counter.stepAdd_spec,
  ``Contracts.MathCoprocessor.VaultMath.vault_deposit_redeem_no_leak,
  ``Contracts.MathCoprocessor.VaultMath.vault_mint_withdraw_no_leak,
  ``Contracts.MathCoprocessor.VaultMath.vault_convertToShares_monotone,
  ``Contracts.MathCoprocessor.AmmMath.amm_out_lt_reserve,
  ``Contracts.MathCoprocessor.AmmMath.amm_k_invariant,
  ``Contracts.MathCoprocessor.StableswapMath.getDStep_bounded,
  ``Contracts.MathCoprocessor.StableswapMath.getD_zero_left,
  ``Contracts.MathCoprocessor.StableswapMath.getD_zero_right,
  ``Contracts.MathCoprocessor.StableswapMath.stableswap_newton_fixed_point,
  ``Contracts.MathCoprocessor.ClmmMath.clmm_amount1_roundUp_ge_roundDown,
  ``Contracts.MathCoprocessor.ClmmMath.clmm_zero_liquidity_amount1,
  ``Helium.Math.mul64Lo_spec,
  ``Helium.Math.div128By64_hi_zero_spec,
  ``Helium.Math.UInt256.toNat_lt,
  ``Helium.Math.UInt256.addWithCarry_spec,
  ``Helium.Math.UInt256.eq_iff,
  ``Helium.Math.UInt256.lt_iff,
  ``Contracts.CircuitBreaker.step_preserves_inv,
  ``Contracts.CircuitBreaker.pause_blocks_mint_and_outflow,
  ``Contracts.CircuitBreaker.replay_always_rejected,
  ``Contracts.CircuitBreaker.unauthorized_cannot_unpause,
  ``Contracts.Crypto.Poseidon.canon_lt,
  ``Contracts.Crypto.Poseidon.poseidonPerm_base,
  ``Contracts.Crypto.Field25519.P25519_toNat,
  ``Contracts.Crypto.Field25519.two_pow_256_mod_p25519,
  ``Contracts.Crypto.Field25519.ed25519_neutral_on_curve,
  ``Contracts.Crypto.Field25519.addMod_no_overflow,
  ``Contracts.Crypto.Field25519.addMod_sum_lt_two_p,
  ``Helium.Verify.evalInstrs_append,
  ``Helium.Verify.eval_i64Add_preserves,
  ``Helium.Verify.eval_i64Sub_preserves,
  ``Helium.Verify.eval_i64Mul_preserves,
  ``Helium.Verify.eval_stepInc_preserves,
  ``Helium.Verify.eval_ifElse_preserves,
  ``Helium.Verify.eval_i64DivU_preserves,
  ``Helium.Verify.eval_i64DivU_zero_traps,
  ``Helium.Verify.eval_i64Store_i64Load_same,
  ``Helium.Verify.eval_i64Store_i64Load_other,
  ``Helium.Verify.eval_localSet_localGet,
  ``Helium.Verify.eval_i64Eq_preserves,
  ``Helium.Verify.eval_i64LtU_preserves,
  ``Helium.Verify.eval_drop_preserves,
  ``Helium.Verify.eval_nop_preserves,
  ``Contracts.Bridge.decode_encode_packet,
  -- Kit 1: Verified Ed25519 & NIST P-256 (secp256r1 / WebAuthn Passkey)
  ``Contracts.Crypto.Ed25519.ed25519_bx_toNat,
  ``Contracts.Crypto.Ed25519.ed25519_by_toNat,
  ``Contracts.Crypto.Ed25519.ed25519_d_toNat,
  ``Contracts.Crypto.Ed25519.ed25519_base_on_curve,
  ``Contracts.Crypto.Ed25519.ed25519_neutral_add_left,
  ``Contracts.Crypto.Ed25519.ed25519_double_eq_add_base,
  ``Contracts.Crypto.Ed25519.ed25519_verify_eq_2B,
  ``Contracts.Crypto.Ed25519.ed25519_sqrt_m1_toNat,
  ``Contracts.Crypto.Ed25519.ed25519_sqrt_m1_sq,
  ``Contracts.Crypto.Ed25519.ed25519_pm5_div8_spec,
  ``Contracts.Crypto.Sha512.sha512K_len,
  ``Contracts.Crypto.Sha512.sha512IV_len,
  ``Contracts.Crypto.Secp256r1.P256_toNat,
  ``Contracts.Crypto.Secp256r1.P256_GX_toNat,
  ``Contracts.Crypto.Secp256r1.P256_GY_toNat,
  ``Contracts.Crypto.Secp256r1.P256_B_toNat,
  ``Contracts.Crypto.Secp256r1.P256_R2_correct,
  ``Contracts.Crypto.Secp256r1.P256_mont_inv_is_one,
  ``Contracts.Crypto.Secp256r1.p256_G_on_curve,
  ``Contracts.Crypto.Secp256r1.p256_double_G_on_curve,
  ``Contracts.Crypto.Secp256r1.p256_verify_eq_1G,
  ``Contracts.Crypto.Secp256r1.N256_toNat,
  ``Contracts.Crypto.Secp256r1.N256_R2_correct,
  ``Contracts.Crypto.Secp256r1.N256_mont_inv_correct,
  -- Kit 2: Verified Perps & CLOB Risk Engine
  ``Contracts.Perps.RiskEngine.computeEquity_zero_size,
  ``Contracts.Perps.RiskEngine.zero_size_never_liquidatable,
  ``Contracts.Perps.RiskEngine.maxWithdrawable_le_collateral,
  ``Contracts.Perps.RiskEngine.liquidationPenalty_le_equity,
  ``Contracts.Perps.RiskEngine.matchOrderFill_le_taker,
  ``Contracts.Perps.RiskEngine.matchOrderFill_le_maker,
  ``Contracts.Perps.RiskEngine.matchOrderFill_zero_if_buy_no_cross,
  ``Contracts.Perps.RiskEngine.matchOrderFill_zero_if_sell_no_cross,
  -- Robinhood Airship: Tokenized Equity Guardrails (StockGuard)
  ``Contracts.Robinhood.StockGuard.canMintStock_halted_zero,
  ``Contracts.Robinhood.StockGuard.canMintStock_respects_custody,
  ``Contracts.Robinhood.StockGuard.checkOraclePrice_stale_zero,
  ``Contracts.Robinhood.StockGuard.maxBorrowable_halted_zero,
  ``Contracts.Robinhood.StockGuard.dividendPayout_zero_supply,
  ``Contracts.Robinhood.StockGuard.applyStockSplit_zero_den,
  -- NEAR Intents & Chain Signatures Airship (IntentPolicy)
  ``Contracts.NearIntents.IntentPolicy.verifySwapIntent_expired_zero,
  ``Contracts.NearIntents.IntentPolicy.verifySwapIntent_slippage_zero,
  ``Contracts.NearIntents.IntentPolicy.verifySwapIntent_fee_exceeded_zero,
  ``Contracts.NearIntents.IntentPolicy.canSignMpcTx_paused_zero,
  ``Contracts.NearIntents.IntentPolicy.canSignMpcTx_wrong_chain_zero,
  ``Contracts.NearIntents.IntentPolicy.canSignMpcTx_exceeds_tx_cap_zero,
  ``Contracts.NearIntents.IntentPolicy.effectiveDailyUsed_expired_zero,
  ``Contracts.NearIntents.IntentPolicy.effectiveDailyUsed_active_eq,
  ``Contracts.NearIntents.IntentPolicy.canSignMpcDomainTx_invalid_domain_zero,
  ``Contracts.NearIntents.IntentPolicy.canSignMpcDomainTx_domain_disabled_zero,
  -- Airship 5: ZK / Privacy Airship (NullifierVerifier)
  ``Contracts.Privacy.NullifierVerifier.canSpendNullifier_spent_zero,
  ``Contracts.Privacy.NullifierVerifier.canSpendNullifier_nullifier_mismatch_zero,
  ``Contracts.Privacy.NullifierVerifier.verifyMerklePath2_mismatch_zero,
  ``Contracts.Privacy.NullifierVerifier.verifyMerkleStep_left_comm,
  -- Task 4: Compiler Lowering & Multi-Step Preservation Theorems
  ``Helium.Verify.evalInstrs_nil,
  ``Helium.Verify.evalInstrs_cons,
  ``Helium.Verify.eval_i64Eq_zero_true_preserves,
  ``Helium.Verify.eval_i64Eq_zero_false_preserves,
  ``Helium.Verify.eval_guard_branch_zero_short_circuits,
  ``Helium.Verify.eval_guard_branch_nonzero_takes_then,
  ``Helium.Verify.eval_store_then_load_roundtrip,
  ``Helium.Verify.eval_compiled_stepInc_sound,
  ``Helium.Verify.eval_compiled_lt_guard_reject_sound,
  ``Helium.Verify.eval_compiled_lt_guard_allow_sound
]

def main : IO UInt32 := do
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Helium }, { module := `Contracts }] {}
  let mut failed := false
  for thm in theoremsToAudit do
    let (_, st) := (CollectAxioms.collect thm).run env {}
    let bad := st.axioms.toList.filter fun ax => !(allowedAxioms.contains ax)
    if bad.isEmpty then
      IO.println s!"  [OK] {thm} (axioms: {st.axioms.toList})"
    else
      IO.eprintln s!"  [FAIL] {thm} uses disallowed axioms: {bad}"
      failed := true
  if failed then
    return 1
  IO.println s!"Audited {theoremsToAudit.length} theorems: 0 sorry, 0 custom axioms."
  return 0
