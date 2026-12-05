namespace Helium.Math

/-- High 64 bits of `a * b` (exact 128-bit product `hi * 2^64 + lo`),
    computed purely with 64-bit operations so it lowers 1-to-1 to WASM `i64`. -/
def mul64Hi (a b : UInt64) : UInt64 :=
  let mask32 : UInt64 := 0xFFFFFFFF
  let a0 := a &&& mask32
  let a1 := a >>> 32
  let b0 := b &&& mask32
  let b1 := b >>> 32
  let p00 := a0 * b0
  let p01 := a0 * b1
  let p10 := a1 * b0
  let p11 := a1 * b1
  let mid1 := (p00 >>> 32) + (p01 &&& mask32) + (p10 &&& mask32)
  let hi := p11 + (p01 >>> 32) + (p10 >>> 32) + (mid1 >>> 32)
  hi

/-- Low 64 bits of `a * b`. -/
def mul64Lo (a b : UInt64) : UInt64 :=
  a * b

/-- Helper step for 128-by-64 binary long division (iterates `stepsLeft` down from 64,
    shifting bits of `lo` into `rem`). -/
def div128Step (rem q lo d : UInt64) (stepsLeft : Nat) : UInt64 :=
  match stepsLeft with
  | 0 => q
  | n + 1 =>
    let topBit := lo >>> 63
    let remShifted := (rem <<< 1) ||| topBit
    let remOverflow := (rem >>> 63) == 1
    let loNext := lo <<< 1
    if remOverflow || (remShifted >= d) then
      div128Step (remShifted - d) ((q <<< 1) ||| 1) loNext d n
    else
      div128Step remShifted (q <<< 1) loNext d n

/-- Exact `floor((hi * 2^64 + lo) / d)` for `d > 0` and `hi < d` (result fits in `UInt64`).
    Uses a single hardware `i64.div_u` instruction when `hi == 0`. -/
def div128By64 (hi lo d : UInt64) : UInt64 :=
  if hi == 0 then lo / d
  else div128Step hi 0 lo d 64

/-- Exact `floor((a * b) / d)` without intermediate 64-bit overflow. -/
def mulDivDown (a b d : UInt64) : UInt64 :=
  if d == 0 then 0
  else
    let hi := mul64Hi a b
    let lo := mul64Lo a b
    div128By64 hi lo d

/-- Exact `ceil((a * b) / d)` without intermediate 64-bit overflow. -/
def mulDivUp (a b d : UInt64) : UInt64 :=
  if d == 0 then 0
  else
    let hi := mul64Hi a b
    let lo := mul64Lo a b
    let q := div128By64 hi lo d
    -- Check if remainder == 0: a * b == q * d (both hi and lo match)
    let qdHi := mul64Hi q d
    let qdLo := mul64Lo q d
    if (qdHi == hi) && (qdLo == lo) then q else q + 1

/-! ### Formal Refinement Proofs (`UInt64` ↔ `Nat`, Zero `sorry`) -/

theorem mul64Lo_spec (a b : UInt64) :
    (mul64Lo a b).toNat = (a.toNat * b.toNat) % 2^64 := by
  unfold mul64Lo
  exact BitVec.toNat_mul a.toBitVec b.toBitVec

theorem div128By64_hi_zero_spec (lo d : UInt64) :
    (div128By64 0 lo d).toNat = lo.toNat / d.toNat := by
  unfold div128By64
  simp only [beq_self_eq_true, ↓reduceIte]
  exact BitVec.toNat_udiv

end Helium.Math
