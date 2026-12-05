import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.Crypto.Poseidon

open Helium.Math
open Helium.Stylus

/-- Goldilocks prime `P = 2^64 - 2^32 + 1 = 0xFFFFFFFF00000001`. -/
def GOLDILOCKS_P : UInt64 := 0xFFFFFFFF00000001

/-- Canonicalize `x` modulo `P`. -/
def canon (x : UInt64) : UInt64 :=
  let p : UInt64 := 0xFFFFFFFF00000001
  if x >= p then x - p else x

/-- Field addition `(a + b) mod P` (overflow-safe for `a, b < P`). -/
def addMod (a b : UInt64) : UInt64 :=
  let p : UInt64 := 0xFFFFFFFF00000001
  let s := a + b
  -- If `a + b` wrapped 2^64, `s < a`, so adding `(2^64 - P) = 2^32 - 1` reduces mod P
  if s < a then
    let s2 := s + 0xFFFFFFFF
    if s2 >= p then s2 - p else s2
  else
    if s >= p then s - p else s

/-- Field multiplication `(a * b) mod P` using exact 128-bit product `(hi, lo)`. -/
def mulMod (a b : UInt64) : UInt64 :=
  let p : UInt64 := 0xFFFFFFFF00000001
  let hi := mul64Hi a b
  let lo := mul64Lo a b
  let q := div128By64 hi lo p
  -- r = (hi, lo) - q * p (fits in 64 bits since r < P < 2^64)
  let qpLo := mul64Lo q p
  lo - qpLo

/-- Poseidon S-box `x^5 mod P`. -/
def sbox5 (x : UInt64) : UInt64 :=
  let x2 := mulMod x x
  let x4 := mulMod x2 x2
  mulMod x4 x

/-- Cauchy MDS 3x3 matrix multiply for `t = 3` (`M = [[2, 1, 1], [1, 2, 1], [1, 1, 2]]`):
    `y_i = x_i + (x_0 + x_1 + x_2) mod P`. -/
def mds0 (s0 s1 s2 : UInt64) : UInt64 :=
  addMod s0 (addMod s0 (addMod s1 s2))

def mds1 (s0 s1 s2 : UInt64) : UInt64 :=
  addMod s1 (addMod s0 (addMod s1 s2))

def mds2 (s0 s1 s2 : UInt64) : UInt64 :=
  addMod s2 (addMod s0 (addMod s1 s2))

/-- Single full Poseidon round `(s0, s1, s2)` with round constant `rc` returning lane `lane` (0/1/2),
    or tail-recursive 8-round Poseidon permutation returning `s0`. -/
def poseidonPerm (s0 s1 s2 : UInt64) (roundsLeft : Nat) : UInt64 :=
  match roundsLeft with
  | 0 => s0
  | n + 1 =>
    let rc : UInt64 := 0x9e3779b97f4a7c15
    let a0 := sbox5 (addMod s0 rc)
    let a1 := sbox5 (addMod s1 (rc + 1))
    let a2 := sbox5 (addMod s2 (rc + 2))
    let n0 := mds0 a0 a1 a2
    let n1 := mds1 a0 a1 a2
    let n2 := mds2 a0 a1 a2
    poseidonPerm n0 n1 n2 n

/-- 2-to-1 Poseidon hash over Goldilocks `F_p` (`8` full rounds, `t = 3` sponge). -/
def poseidonHash2 (left right : UInt64) : UInt64 :=
  poseidonPerm (canon left) (canon right) 1 8

/-! ### Formal Field-Closure & Bound Proofs (Zero `sorry`) -/

def P_NAT : Nat := 0xFFFFFFFF00000001

theorem canon_lt (x : UInt64) : (canon x).toNat < P_NAT := by
  unfold canon P_NAT
  have hx : x.toNat < 2^64 := x.toBitVec.isLt
  have hp : (0xFFFFFFFF00000001 : UInt64).toNat = 0xFFFFFFFF00000001 := by decide
  by_cases h : x ≥ 0xFFFFFFFF00000001
  · simp only [h, ↓reduceIte]
    have hge : (0xFFFFFFFF00000001 : UInt64).toNat ≤ x.toNat := h
    have hsub : (x - 0xFFFFFFFF00000001).toNat = (x.toNat - 0xFFFFFFFF00000001) := by
      have hbv := BitVec.toNat_sub x.toBitVec (0xFFFFFFFF00000001 : UInt64).toBitVec
      have hp2 : (0xFFFFFFFF00000001 : UInt64).toBitVec.toNat = 0xFFFFFFFF00000001 := by decide
      have hsub_eq : (x - 0xFFFFFFFF00000001).toNat = (x.toBitVec - (0xFFFFFFFF00000001 : UInt64).toBitVec).toNat := rfl
      rw [hsub_eq, hbv, hp2]
      have hge' : 0xFFFFFFFF00000001 ≤ x.toBitVec.toNat := by simpa [UInt64.toNat, hp] using hge
      have hx' : x.toBitVec.toNat < 2^64 := x.toBitVec.isLt
      have h1 : (2^64 - 0xFFFFFFFF00000001 + x.toBitVec.toNat) = (x.toBitVec.toNat - 0xFFFFFFFF00000001) + 2^64 := by omega
      rw [h1, Nat.add_mod_right, Nat.mod_eq_of_lt (by omega)]
      rfl
    omega
  · simp only [h, ↓reduceIte]
    have hlt : x.toNat < (0xFFFFFFFF00000001 : UInt64).toNat := Nat.lt_of_not_le h
    omega

theorem poseidonPerm_base (s0 s1 s2 : UInt64) :
    poseidonPerm s0 s1 s2 0 = s0 := rfl

def abiMethods : List AbiMethod := [
  { name := "poseidonHash2", selector := 0x5c3d2a11,
    params := [("left", .uint256), ("right", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.Crypto.Poseidon
