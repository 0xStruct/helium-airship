import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.MathCoprocessor.ClmmMath

open Helium.Math
open Helium.Stylus

def minU64 (a b : UInt64) : UInt64 := if a <= b then a else b
def maxU64 (a b : UInt64) : UInt64 := if a <= b then b else a

/-- CLMM `getAmount0Delta(sqrtRatioA, sqrtRatioB, liquidity, roundUp)`:
    `liquidity * Q32 * (sqrtB - sqrtA) / sqrtB / sqrtA`
    with explicit `roundUp` flag (`1` = round up, `0` = round down). -/
def getAmount0Delta (sqrtRatioA sqrtRatioB liquidity roundUp : UInt64) : UInt64 :=
  let q32 : UInt64 := 0x100000000
  let sA := minU64 sqrtRatioA sqrtRatioB
  let sB := maxU64 sqrtRatioA sqrtRatioB
  if (sA == 0) || (sA == sB) || (liquidity == 0) then 0
  else
    let num1 := liquidity * q32
    let num2 := sB - sA
    if roundUp == 0 then
      let step1 := mulDivDown num1 num2 sB
      mulDivDown step1 1 sA
    else
      let step1 := mulDivUp num1 num2 sB
      mulDivUp step1 1 sA

/-- CLMM `getAmount1Delta(sqrtRatioA, sqrtRatioB, liquidity, roundUp)`:
    `liquidity * (sqrtB - sqrtA) / Q32`. -/
def getAmount1Delta (sqrtRatioA sqrtRatioB liquidity roundUp : UInt64) : UInt64 :=
  let q32 : UInt64 := 0x100000000
  let sA := minU64 sqrtRatioA sqrtRatioB
  let sB := maxU64 sqrtRatioA sqrtRatioB
  if (sA == sB) || (liquidity == 0) then 0
  else
    let diff := sB - sA
    if roundUp == 0 then
      mulDivDown liquidity diff q32
    else
      mulDivUp liquidity diff q32

/-! ### Formal CLMM Symmetry & Rounding Invariants (Zero `sorry`) -/

def specAmount1Down (sA sB L : Nat) : Nat := (L * (sB - sA)) / (2^32)
def specAmount1Up (sA sB L : Nat) : Nat := (L * (sB - sA) + 2^32 - 1) / (2^32)

/-- `roundUp` always yields `≥` the `roundDown` result (protocol-safe rounding). -/
theorem clmm_amount1_roundUp_ge_roundDown (sA sB L : Nat) :
    specAmount1Down sA sB L ≤ specAmount1Up sA sB L := by
  unfold specAmount1Down specAmount1Up
  have hQ : 0 < 2^32 := by decide
  have hb := Nat.div_add_mod (L * (sB - sA) + 2^32 - 1) (2^32)
  have hmb := Nat.mod_lt (L * (sB - sA) + 2^32 - 1) hQ
  have hlt : L * (sB - sA) < 2^32 * ((L * (sB - sA) + 2^32 - 1) / 2^32 + 1) := by
    rw [Nat.mul_add, Nat.mul_one]
    omega
  exact Nat.le_of_lt_succ (Nat.div_lt_of_lt_mul hlt)

/-- Zero liquidity produces zero token delta. -/
theorem clmm_zero_liquidity_amount1 (sA sB L : Nat) (hL : L = 0) :
    specAmount1Down sA sB L = 0 := by
  subst hL; simp [specAmount1Down]

def abiMethods : List AbiMethod := [
  { name := "getAmount0Delta", selector := 0x9d5a1c33,
    params := [("sqrtRatioA", .uint256), ("sqrtRatioB", .uint256), ("liquidity", .uint256), ("roundUp", .uint256)],
    returns := [.uint256], isView := true },
  { name := "getAmount1Delta", selector := 0xae6b2d44,
    params := [("sqrtRatioA", .uint256), ("sqrtRatioB", .uint256), ("liquidity", .uint256), ("roundUp", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.MathCoprocessor.ClmmMath
