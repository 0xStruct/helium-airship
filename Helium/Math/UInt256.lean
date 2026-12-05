import Helium.Math.MulDiv

namespace Helium.Math

/-- 256-bit unsigned integer represented as 4 little-endian 64-bit limbs:
    `toNat = w0 + 2^64 * w1 + 2^128 * w2 + 2^192 * w3`. -/
structure UInt256 where
  w0 : UInt64
  w1 : UInt64
  w2 : UInt64
  w3 : UInt64
  deriving BEq, DecidableEq, Repr, Inhabited

namespace UInt256

def zero : UInt256 := ⟨0, 0, 0, 0⟩
def one  : UInt256 := ⟨1, 0, 0, 0⟩

def ofUInt64 (x : UInt64) : UInt256 := ⟨x, 0, 0, 0⟩

def toNat (x : UInt256) : Nat :=
  x.w0.toNat + 2^64 * x.w1.toNat + 2^128 * x.w2.toNat + 2^192 * x.w3.toNat

theorem toNat_lt (x : UInt256) : x.toNat < 2^256 := by
  have h0 : x.w0.toNat < 2^64 := x.w0.toBitVec.isLt
  have h1 : x.w1.toNat < 2^64 := x.w1.toBitVec.isLt
  have h2 : x.w2.toNat < 2^64 := x.w2.toBitVec.isLt
  have h3 : x.w3.toNat < 2^64 := x.w3.toBitVec.isLt
  unfold toNat
  omega

/-- Single-limb addition with carry out (`0` or `1`). -/
def adc (a b carry : UInt64) : UInt64 × UInt64 :=
  let s1 := a + b
  let c1 : UInt64 := if s1 < a then 1 else 0
  let s2 := s1 + carry
  let c2 : UInt64 := if s2 < s1 then 1 else 0
  (s2, c1 + c2)

/-- 256-bit wrapping addition `x + y (mod 2^256)` returning `(result, carryOut)`. -/
def addWithCarry (x y : UInt256) : UInt256 × UInt64 :=
  let (r0, c0) := adc x.w0 y.w0 0
  let (r1, c1) := adc x.w1 y.w1 c0
  let (r2, c2) := adc x.w2 y.w2 c1
  let (r3, c3) := adc x.w3 y.w3 c2
  (⟨r0, r1, r2, r3⟩, c3)

def add (x y : UInt256) : UInt256 := (addWithCarry x y).1

/-- Single-limb subtraction with borrow out (`0` or `1`). -/
def sbb (a b borrow : UInt64) : UInt64 × UInt64 :=
  let d1 := a - b
  let b1 : UInt64 := if a < b then 1 else 0
  let d2 := d1 - borrow
  let b2 : UInt64 := if d1 < borrow then 1 else 0
  (d2, b1 + b2)

/-- 256-bit subtraction `x - y (mod 2^256)` returning `(result, borrowOut)`. -/
def subWithBorrow (x y : UInt256) : UInt256 × UInt64 :=
  let (r0, b0) := sbb x.w0 y.w0 0
  let (r1, b1) := sbb x.w1 y.w1 b0
  let (r2, b2) := sbb x.w2 y.w2 b1
  let (r3, b3) := sbb x.w3 y.w3 b2
  (⟨r0, r1, r2, r3⟩, b3)

def sub (x y : UInt256) : UInt256 := (subWithBorrow x y).1

def lt (x y : UInt256) : Bool :=
  if x.w3 != y.w3 then x.w3 < y.w3
  else if x.w2 != y.w2 then x.w2 < y.w2
  else if x.w1 != y.w1 then x.w1 < y.w1
  else x.w0 < y.w0

def le (x y : UInt256) : Bool :=
  !lt y x

def eq (x y : UInt256) : Bool :=
  (x.w0 == y.w0) && (x.w1 == y.w1) && (x.w2 == y.w2) && (x.w3 == y.w3)

def isZero (x : UInt256) : Bool :=
  (x.w0 == 0) && (x.w1 == 0) && (x.w2 == 0) && (x.w3 == 0)

/-- Exact 128-bit multiply-add: `a * b + c + carry = hi * 2^64 + lo`. -/
private def mac (a b c carry : UInt64) : UInt64 × UInt64 :=
  let pLo := mul64Lo a b
  let pHi := mul64Hi a b
  let (s1, k1) := adc pLo c carry
  let hi := pHi + k1
  (s1, hi)

/-- 512-bit product of two 256-bit integers `(lo256, hi256)` in 8 × `UInt64` limbs. -/
def mul512 (x y : UInt256) : UInt256 × UInt256 :=
  -- Row 0: x * y.w0
  let (r0, c) := mac x.w0 y.w0 0 0
  let (t1, c) := mac x.w1 y.w0 0 c
  let (t2, c) := mac x.w2 y.w0 0 c
  let (t3, t4) := mac x.w3 y.w0 0 c
  -- Row 1: x * y.w1
  let (r1, c) := mac x.w0 y.w1 t1 0
  let (u2, c) := mac x.w1 y.w1 t2 c
  let (u3, c) := mac x.w2 y.w1 t3 c
  let (u4, u5) := mac x.w3 y.w1 t4 c
  -- Row 2: x * y.w2
  let (r2, c) := mac x.w0 y.w2 u2 0
  let (v3, c) := mac x.w1 y.w2 u3 c
  let (v4, c) := mac x.w2 y.w2 u4 c
  let (v5, v6) := mac x.w3 y.w2 u5 c
  -- Row 3: x * y.w3
  let (r3, c) := mac x.w0 y.w3 v3 0
  let (r4, c) := mac x.w1 y.w3 v4 c
  let (r5, c) := mac x.w2 y.w3 v5 c
  let (r6, r7) := mac x.w3 y.w3 v6 c
  (⟨r0, r1, r2, r3⟩, ⟨r4, r5, r6, r7⟩)

def mul (x y : UInt256) : UInt256 := (mul512 x y).1

/-- Shift 256-bit integer left by 1 bit, returning `(shifted, topBit)`. -/
def shl1 (x : UInt256) : UInt256 × UInt64 :=
  let b0 := x.w0 >>> 63
  let b1 := x.w1 >>> 63
  let b2 := x.w2 >>> 63
  let b3 := x.w3 >>> 63
  (⟨x.w0 <<< 1, (x.w1 <<< 1) ||| b0, (x.w2 <<< 1) ||| b1, (x.w3 <<< 1) ||| b2⟩, b3)

/-- 512-by-256 binary long division step (256 steps). -/
private def div512Step (rem q lo d : UInt256) (stepsLeft : Nat) : UInt256 :=
  match stepsLeft with
  | 0 => q
  | n + 1 =>
    let (loNext, topBit) := shl1 lo
    let (remShifted0, remOv) := shl1 rem
    let remShifted : UInt256 := ⟨remShifted0.w0 ||| topBit, remShifted0.w1, remShifted0.w2, remShifted0.w3⟩
    let (qShifted, _) := shl1 q
    if (remOv == 1) || le d remShifted then
      let remNext := sub remShifted d
      let qNext : UInt256 := ⟨qShifted.w0 ||| 1, qShifted.w1, qShifted.w2, qShifted.w3⟩
      div512Step remNext qNext loNext d n
    else
      div512Step remShifted qShifted loNext d n

/-- Exact `floor((a * b) / d)` in full 256-bit precision via 512-bit intermediate product. -/
def mulDivDown (a b d : UInt256) : UInt256 :=
  if isZero d then zero
  else
    let (lo, hi) := mul512 a b
    div512Step hi zero lo d 256

/-! ### Formal `UInt256` Limb Proofs (Zero `sorry`) -/

private theorem adc_spec (a b c : UInt64) (hc : c.toNat ≤ 1) :
    let (s, k) := adc a b c
    s.toNat + 2^64 * k.toNat = a.toNat + b.toNat + c.toNat := by
  unfold adc
  have ha : a.toNat < 2^64 := a.toBitVec.isLt
  have hb : b.toNat < 2^64 := b.toBitVec.isLt
  have hs1 : (a + b).toNat = (a.toNat + b.toNat) % 2^64 := BitVec.toNat_add a.toBitVec b.toBitVec
  have hs2 : ((a + b) + c).toNat = ((a + b).toNat + c.toNat) % 2^64 := BitVec.toNat_add _ _
  have hlt1 : (a + b < a) ↔ (a + b).toNat < a.toNat := Iff.rfl
  have hlt2 : ((a + b) + c < a + b) ↔ ((a + b) + c).toNat < (a + b).toNat := Iff.rfl
  by_cases h1 : a + b < a <;> by_cases h2 : (a + b) + c < a + b
  · simp only [h1, h2, ↓reduceIte]
    have hc1 : (a + b).toNat < a.toNat := hlt1.mp h1
    have hc2 : ((a + b) + c).toNat < (a + b).toNat := hlt2.mp h2
    have h11 : (1 + 1 : UInt64).toNat = 2 := by decide
    rw [h11]
    omega
  · simp only [h1, h2, ↓reduceIte]
    have hc1 : (a + b).toNat < a.toNat := hlt1.mp h1
    have hc2 : ¬((a + b) + c).toNat < (a + b).toNat := fun h => h2 (hlt2.mpr h)
    have h10 : (1 + 0 : UInt64).toNat = 1 := by decide
    rw [h10]
    omega
  · simp only [h1, h2, ↓reduceIte]
    have hc1 : ¬(a + b).toNat < a.toNat := fun h => h1 (hlt1.mpr h)
    have hc2 : ((a + b) + c).toNat < (a + b).toNat := hlt2.mp h2
    have h01 : (0 + 1 : UInt64).toNat = 1 := by decide
    rw [h01]
    omega
  · simp only [h1, h2, ↓reduceIte]
    have hc1 : ¬(a + b).toNat < a.toNat := fun h => h1 (hlt1.mpr h)
    have hc2 : ¬((a + b) + c).toNat < (a + b).toNat := fun h => h2 (hlt2.mpr h)
    have h00 : (0 + 0 : UInt64).toNat = 0 := by decide
    rw [h00]
    omega

private theorem u64_eq_of_toNat {a b : UInt64} (h : a.toNat = b.toNat) : a = b :=
  congrArg UInt64.mk (BitVec.eq_of_toNat_eq h)

private theorem adc_carry_le (a b c : UInt64) (hc : c.toNat ≤ 1) :
    (adc a b c).2.toNat ≤ 1 := by
  have h := adc_spec a b c hc
  have ha : a.toNat < 2^64 := a.toBitVec.isLt
  have hb : b.toNat < 2^64 := b.toBitVec.isLt
  dsimp only at h
  omega

theorem addWithCarry_spec (x y : UInt256) :
    let (r, c) := addWithCarry x y
    r.toNat + 2^256 * c.toNat = x.toNat + y.toNat := by
  unfold addWithCarry toNat
  have hc0 : (0 : UInt64).toNat ≤ 1 := by decide
  have h0 := adc_spec x.w0 y.w0 0 hc0
  have hc1 := adc_carry_le x.w0 y.w0 0 hc0
  have h1 := adc_spec x.w1 y.w1 (adc x.w0 y.w0 0).2 hc1
  have hc2 := adc_carry_le x.w1 y.w1 (adc x.w0 y.w0 0).2 hc1
  have h2 := adc_spec x.w2 y.w2 (adc x.w1 y.w1 (adc x.w0 y.w0 0).2).2 hc2
  have hc3 := adc_carry_le x.w2 y.w2 (adc x.w1 y.w1 (adc x.w0 y.w0 0).2).2 hc2
  have h3 := adc_spec x.w3 y.w3 (adc x.w2 y.w2 (adc x.w1 y.w1 (adc x.w0 y.w0 0).2).2).2 hc3
  have hz : (0 : UInt64).toNat = 0 := rfl
  dsimp only at h0 h1 h2 h3 ⊢
  omega

theorem eq_iff (x y : UInt256) : eq x y = true ↔ x.toNat = y.toNat := by
  unfold eq toNat
  have hx0 : x.w0.toNat < 2^64 := x.w0.toBitVec.isLt
  have hx1 : x.w1.toNat < 2^64 := x.w1.toBitVec.isLt
  have hx2 : x.w2.toNat < 2^64 := x.w2.toBitVec.isLt
  have hy0 : y.w0.toNat < 2^64 := y.w0.toBitVec.isLt
  have hy1 : y.w1.toNat < 2^64 := y.w1.toBitVec.isLt
  have hy2 : y.w2.toNat < 2^64 := y.w2.toBitVec.isLt
  simp only [Bool.and_eq_true, beq_iff_eq]
  constructor
  · rintro ⟨⟨⟨h0, h1⟩, h2⟩, h3⟩
    rw [h0, h1, h2, h3]
  · intro h
    exact ⟨⟨⟨u64_eq_of_toNat (by omega), u64_eq_of_toNat (by omega)⟩,
             u64_eq_of_toNat (by omega)⟩, u64_eq_of_toNat (by omega)⟩

theorem lt_iff (x y : UInt256) : lt x y = true ↔ x.toNat < y.toNat := by
  unfold lt toNat
  have hx0 : x.w0.toNat < 2^64 := x.w0.toBitVec.isLt
  have hx1 : x.w1.toNat < 2^64 := x.w1.toBitVec.isLt
  have hx2 : x.w2.toNat < 2^64 := x.w2.toBitVec.isLt
  have hx3 : x.w3.toNat < 2^64 := x.w3.toBitVec.isLt
  have hy0 : y.w0.toNat < 2^64 := y.w0.toBitVec.isLt
  have hy1 : y.w1.toNat < 2^64 := y.w1.toBitVec.isLt
  have hy2 : y.w2.toNat < 2^64 := y.w2.toBitVec.isLt
  have hy3 : y.w3.toNat < 2^64 := y.w3.toBitVec.isLt
  have hlt0 : (x.w0 < y.w0) ↔ x.w0.toNat < y.w0.toNat := Iff.rfl
  have hlt1 : (x.w1 < y.w1) ↔ x.w1.toNat < y.w1.toNat := Iff.rfl
  have hlt2 : (x.w2 < y.w2) ↔ x.w2.toNat < y.w2.toNat := Iff.rfl
  have hlt3 : (x.w3 < y.w3) ↔ x.w3.toNat < y.w3.toNat := Iff.rfl
  by_cases h3 : x.w3 = y.w3
  · have hw3 : x.w3.toNat = y.w3.toNat := congrArg UInt64.toNat h3
    simp [h3]
    by_cases h2 : x.w2 = y.w2
    · have hw2 : x.w2.toNat = y.w2.toNat := congrArg UInt64.toNat h2
      simp [h2]
      by_cases h1 : x.w1 = y.w1
      · have hw1 : x.w1.toNat = y.w1.toNat := congrArg UInt64.toNat h1
        simp [h1, decide_eq_true_eq, hlt0]
      · have hne : x.w1.toNat ≠ y.w1.toNat := fun he => h1 (u64_eq_of_toNat he)
        simp [h1, decide_eq_true_eq, hlt1]; constructor <;> intro <;> omega
    · have hne : x.w2.toNat ≠ y.w2.toNat := fun he => h2 (u64_eq_of_toNat he)
      simp [h2, decide_eq_true_eq, hlt2]; constructor <;> intro <;> omega
  · have hne : x.w3.toNat ≠ y.w3.toNat := fun he => h3 (u64_eq_of_toNat he)
    simp [h3, decide_eq_true_eq, hlt3]; constructor <;> intro <;> omega

end UInt256
end Helium.Math
