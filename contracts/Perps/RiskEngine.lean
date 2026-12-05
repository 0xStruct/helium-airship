import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.Perps.RiskEngine

open Helium.Math
open Helium.Stylus

/-! ### Kit 2: Formally Verified Perpetuals & CLOB Risk Engine

Compiled directly from Lean 4 LCNF → minimal Stylus WASM (zero LLVM).
Design invariants:
1. Asymmetric conservative rounding: unrealized PnL profits round DOWN (`mulDivDown`),
   unrealized losses and margin requirements round UP (`mulDivUp`).
2. Zero underflow / bad-debt safety: equity floors at `0`, liquidation penalty ≤ equity,
   max withdrawable ≤ deposited collateral.
3. CLOB price-crossing conservation: fills never exceed `min(takerQty, makerQty)` and
   return `0` whenever limit price does not cross book price.
-/

abbrev BPS : UInt64 := 10000
abbrev PRICE_SCALE : UInt64 := 1000000

/-- Position notional value `ceil(size * markPrice / 1_000_000)` (rounds UP for safety). -/
def computeNotional (size markPrice : UInt64) : UInt64 :=
  mulDivUp size markPrice 1000000

/-- Margin requirement `ceil(notional * ratioBps / 10000)` (rounds UP for solvency). -/
def marginRequirement (notional ratioBps : UInt64) : UInt64 :=
  mulDivUp notional ratioBps 10000

/-- Account equity floored at `0`, using asymmetric conservative rounding:
    profits round DOWN (`mulDivDown`), losses round UP (`mulDivUp`). -/
def computeEquity (collateral size entryPrice markPrice isLong : UInt64) : UInt64 :=
  if size == 0 then collateral
  else if isLong != 0 then
    if markPrice >= entryPrice then
      let profit := mulDivDown size (markPrice - entryPrice) 1000000
      collateral + profit
    else
      let loss := mulDivUp size (entryPrice - markPrice) 1000000
      if collateral > loss then collateral - loss else 0
  else
    if entryPrice >= markPrice then
      let profit := mulDivDown size (entryPrice - markPrice) 1000000
      collateral + profit
    else
      let loss := mulDivUp size (markPrice - entryPrice) 1000000
      if collateral > loss then collateral - loss else 0

/-- Returns `1` iff position is open (`size > 0`) and `equity < maintenanceMargin`, else `0`. -/
def isLiquidatable (collateral size entryPrice markPrice isLong mmrBps : UInt64) : UInt64 :=
  if size == 0 then 0
  else
    let eq := computeEquity collateral size entryPrice markPrice isLong
    let notional := computeNotional size markPrice
    let mm := marginRequirement notional mmrBps
    if eq < mm then 1 else 0

/-- Maximum collateral withdrawable while keeping `equity >= initialMargin(imrBps)`,
    clamped by deposited `collateral`. -/
def maxWithdrawable (collateral size entryPrice markPrice isLong imrBps : UInt64) : UInt64 :=
  let eq := computeEquity collateral size entryPrice markPrice isLong
  let notional := computeNotional size markPrice
  let im := marginRequirement notional imrBps
  if eq > im then
    let excess := eq - im
    if collateral < excess then collateral else excess
  else 0

/-- Statically bounded single-level CLOB order match fill quantity.
    Returns `min(takerQty, makerQty)` if limit price crosses book price, else `0`. -/
def matchOrderFill (takerQty makerQty limitPrice bookPrice isBuy : UInt64) : UInt64 :=
  if isBuy != 0 then
    if bookPrice <= limitPrice then
      if takerQty <= makerQty then takerQty else makerQty
    else 0
  else
    if limitPrice <= bookPrice then
      if takerQty <= makerQty then takerQty else makerQty
    else 0

/-- Liquidator reward capped by remaining account `equity` so liquidations never create bad debt. -/
def liquidationPenalty (notional liqFeeBps equity : UInt64) : UInt64 :=
  let fee := mulDivDown notional liqFeeBps 10000
  if fee <= equity then fee else equity

/-! ### Formal Solvency & CLOB Conservation Proofs (Zero `sorry`) -/

theorem computeEquity_zero_size (c e m l : UInt64) :
    computeEquity c 0 e m l = c := by
  simp [computeEquity]

theorem zero_size_never_liquidatable (c e m l mmr : UInt64) :
    isLiquidatable c 0 e m l mmr = 0 := by
  simp [isLiquidatable]

private theorem u64_le_iff (a b : UInt64) : a ≤ b ↔ a.toNat ≤ b.toNat := by
  change a.toBitVec.toNat ≤ b.toBitVec.toNat ↔ a.toBitVec.toNat ≤ b.toBitVec.toNat
  exact Iff.rfl

private theorem u64_lt_iff (a b : UInt64) : a < b ↔ a.toNat < b.toNat := by
  change a.toBitVec.toNat < b.toBitVec.toNat ↔ a.toBitVec.toNat < b.toBitVec.toNat
  exact Iff.rfl

theorem maxWithdrawable_le_collateral (c s e m l imr : UInt64) :
    (maxWithdrawable c s e m l imr).toNat ≤ c.toNat := by
  unfold maxWithdrawable
  dsimp only
  split
  · split
    · exact Nat.le_refl _
    · rename_i hlt
      rw [u64_lt_iff] at hlt
      omega
  · exact Nat.zero_le _

theorem liquidationPenalty_le_equity (notional liqFeeBps equity : UInt64) :
    (liquidationPenalty notional liqFeeBps equity).toNat ≤ equity.toNat := by
  unfold liquidationPenalty
  dsimp only
  split
  · rename_i hle
    exact (u64_le_iff _ _).mp hle
  · exact Nat.le_refl _

theorem matchOrderFill_le_taker (takerQty makerQty limitPrice bookPrice isBuy : UInt64) :
    (matchOrderFill takerQty makerQty limitPrice bookPrice isBuy).toNat ≤ takerQty.toNat := by
  unfold matchOrderFill
  split <;> split
  · split
    · exact Nat.le_refl _
    · rename_i hle
      rw [u64_le_iff] at hle
      omega
  · exact Nat.zero_le _
  · split
    · exact Nat.le_refl _
    · rename_i hle
      rw [u64_le_iff] at hle
      omega
  · exact Nat.zero_le _

theorem matchOrderFill_le_maker (takerQty makerQty limitPrice bookPrice isBuy : UInt64) :
    (matchOrderFill takerQty makerQty limitPrice bookPrice isBuy).toNat ≤ makerQty.toNat := by
  unfold matchOrderFill
  split <;> split
  · split
    · rename_i hle
      exact (u64_le_iff _ _).mp hle
    · exact Nat.le_refl _
  · exact Nat.zero_le _
  · split
    · rename_i hle
      exact (u64_le_iff _ _).mp hle
    · exact Nat.le_refl _
  · exact Nat.zero_le _

theorem matchOrderFill_zero_if_buy_no_cross (takerQty makerQty limitPrice bookPrice isBuy : UInt64)
    (hBuy : isBuy != 0) (hNoCross : limitPrice.toNat < bookPrice.toNat) :
    matchOrderFill takerQty makerQty limitPrice bookPrice isBuy = 0 := by
  unfold matchOrderFill
  rw [if_pos hBuy]
  have h : ¬ (bookPrice ≤ limitPrice) := by
    rw [u64_le_iff]
    omega
  rw [if_neg h]

theorem matchOrderFill_zero_if_sell_no_cross (takerQty makerQty limitPrice bookPrice : UInt64)
    (hNoCross : bookPrice.toNat < limitPrice.toNat) :
    matchOrderFill takerQty makerQty limitPrice bookPrice 0 = 0 := by
  unfold matchOrderFill
  have h0 : ¬ ((0 : UInt64) != 0) := by decide
  rw [if_neg h0]
  have h : ¬ (limitPrice ≤ bookPrice) := by
    rw [u64_le_iff]
    omega
  rw [if_neg h]

/-! ### Solidity ABI Specification -/

def abiMethods : List AbiMethod := [
  { name := "computeEquity", selector := 0x90010001,
    params := [("collateral", .uint256), ("size", .uint256), ("entryPrice", .uint256),
               ("markPrice", .uint256), ("isLong", .uint256)],
    returns := [.uint256], isView := true },
  { name := "isLiquidatable", selector := 0x90010002,
    params := [("collateral", .uint256), ("size", .uint256), ("entryPrice", .uint256),
               ("markPrice", .uint256), ("isLong", .uint256), ("mmrBps", .uint256)],
    returns := [.uint256], isView := true },
  { name := "maxWithdrawable", selector := 0x90010003,
    params := [("collateral", .uint256), ("size", .uint256), ("entryPrice", .uint256),
               ("markPrice", .uint256), ("isLong", .uint256), ("imrBps", .uint256)],
    returns := [.uint256], isView := true },
  { name := "matchOrderFill", selector := 0x90010004,
    params := [("takerQty", .uint256), ("makerQty", .uint256), ("limitPrice", .uint256),
               ("bookPrice", .uint256), ("isBuy", .uint256)],
    returns := [.uint256], isView := true },
  { name := "liquidationPenalty", selector := 0x90010005,
    params := [("notional", .uint256), ("liqFeeBps", .uint256), ("equity", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.Perps.RiskEngine
