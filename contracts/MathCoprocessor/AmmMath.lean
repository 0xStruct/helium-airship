import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.MathCoprocessor.AmmMath

open Helium.Math
open Helium.Stylus

/-- Constant-product AMM `getAmountOut` with `feeBps` (in basis points, `< 10000`).
    Rounds DOWN against the caller. -/
def getAmountOut (amountIn reserveIn reserveOut feeBps : UInt64) : UInt64 :=
  if (reserveIn == 0) || (reserveOut == 0) || (feeBps >= 10000) || (amountIn == 0) then 0
  else
    let amountInWithFee := amountIn * (10000 - feeBps)
    let denominator := reserveIn * 10000 + amountInWithFee
    mulDivDown amountInWithFee reserveOut denominator

/-- Constant-product AMM `getAmountIn` with `feeBps` (`< 10000`).
    Rounds UP against the caller. -/
def getAmountIn (amountOut reserveIn reserveOut feeBps : UInt64) : UInt64 :=
  if (reserveIn == 0) || (reserveOut == 0) || (feeBps >= 10000) || (amountOut == 0) || (amountOut >= reserveOut) then 0
  else
    let numeratorLeft := reserveIn * 10000
    let denominator := (reserveOut - amountOut) * (10000 - feeBps)
    mulDivDown numeratorLeft amountOut denominator + 1

/-! ### Formal Constant-Product AMM Invariants (Zero `sorry`) -/

def specGetAmountOut (aIn rIn rOut fee : Nat) : Nat :=
  (aIn * (10000 - fee) * rOut) / (rIn * 10000 + aIn * (10000 - fee))

/-- `getAmountOut` can never drain the entire output reserve (`out < rOut` when `rOut > 0` and `rIn > 0`). -/
theorem amm_out_lt_reserve (aIn rIn rOut fee : Nat)
    (hrIn : 0 < rIn) (hrOut : 0 < rOut) :
    specGetAmountOut aIn rIn rOut fee < rOut := by
  unfold specGetAmountOut
  have hden : 0 < rIn * 10000 + aIn * (10000 - fee) := by
    have : 0 < rIn * 10000 := Nat.mul_pos hrIn (by decide)
    omega
  apply Nat.div_lt_of_lt_mul
  have hlt : aIn * (10000 - fee) * rOut < (rIn * 10000 + aIn * (10000 - fee)) * rOut := by
    rw [Nat.add_mul]
    have hpos : 0 < rIn * 10000 * rOut := Nat.mul_pos (Nat.mul_pos hrIn (by decide)) hrOut
    omega
  simpa [Nat.mul_comm] using hlt

/-- Constant-product invariant preservation:
    after swapping `aIn` in for `out = specGetAmountOut aIn rIn rOut fee`,
    the fee-adjusted product `(rIn * 10000 + aIn * (10000 - fee)) * (rOut - out)`
    is ALWAYS `≥ rIn * 10000 * rOut` (never decreases $k$). -/
theorem amm_k_invariant (aIn rIn rOut fee : Nat)
    (hrIn : 0 < rIn) (hrOut : 0 < rOut) :
    rIn * 10000 * rOut ≤
      (rIn * 10000 + aIn * (10000 - fee)) * (rOut - specGetAmountOut aIn rIn rOut fee) := by
  let D := rIn * 10000 + aIn * (10000 - fee)
  let out := specGetAmountOut aIn rIn rOut fee
  have hout_le : out ≤ rOut := Nat.le_of_lt (amm_out_lt_reserve aIn rIn rOut fee hrIn hrOut)
  have hdiv : D * out ≤ aIn * (10000 - fee) * rOut := by
    rw [Nat.mul_comm]
    exact Nat.div_mul_le_self (aIn * (10000 - fee) * rOut) D
  rw [Nat.mul_sub_left_distrib]
  have hD_rOut : D * rOut = rIn * 10000 * rOut + aIn * (10000 - fee) * rOut := by
    dsimp [D]
    rw [Nat.add_mul]
  dsimp [D, out] at hdiv hD_rOut
  omega

def abiMethods : List AbiMethod := [
  { name := "getAmountOut", selector := 0x054d50d4,
    params := [("amountIn", .uint256), ("reserveIn", .uint256), ("reserveOut", .uint256), ("feeBps", .uint256)],
    returns := [.uint256], isView := true },
  { name := "getAmountIn", selector := 0x85f8c259,
    params := [("amountOut", .uint256), ("reserveIn", .uint256), ("reserveOut", .uint256), ("feeBps", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.MathCoprocessor.AmmMath
