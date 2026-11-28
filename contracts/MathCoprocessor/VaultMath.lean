import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.MathCoprocessor.VaultMath

open Helium.Math
open Helium.Stylus

/-- ERC-4626 `convertToShares` with +1 virtual offset (rounds DOWN against caller). -/
def convertToShares (assets totalAssets totalSupply : UInt64) : UInt64 :=
  mulDivDown assets (totalSupply + 1) (totalAssets + 1)

/-- ERC-4626 `convertToAssets` with +1 virtual offset (rounds DOWN against caller). -/
def convertToAssets (shares totalAssets totalSupply : UInt64) : UInt64 :=
  mulDivDown shares (totalAssets + 1) (totalSupply + 1)

/-- ERC-4626 `previewDeposit`: shares minted for `assets` (rounds DOWN). -/
def previewDeposit (assets totalAssets totalSupply : UInt64) : UInt64 :=
  convertToShares assets totalAssets totalSupply

/-- ERC-4626 `previewMint`: assets required for `shares` (rounds UP). -/
def previewMint (shares totalAssets totalSupply : UInt64) : UInt64 :=
  mulDivUp shares (totalAssets + 1) (totalSupply + 1)

/-- ERC-4626 `previewWithdraw`: shares burned for `assets` (rounds UP). -/
def previewWithdraw (assets totalAssets totalSupply : UInt64) : UInt64 :=
  mulDivUp assets (totalSupply + 1) (totalAssets + 1)

/-- ERC-4626 `previewRedeem`: assets returned for `shares` (rounds DOWN). -/
def previewRedeem (shares totalAssets totalSupply : UInt64) : UInt64 :=
  convertToAssets shares totalAssets totalSupply

/-! ### Formal ERC-4626 Invariants (Zero `sorry`) -/

def specMulDivDown (a b d : Nat) : Nat := (a * b) / d
def specMulDivUp (a b d : Nat) : Nat := (a * b + d - 1) / d

private theorem div_mono_num {a b d : Nat} (hd : 0 < d) (h : a ≤ b) : a / d ≤ b / d := by
  have hb := Nat.div_add_mod b d
  have hmb := Nat.mod_lt b hd
  have hlt : a < d * (b / d + 1) := by
    rw [Nat.mul_add, Nat.mul_one]
    omega
  exact Nat.le_of_lt_succ (Nat.div_lt_of_lt_mul hlt)

/-- Depositing `assets` and immediately redeeming the resulting shares can never
    extract more assets than deposited (protocol-favorable rounding). -/
theorem vault_deposit_redeem_no_leak (a A S : Nat) :
    specMulDivDown (specMulDivDown a (S + 1) (A + 1)) (A + 1) (S + 1) ≤ a := by
  unfold specMulDivDown
  have h1 : (a * (S + 1)) / (A + 1) * (A + 1) ≤ a * (S + 1) :=
    Nat.div_mul_le_self (a * (S + 1)) (A + 1)
  have h2 : (a * (S + 1)) / (A + 1) * (A + 1) ≤ (S + 1) * a := by
    simpa [Nat.mul_comm] using h1
  exact Nat.div_le_of_le_mul h2

/-- Minting `s` shares and immediately withdrawing their assets requires burning
    at least `s` shares (protocol-favorable rounding). -/
theorem vault_mint_withdraw_no_leak (s A S : Nat) :
    s ≤ specMulDivUp (specMulDivUp s (A + 1) (S + 1)) (S + 1) (A + 1) := by
  unfold specMulDivUp
  have hS : 0 < S + 1 := Nat.succ_pos S
  have hA : 0 < A + 1 := Nat.succ_pos A
  let m := (s * (A + 1) + (S + 1) - 1) / (S + 1)
  have hmod := Nat.div_add_mod (s * (A + 1) + (S + 1) - 1) (S + 1)
  have hlt := Nat.mod_lt (s * (A + 1) + (S + 1) - 1) hS
  have hm : s * (A + 1) ≤ m * (S + 1) := by
    have hmul : (S + 1) * m = m * (S + 1) := Nat.mul_comm _ _
    dsimp [m] at hmul ⊢
    omega
  have hnum : s * (A + 1) ≤ m * (S + 1) + (A + 1) - 1 := by omega
  have h3 : (s * (A + 1)) / (A + 1) ≤ (m * (S + 1) + (A + 1) - 1) / (A + 1) :=
    div_mono_num hA hnum
  simpa [Nat.mul_div_cancel s hA] using h3

/-- Monotonicity: larger deposit never yields fewer shares. -/
theorem vault_convertToShares_monotone (a₁ a₂ A S : Nat) (h : a₁ ≤ a₂) :
    specMulDivDown a₁ (S + 1) (A + 1) ≤ specMulDivDown a₂ (S + 1) (A + 1) :=
  div_mono_num (Nat.succ_pos A) (Nat.mul_le_mul_right (S + 1) h)

def abiMethods : List AbiMethod := [
  { name := "convertToShares", selector := 0x07a2d13a,
    params := [("assets", .uint256), ("totalAssets", .uint256), ("totalSupply", .uint256)],
    returns := [.uint256], isView := true },
  { name := "convertToAssets", selector := 0x679aefce,
    params := [("shares", .uint256), ("totalAssets", .uint256), ("totalSupply", .uint256)],
    returns := [.uint256], isView := true },
  { name := "previewMint", selector := 0xb3d7f6b9,
    params := [("shares", .uint256), ("totalAssets", .uint256), ("totalSupply", .uint256)],
    returns := [.uint256], isView := true },
  { name := "previewWithdraw", selector := 0x0a28a477,
    params := [("assets", .uint256), ("totalAssets", .uint256), ("totalSupply", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.MathCoprocessor.VaultMath
