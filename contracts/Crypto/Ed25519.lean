import Helium.Math.UInt256
import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi
import Crypto.Field25519
import Crypto.Sha512

namespace Contracts.Crypto.Ed25519

open Helium.Math
open Helium.IR
open Helium.Stylus
open Contracts.Crypto.Field25519

/-! ### Ed25519 Extended Twisted Edwards Coordinates (`-x^2 + y^2 = 1 + d x^2 y^2`)

Extended coordinates `(X, Y, Z, T)` represent affine `(X/Z, Y/Z)` with `T = X*Y/Z`.
Using Hisil–Wong–Carter–Dawson unified addition (`a = -1`), addition is complete
for all points on the prime-order subgroup and requires zero field inversions.
-/

structure ExtPoint where
  X : Nat
  Y : Nat
  Z : Nat
  T : Nat
  deriving Repr, BEq

/-- Canonical RFC 8032 Ed25519 base point `B = (Bx, By)` where `By = 4/5 mod P25519`. -/
def ED25519_BX : UInt256 :=
  ⟨0xC9562D608F25D51A, 0x692CC7609525A7B2, 0xC0A4E231FDD6DC5C, 0x216936D3CD6E53FE⟩

def ED25519_BY : UInt256 :=
  ⟨0x6666666666666658, 0x6666666666666666, 0x6666666666666666, 0x6666666666666666⟩

def ED25519_BX_NAT : Nat := 0x216936D3CD6E53FEC0A4E231FDD6DC5C692CC7609525A7B2C9562D608F25D51A
def ED25519_BY_NAT : Nat := 0x6666666666666666666666666666666666666666666666666666666666666658
def ED25519_D_NAT  : Nat := 0x52036CEE2B6FFE738CC740797779E89800700A4D4141D8AB75EB4DCA135978A3

/-- Fast GMP-backed canonical `Nat` arithmetic mod `P25519 = 2^255 - 19` for kernel proofs. -/
def fAdd (x y : Nat) : Nat := (x + y) % P25519_NAT
def fSub (x y : Nat) : Nat := (x + P25519_NAT - (y % P25519_NAT)) % P25519_NAT
def fMul (x y : Nat) : Nat := (x * y) % P25519_NAT
def fSq  (x : Nat)   : Nat := fMul x x

def isOnEd25519Fast (x y : Nat) : Bool :=
  let x2 := fSq x
  let y2 := fSq y
  fSub y2 x2 == fAdd 1 (fMul ED25519_D_NAT (fMul x2 y2))

/-- `2 * d mod P25519` for the unified extended addition formula (for WASM emission). -/
def ED25519_2D : UInt256 :=
  let m := (2 * ED25519_D_NAT) % P25519_NAT
  { w0 := (m % 2^64).toUInt64
    w1 := ((m / 2^64) % 2^64).toUInt64
    w2 := ((m / 2^128) % 2^64).toUInt64
    w3 := ((m / 2^192) % 2^64).toUInt64 }

def ED25519_2D_NAT : Nat := (2 * ED25519_D_NAT) % P25519_NAT

def ed25519Neutral : ExtPoint :=
  { X := 0, Y := 1, Z := 1, T := 0 }

def ed25519Base : ExtPoint :=
  { X := ED25519_BX_NAT, Y := ED25519_BY_NAT, Z := 1, T := fMul ED25519_BX_NAT ED25519_BY_NAT }

/-- Projective equality `(X1/Z1, Y1/Z1) == (X2/Z2, Y2/Z2)` without inversion. -/
def eqProj (p q : ExtPoint) : Bool :=
  fMul p.X q.Z == fMul q.X p.Z &&
  fMul p.Y q.Z == fMul q.Y p.Z

/-- Unified complete extended-coordinate addition on Ed25519 (`a = -1`, `k = 2*d`). -/
def ed25519Add (p q : ExtPoint) : ExtPoint :=
  let a := fMul (fSub p.Y p.X) (fSub q.Y q.X)
  let b := fMul (fAdd p.Y p.X) (fAdd q.Y q.X)
  let c := fMul (fMul p.T ED25519_2D_NAT) q.T
  let d := fMul (fAdd p.Z p.Z) q.Z
  let e := fSub b a
  let f := fSub d c
  let g := fAdd d c
  let h := fAdd b a
  { X := fMul e f
    Y := fMul g h
    Z := fMul f g
    T := fMul e h }

/-- Dedicated point doubling on Ed25519 (`ed25519Add p p`). -/
def ed25519Double (p : ExtPoint) : ExtPoint :=
  let a := fSq p.X
  let b := fSq p.Y
  let c := fAdd (fSq p.Z) (fSq p.Z)
  let d := fSub 0 a
  let e := fSub (fSub (fSq (fAdd p.X p.Y)) a) b
  let g := fAdd d b
  let f := fSub g c
  let h := fSub d b
  { X := fMul e f
    Y := fMul g h
    Z := fMul f g
    T := fMul e h }

/-- Constant-structure double-and-add scalar multiplication `[s]P` (MSB-first over `bits` bits). -/
def ed25519ScalarMulAux (p : ExtPoint) (s : Nat) : Nat → ExtPoint → ExtPoint
  | 0, acc => acc
  | n + 1, acc =>
    let dbl := ed25519Double acc
    let next := if ((s >>> n) &&& 1) != 0 then ed25519Add dbl p else dbl
    ed25519ScalarMulAux p s n next

def ed25519ScalarMul (p : ExtPoint) (s : Nat) (bits : Nat := 256) : ExtPoint :=
  ed25519ScalarMulAux p s bits ed25519Neutral

/-- Core Ed25519 signature equation check: `[s]B == R + [h]A` in projective coordinates. -/
def ed25519VerifyEquation (R A : ExtPoint) (s h : Nat) (bits : Nat := 256) : Bool :=
  let lhs := ed25519ScalarMul ed25519Base s bits
  let rhs := ed25519Add R (ed25519ScalarMul A h bits)
  eqProj lhs rhs

/-! ### Formal Ed25519 Group & Verification Proofs (Zero `sorry`) -/

theorem ed25519_bx_toNat : ED25519_BX.toNat = ED25519_BX_NAT := by decide
theorem ed25519_by_toNat : ED25519_BY.toNat = ED25519_BY_NAT := by decide
theorem ed25519_d_toNat  : ED25519_D.toNat  = ED25519_D_NAT  := by decide

/-- RFC 8032 base point `B = (ED25519_BX, ED25519_BY)` satisfies `-x^2 + y^2 = 1 + d*x^2*y^2 (mod P25519)`. -/
theorem ed25519_base_on_curve : isOnEd25519Fast ED25519_BX_NAT ED25519_BY_NAT = true := by
  decide

/-- Neutral element `O = (0, 1, 1, 0)` is a left identity for `ed25519Add` on `B`. -/
theorem ed25519_neutral_add_left :
    eqProj (ed25519Add ed25519Neutral ed25519Base) ed25519Base = true := by
  decide

/-- Dedicated `ed25519Double` agrees projectively with `ed25519Add B B`. -/
theorem ed25519_double_eq_add_base :
    eqProj (ed25519Double ed25519Base) (ed25519Add ed25519Base ed25519Base) = true := by
  decide

/-- Sanity check of the Ed25519 verification equation: `[2]B == B + [1]B`. -/
theorem ed25519_verify_eq_2B :
    ed25519VerifyEquation ed25519Base ed25519Base 2 1 4 = true := by
  decide

/-- RFC 8032 decompression constants: `sqrt(-1) = 2^((p-1)/4) mod p` and `(p-5)/8`. -/
def ED25519_SQRT_M1 : UInt256 :=
  ⟨0xC4EE1B274A0EA0B0, 0x2F431806AD2FE478, 0x2B4D00993DFBD7A7, 0x2B8324804FC1DF0B⟩

def ED25519_SQRT_M1_NAT : Nat := 0x2B8324804FC1DF0B2B4D00993DFBD7A72F431806AD2FE478C4EE1B274A0EA0B0

def ED25519_PM5_DIV8 : UInt256 :=
  ⟨0xFFFFFFFFFFFFFFFD, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0x0FFFFFFFFFFFFFFF⟩

def ED25519_PM5_DIV8_NAT : Nat := 0x0FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFD

theorem ed25519_sqrt_m1_toNat : ED25519_SQRT_M1.toNat = ED25519_SQRT_M1_NAT := by decide
theorem ed25519_sqrt_m1_sq : (ED25519_SQRT_M1_NAT * ED25519_SQRT_M1_NAT) % P25519_NAT = P25519_NAT - 1 := by decide
theorem ed25519_pm5_div8_spec : ED25519_PM5_DIV8_NAT * 8 + 5 = P25519_NAT := by decide

/-! ### Compact Zero-LLVM Stylus WASM Codegen (`ed25519_precompile.wasm`)

Uses 32-byte little-endian 4-limb slots in linear memory with reusable WasmIR helper functions:
- `fe_add(dst, a, b)`      : 256-bit add mod `2^255 - 19`
- `fe_sub(dst, a, b)`      : 256-bit sub mod `2^255 - 19`
- `fe_mul(dst, a, b)`      : full 256×256 → 512-bit schoolbook mul + `2^256 ≡ 38` reduction
- `ed_add(dst, p, q)`      : Hisil–Wong–Carter–Dawson extended point addition (`128 B` per point)
- `ed_scalarmul(dst, p, s)`: 256-bit scalar multiplication `[s]P`
-/

def abiMethods : List AbiMethod := [
  { name := "isOnEd25519", selector := 0xed255191,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true },
  { name := "mulMod25519", selector := 0xed255192,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true },
  { name := "verifyEd25519Eq", selector := 0xed255193,
    params := [("rx", .uint256), ("ry", .uint256), ("ax", .uint256), ("ay", .uint256),
               ("s", .uint256), ("h", .uint256)],
    returns := [.uint256], isView := true },
  { name := "verifyEd25519", selector := 0xed255195,
    params := [("pubkey", .bytes32), ("sigR", .bytes32), ("sigS", .bytes32)],
    returns := [.uint256], isView := true }
]

private def storeLimb (ptrLocal : Nat) (limbOff : Nat) (valInstrs : List Instr) : List Instr :=
  [.localGet ptrLocal] ++ valInstrs ++ [.i64Store 3 limbOff]

private def loadLimb (ptrLocal : Nat) (limbOff : Nat) : List Instr :=
  [.localGet ptrLocal, .i64Load 3 limbOff]

/-- Helper function indices in `buildEd25519Module` (after `standardImports`). -/
private def fnFeAdd (base : Nat) : Nat := base + 0
private def fnFeSub (base : Nat) : Nat := base + 1
private def fnFeMul (base : Nat) : Nat := base + 2
private def fnEdAdd (base : Nat) : Nat := base + 3
private def fnEdScalarMul (base : Nat) : Nat := base + 4
private def fnBeToLe (base : Nat) : Nat := base + 5
private def fnFePow (base : Nat) : Nat := base + 6
private def fnEdDecompress (base : Nat) : Nat := base + 7
private def fnSha512 (base : Nat) : Nat := base + 8

/-- Emit `fe_add(dst: i32, a: i32, b: i32)` computing `(a + b) mod (2^255 - 19)`. -/
private def makeFeAddFn : FuncDef :=
  -- params: 0=dst, 1=a, 2=b
  -- locals: 3..6 = r0..r3, 7 = carry, 8 = tmp, 9..12 = t0..t3, 13..16 = p0..p3
  let adc (off r : Nat) : List Instr := [
    .localGet 1, .i64Load 3 off, .localGet 2, .i64Load 3 off, .i64Add, .localSet 8,
    .localGet 8, .localGet 1, .i64Load 3 off, .i64LtU, .i64ExtendI32U,
    .localGet 8, .localGet 7, .i64Add, .localSet r,
    .localGet r, .localGet 8, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 7
  ]
  let sbb (r p t : Nat) : List Instr := [
    .localGet r, .localGet p, .i64Sub, .localSet 8,
    .localGet r, .localGet p, .i64LtU, .i64ExtendI32U,
    .localGet 8, .localGet 7, .i64Sub, .localSet t,
    .localGet 8, .localGet 7, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 7
  ]
  { name := "fe_add"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := List.replicate 14 .i64
    body := List.flatten [
      [.i64Const 0, .localSet 7],
      adc 0 3, adc 8 4, adc 16 5, adc 24 6,
      -- Reduce if carry != 0 or r >= P25519
      [.i64Const 0xFFFFFFFFFFFFFFED, .localSet 13,
       .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 14,
       .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 15,
       .i64Const 0x7FFFFFFFFFFFFFFF, .localSet 16,
       -- If carry != 0, we know r + 2^256 >= P25519; subtract P25519 (note carry cancels borrow)
       .localGet 7, .i64Const 0, .i64Ne,
       .ifElse .empty (
         [.i64Const 0, .localSet 7] ++ sbb 3 13 9 ++ sbb 4 14 10 ++ sbb 5 15 11 ++ sbb 6 16 12 ++
         [.localGet 9, .localSet 3, .localGet 10, .localSet 4, .localGet 11, .localSet 5, .localGet 12, .localSet 6]
       ) []],
      -- Standard conditional subtract P25519
      [.i64Const 0, .localSet 7],
      sbb 3 13 9, sbb 4 14 10, sbb 5 15 11, sbb 6 16 12,
      [.localGet 7, .i64Eqz,
       .ifElse .empty [
         .localGet 9, .localSet 3, .localGet 10, .localSet 4,
         .localGet 11, .localSet 5, .localGet 12, .localSet 6
       ] [],
       .localGet 0, .localGet 3, .i64Store 3 0,
       .localGet 0, .localGet 4, .i64Store 3 8,
       .localGet 0, .localGet 5, .i64Store 3 16,
       .localGet 0, .localGet 6, .i64Store 3 24]
    ] }

/-- Emit `fe_sub(dst: i32, a: i32, b: i32)` computing `(a - b) mod (2^255 - 19)`. -/
private def makeFeSubFn : FuncDef :=
  -- params: 0=dst, 1=a, 2=b
  -- locals: 3..6 = r0..r3, 7 = borrow/carry, 8 = tmp, 9..12 = p0..p3
  let sbb (off r : Nat) : List Instr := [
    .localGet 1, .i64Load 3 off, .localGet 2, .i64Load 3 off, .i64Sub, .localSet 8,
    .localGet 1, .i64Load 3 off, .localGet 2, .i64Load 3 off, .i64LtU, .i64ExtendI32U,
    .localGet 8, .localGet 7, .i64Sub, .localSet r,
    .localGet 8, .localGet 7, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 7
  ]
  let adcP (r p : Nat) : List Instr := [
    .localGet r, .localGet p, .i64Add, .localSet 8,
    .localGet 8, .localGet r, .i64LtU, .i64ExtendI32U,
    .localGet 8, .localGet 7, .i64Add, .localSet r,
    .localGet r, .localGet 8, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 7
  ]
  { name := "fe_sub"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := List.replicate 10 .i64
    body := List.flatten [
      [.i64Const 0, .localSet 7],
      sbb 0 3, sbb 8 4, sbb 16 5, sbb 24 6,
      [.localGet 7, .i64Const 0, .i64Ne,
       .ifElse .empty (
         [.i64Const 0xFFFFFFFFFFFFFFED, .localSet 9,
          .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 10,
          .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 11,
          .i64Const 0x7FFFFFFFFFFFFFFF, .localSet 12,
          .i64Const 0, .localSet 7] ++
         adcP 3 9 ++ adcP 4 10 ++ adcP 5 11 ++ adcP 6 12
       ) [],
       .localGet 0, .localGet 3, .i64Store 3 0,
       .localGet 0, .localGet 4, .i64Store 3 8,
       .localGet 0, .localGet 5, .i64Store 3 16,
       .localGet 0, .localGet 6, .i64Store 3 24]
    ] }

/-- Emit `fe_mul(dst: i32, a: i32, b: i32)` computing `(a * b) mod (2^255 - 19)`.
    Uses 8 × 32-bit limbs (`u32 * u32 -> u64`) into 16 accumulator limbs at scratch `0x5000`,
    then folds high 8 limbs using `2^256 ≡ 38 (mod 2^255 - 19)`. Very compact (~500 B WASM)! -/
private def makeFeMulFn : FuncDef :=
  -- params: 0=dst, 1=a, 2=b
  -- locals (i32): 3=i, 4=j, 5=idx
  -- locals (i64): 6=ai, 7=bj, 8=prod, 9=carry, 10=acc, 11..14=r0..r3, 15..18=t0..t3, 19=tmp
  let accBase : UInt32 := 0x5000 -- 16 * 8 = 128 bytes scratch for 32-bit limbs (stored as u64)
  let sbbP (r t : Nat) (pVal : UInt64) : List Instr := [
    .localGet r, .i64Const pVal, .i64Sub, .localSet 19,
    .localGet r, .i64Const pVal, .i64LtU, .i64ExtendI32U,
    .localGet 19, .localGet 9, .i64Sub, .localSet t,
    .localGet 19, .localGet 9, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 9
  ]
  let reduceOnce : List Instr := List.flatten [
    [.i64Const 0, .localSet 9],
    sbbP 11 15 0xFFFFFFFFFFFFFFED,
    sbbP 12 16 0xFFFFFFFFFFFFFFFF,
    sbbP 13 17 0xFFFFFFFFFFFFFFFF,
    sbbP 14 18 0x7FFFFFFFFFFFFFFF,
    [.localGet 9, .i64Eqz,
     .ifElse .empty [
       .localGet 15, .localSet 11, .localGet 16, .localSet 12,
       .localGet 17, .localSet 13, .localGet 18, .localSet 14
     ] []]
  ]
  { name := "fe_mul"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := [.i32, .i32, .i32] ++ List.replicate 14 .i64
    body := List.flatten [
      -- Zero 16 u64 accumulators at 0x5000..0x507F
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 16, .i32GeU, .brIf 1,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add,
           .i64Const 0, .i64Store 3 0,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ]],
      -- Schoolbook 8x8 multiplication of u32 limbs (each u32 fits in i64 via i64.load32_u?
      -- We don't have i64.load32_u in WasmIR, so load i32 and i64.extend_i32_u!)
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 8, .i32GeU, .brIf 1,
           .localGet 1, .localGet 3, .i32Const 2, .i32Shl, .i32Add,
           .i32Load 2 0, .i64ExtendI32U, .localSet 6,
           .i32Const 0, .localSet 4,
           .block .empty [
             .loop .empty [
               .localGet 4, .i32Const 8, .i32GeU, .brIf 1,
               .localGet 2, .localGet 4, .i32Const 2, .i32Shl, .i32Add,
               .i32Load 2 0, .i64ExtendI32U, .localSet 7,
               .localGet 6, .localGet 7, .i64Mul, .localSet 8,
               -- idx = i + j; acc[idx] += prod & 0xFFFFFFFF; acc[idx+1] += prod >> 32
               .localGet 3, .localGet 4, .i32Add, .localSet 5,
               .i32Const accBase, .localGet 5, .i32Const 3, .i32Shl, .i32Add,
               .i32Const accBase, .localGet 5, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
               .localGet 8, .i64Const 0xFFFFFFFF, .i64And, .i64Add,
               .i64Store 3 0,
               .i32Const accBase, .localGet 5, .i32Const 1, .i32Add, .i32Const 3, .i32Shl, .i32Add,
               .i32Const accBase, .localGet 5, .i32Const 1, .i32Add, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
               .localGet 8, .i64Const 32, .i64ShrU, .i64Add,
               .i64Store 3 0,
               .localGet 4, .i32Const 1, .i32Add, .localSet 4,
               .br 0
             ]
           ],
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ]],
      -- Fold high 8 limbs into low 8 limbs: acc[i] += acc[i+8] * 38
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 8, .i32GeU, .brIf 1,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
           .i32Const accBase, .localGet 3, .i32Const 8, .i32Add, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
           .i64Const 38, .i64Mul, .i64Add,
           .i64Store 3 0,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ]],
      -- Propagate carries across low 8 limbs twice (folding top carry * 38 back into limb 0)
      [.i64Const 0, .localSet 9,
       .i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 8, .i32GeU, .brIf 1,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
           .localGet 9, .i64Add, .localSet 10,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add,
           .localGet 10, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 0,
           .localGet 10, .i64Const 32, .i64ShrU, .localSet 9,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ],
       -- Second carry pass starting with carry = carry * 38
       .localGet 9, .i64Const 38, .i64Mul, .localSet 9,
       .i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 8, .i32GeU, .brIf 1,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
           .localGet 9, .i64Add, .localSet 10,
           .i32Const accBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add,
           .localGet 10, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 0,
           .localGet 10, .i64Const 32, .i64ShrU, .localSet 9,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ],
       -- Pack 8 u32 limbs into 4 u64 limbs r0..r3 (note: if final carry != 0, add carry*38 into r0)
       .i32Const accBase, .i64Load 3 0,
       .i32Const accBase, .i64Load 3 8, .i64Const 32, .i64Shl, .i64Or, .localSet 11,
       .i32Const accBase, .i64Load 3 16,
       .i32Const accBase, .i64Load 3 24, .i64Const 32, .i64Shl, .i64Or, .localSet 12,
       .i32Const accBase, .i64Load 3 32,
       .i32Const accBase, .i64Load 3 40, .i64Const 32, .i64Shl, .i64Or, .localSet 13,
       .i32Const accBase, .i64Load 3 48,
       .i32Const accBase, .i64Load 3 56, .i64Const 32, .i64Shl, .i64Or, .localSet 14],
      -- Reduce twice modulo P25519 = 2^255 - 19 (since result < 2^256 < 2 * P25519 + 38)
      reduceOnce, reduceOnce,
      [.localGet 0, .localGet 11, .i64Store 3 0,
       .localGet 0, .localGet 12, .i64Store 3 8,
       .localGet 0, .localGet 13, .i64Store 3 16,
       .localGet 0, .localGet 14, .i64Store 3 24]
    ] }

/-- Emit `ed_add(dst: i32, p: i32, q: i32)` for extended points (each 128 bytes: X@0, Y@32, Z@64, T@96).
    Uses scratch slots at `0x5100..0x52FF`. -/
private def makeEdAddFn (base : Nat) : FuncDef :=
  -- Scratch addresses (32 bytes each):
  let sA  : UInt32 := 0x5100
  let sB  : UInt32 := 0x5120
  let sC  : UInt32 := 0x5140
  let sD  : UInt32 := 0x5160
  let sE  : UInt32 := 0x5180
  let sF  : UInt32 := 0x51A0
  let sG  : UInt32 := 0x51C0
  let sH  : UInt32 := 0x51E0
  let sT1 : UInt32 := 0x5200
  let sT2 : UInt32 := 0x5220
  let s2D : UInt32 := 0x5240
  let storeConst (addr : UInt32) (v : UInt256) : List Instr := [
    .i32Const addr, .i64Const v.w0, .i64Store 3 0,
    .i32Const addr, .i64Const v.w1, .i64Store 3 8,
    .i32Const addr, .i64Const v.w2, .i64Store 3 16,
    .i32Const addr, .i64Const v.w3, .i64Store 3 24
  ]
  let call3 (f : Nat) (d a b : List Instr) : List Instr := d ++ a ++ b ++ [.call f]
  let pOf (off : UInt32) : List Instr := [.localGet 1, .i32Const off, .i32Add]
  let qOf (off : UInt32) : List Instr := [.localGet 2, .i32Const off, .i32Add]
  let dOf (off : UInt32) : List Instr := [.localGet 0, .i32Const off, .i32Add]
  { name := "ed_add"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := []
    body := List.flatten [
      storeConst s2D ED25519_2D,
      -- A = (Y1 - X1) * (Y2 - X2)
      call3 (fnFeSub base) [.i32Const sT1] (pOf 32) (pOf 0),
      call3 (fnFeSub base) [.i32Const sT2] (qOf 32) (qOf 0),
      call3 (fnFeMul base) [.i32Const sA] [.i32Const sT1] [.i32Const sT2],
      -- B = (Y1 + X1) * (Y2 + X2)
      call3 (fnFeAdd base) [.i32Const sT1] (pOf 32) (pOf 0),
      call3 (fnFeAdd base) [.i32Const sT2] (qOf 32) (qOf 0),
      call3 (fnFeMul base) [.i32Const sB] [.i32Const sT1] [.i32Const sT2],
      -- C = T1 * (2*d) * T2
      call3 (fnFeMul base) [.i32Const sT1] (pOf 96) [.i32Const s2D],
      call3 (fnFeMul base) [.i32Const sC] [.i32Const sT1] (qOf 96),
      -- D = (Z1 + Z1) * Z2
      call3 (fnFeAdd base) [.i32Const sT1] (pOf 64) (pOf 64),
      call3 (fnFeMul base) [.i32Const sD] [.i32Const sT1] (qOf 64),
      -- E = B - A, F = D - C, G = D + C, H = B + A
      call3 (fnFeSub base) [.i32Const sE] [.i32Const sB] [.i32Const sA],
      call3 (fnFeSub base) [.i32Const sF] [.i32Const sD] [.i32Const sC],
      call3 (fnFeAdd base) [.i32Const sG] [.i32Const sD] [.i32Const sC],
      call3 (fnFeAdd base) [.i32Const sH] [.i32Const sB] [.i32Const sA],
      -- X3 = E*F, Y3 = G*H, Z3 = F*G, T3 = E*H
      call3 (fnFeMul base) (dOf 0)  [.i32Const sE] [.i32Const sF],
      call3 (fnFeMul base) (dOf 32) [.i32Const sG] [.i32Const sH],
      call3 (fnFeMul base) (dOf 64) [.i32Const sF] [.i32Const sG],
      call3 (fnFeMul base) (dOf 96) [.i32Const sE] [.i32Const sH]
    ] }

/-- Emit `ed_scalarmul(dst: i32, p: i32, sPtr: i32, maxBit: i32)` computing `[s]P` (MSB-first). -/
private def makeEdScalarMulFn (base : Nat) : FuncDef :=
  -- params: 0=dst, 1=p, 2=sPtr, 3=maxBit (255 for 256-bit, 511 for 512-bit SHA-512 hash)
  -- locals: 4=bitIdx(i32), 5=limbIdx(i32), 6=bitOff(i32)
  { name := "ed_scalarmul"
    sig := { params := [.i32, .i32, .i32, .i32], results := [] }
    locals := [.i32, .i32, .i32]
    body := [
      -- Initialize dst = neutral (0, 1, 1, 0)
      .localGet 0, .i64Const 0, .i64Store 3 0,
      .localGet 0, .i64Const 0, .i64Store 3 8,
      .localGet 0, .i64Const 0, .i64Store 3 16,
      .localGet 0, .i64Const 0, .i64Store 3 24,
      .localGet 0, .i64Const 1, .i64Store 3 32,
      .localGet 0, .i64Const 0, .i64Store 3 40,
      .localGet 0, .i64Const 0, .i64Store 3 48,
      .localGet 0, .i64Const 0, .i64Store 3 56,
      .localGet 0, .i64Const 1, .i64Store 3 64,
      .localGet 0, .i64Const 0, .i64Store 3 72,
      .localGet 0, .i64Const 0, .i64Store 3 80,
      .localGet 0, .i64Const 0, .i64Store 3 88,
      .localGet 0, .i64Const 0, .i64Store 3 96,
      .localGet 0, .i64Const 0, .i64Store 3 104,
      .localGet 0, .i64Const 0, .i64Store 3 112,
      .localGet 0, .i64Const 0, .i64Store 3 120,
      -- Loop bitIdx = maxBit down to 0
      .localGet 3, .localSet 4,
      .block .empty [
        .loop .empty [
          .localGet 0, .localGet 0, .localGet 0, .call (fnEdAdd base),
          .localGet 4, .i32Const 6, .i32ShrU, .localSet 5,
          .localGet 4, .i32Const 63, .i32And, .localSet 6,
          .localGet 2, .localGet 5, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
          .localGet 6, .i64ExtendI32U, .i64ShrU, .i64Const 1, .i64And,
          .i64Const 0, .i64Ne,
          .ifElse .empty [
            .localGet 0, .localGet 0, .localGet 1, .call (fnEdAdd base)
          ] [],
          .localGet 4, .i32Eqz, .brIf 1,
          .localGet 4, .i32Const 1, .i32Sub, .localSet 4,
          .br 0
        ]
      ]
    ] }

/-- Helper `be_to_le(dstLe: i32, srcBe: i32)` to load a 32-byte ABI big-endian uint256 into 4 LE u64 limbs. -/
private def makeBeToLeFn : FuncDef :=
  -- params: 0=dstLe, 1=srcBe; locals: 2=i(i32), 3=acc(i64), 4=base(i32)
  let loadByte (b : Nat) : List Instr :=
    let shift : UInt64 := ((7 - b) * 8).toUInt64
    let step : List Instr := [.localGet 4, .i32Load8U 0 b, .i64ExtendI32U]
      ++ (if shift == 0 then [] else [.i64Const shift, .i64Shl])
    if b == 0 then step else step ++ [.i64Or]
  let load8Bytes : List Instr := (List.range 8).flatMap loadByte
  { name := "be_to_le"
    sig := { params := [.i32, .i32], results := [] }
    locals := [.i32, .i64, .i32]
    body := [
      .i32Const 0, .localSet 2,
      .block .empty [
        .loop .empty (
          [.localGet 2, .i32Const 4, .i32GeU, .brIf 1,
           .localGet 1, .i32Const 3, .localGet 2, .i32Sub, .i32Const 3, .i32Shl, .i32Add, .localSet 4]
          ++ load8Bytes ++
          [.localSet 3,
           .localGet 0, .localGet 2, .i32Const 3, .i32Shl, .i32Add, .localGet 3, .i64Store 3 0,
           .localGet 2, .i32Const 1, .i32Add, .localSet 2,
           .br 0]
        )
      ]
    ] }

private def emitEq256 (p1 p2 : UInt32) : List Instr := [
  .i32Const p1, .i64Load 3 0,  .i32Const p2, .i64Load 3 0,  .i64Eq,
  .i32Const p1, .i64Load 3 8,  .i32Const p2, .i64Load 3 8,  .i64Eq, .i32And,
  .i32Const p1, .i64Load 3 16, .i32Const p2, .i64Load 3 16, .i64Eq, .i32And,
  .i32Const p1, .i64Load 3 24, .i32Const p2, .i64Load 3 24, .i64Eq, .i32And
]

private def storeU256Const (addr : UInt32) (v : UInt256) : List Instr := [
  .i32Const addr, .i64Const v.w0, .i64Store 3 0,
  .i32Const addr, .i64Const v.w1, .i64Store 3 8,
  .i32Const addr, .i64Const v.w2, .i64Store 3 16,
  .i32Const addr, .i64Const v.w3, .i64Store 3 24
]

/-- Emit `fe_pow(dst: i32, basePtr: i32, expPtr: i32)` computing `base^exp mod P25519` (255-bit MSB-first). -/
private def makeFePowFn (base : Nat) : FuncDef :=
  -- params: 0=dst, 1=basePtr, 2=expPtr; locals: 3=bitIdx, 4=limbIdx, 5=bitOff
  { name := "fe_pow"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := [.i32, .i32, .i32]
    body := [
      -- dst = 1
      .localGet 0, .i64Const 1, .i64Store 3 0,
      .localGet 0, .i64Const 0, .i64Store 3 8,
      .localGet 0, .i64Const 0, .i64Store 3 16,
      .localGet 0, .i64Const 0, .i64Store 3 24,
      .i32Const 254, .localSet 3,
      .block .empty [
        .loop .empty [
          .localGet 0, .localGet 0, .localGet 0, .call (fnFeMul base),
          .localGet 3, .i32Const 6, .i32ShrU, .localSet 4,
          .localGet 3, .i32Const 63, .i32And, .localSet 5,
          .localGet 2, .localGet 4, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
          .localGet 5, .i64ExtendI32U, .i64ShrU, .i64Const 1, .i64And,
          .i64Const 0, .i64Ne,
          .ifElse .empty [
            .localGet 0, .localGet 0, .localGet 1, .call (fnFeMul base)
          ] [],
          .localGet 3, .i32Eqz, .brIf 1,
          .localGet 3, .i32Const 1, .i32Sub, .localSet 3,
          .br 0
        ]
      ]
    ] }

/-- Emit `ed_decompress(dstExt: i32, enc32: i32) -> i32` implementing RFC 8032 §5.1.3 point decompression.
    Returns `1` and writes `(X, Y, 1, X*Y)` to `dstExt` if valid; returns `0` if invalid. -/
private def makeEdDecompressFn (base : Nat) : FuncDef :=
  let sY    : UInt32 := 0x5700
  let sY2   : UInt32 := 0x5720
  let sU    : UInt32 := 0x5740
  let sV    : UInt32 := 0x5760
  let sV3   : UInt32 := 0x5780
  let sUV7  : UInt32 := 0x57A0
  let sX    : UInt32 := 0x57C0
  let sVX2  : UInt32 := 0x57E0
  let sNegU : UInt32 := 0x5800
  let sOne  : UInt32 := 0x5820
  let sZero : UInt32 := 0x5840
  let sD    : UInt32 := 0x5860
  let sExp  : UInt32 := 0x5880
  let sSqrt : UInt32 := 0x58A0
  let c3 (f : Nat) (d a b : UInt32) : List Instr := [.i32Const d, .i32Const a, .i32Const b, .call f]
  let loadY : List Instr := [
    .i32Const sY, .localGet 1, .i64Load 3 0,  .i64Store 3 0,
    .i32Const sY, .localGet 1, .i64Load 3 8,  .i64Store 3 8,
    .i32Const sY, .localGet 1, .i64Load 3 16, .i64Store 3 16,
    .localGet 1, .i64Load 3 24, .localSet 3,
    .localGet 3, .i64Const 63, .i64ShrU, .localSet 2,
    .i32Const sY, .localGet 3, .i64Const 0x7FFFFFFFFFFFFFFF, .i64And, .i64Store 3 24
  ]
  let calcX : List Instr := List.flatten [
    c3 (fnFeMul base) sY2 sY sY,
    c3 (fnFeSub base) sU sY2 sOne,
    c3 (fnFeMul base) sV sD sY2,
    c3 (fnFeAdd base) sV sV sOne,
    c3 (fnFeMul base) sV3 sV sV,
    c3 (fnFeMul base) sV3 sV3 sV,
    c3 (fnFeMul base) sUV7 sV3 sV3,
    c3 (fnFeMul base) sUV7 sUV7 sV,
    c3 (fnFeMul base) sUV7 sUV7 sU,
    c3 (fnFePow base) sX sUV7 sExp,
    c3 (fnFeMul base) sX sX sV3,
    c3 (fnFeMul base) sX sX sU,
    c3 (fnFeMul base) sVX2 sX sX,
    c3 (fnFeMul base) sVX2 sVX2 sV
  ]
  let checkSqrt : List Instr := emitEq256 sVX2 sU ++ [
    .i32Eqz,
    .ifElse .empty (
      c3 (fnFeSub base) sNegU sZero sU ++
      emitEq256 sVX2 sNegU ++
      [.i32Eqz, .ifElse .empty [.i32Const 0, .ret] []] ++
      c3 (fnFeMul base) sX sX sSqrt
    ) []
  ]
  let fixSign : List Instr := emitEq256 sX sZero ++ [
    .localGet 2, .i64Const 1, .i64Eq, .i32And,
    .ifElse .empty [.i32Const 0, .ret] [],
    .i32Const sX, .i64Load 3 0, .i64Const 1, .i64And, .localGet 2, .i64Ne,
    .ifElse .empty (c3 (fnFeSub base) sX sZero sX) []
  ]
  let writeOut : List Instr :=
    (List.range 4).flatMap (fun i => [.localGet 0, .i32Const sX, .i64Load 3 (i*8), .i64Store 3 (i*8)]) ++
    (List.range 4).flatMap (fun i => [.localGet 0, .i32Const sY, .i64Load 3 (i*8), .i64Store 3 (32 + i*8)]) ++
    [.localGet 0, .i64Const 1, .i64Store 3 64,
     .localGet 0, .i64Const 0, .i64Store 3 72,
     .localGet 0, .i64Const 0, .i64Store 3 80,
     .localGet 0, .i64Const 0, .i64Store 3 88,
     .localGet 0, .i32Const 96, .i32Add, .localGet 0, .localGet 0, .i32Const 32, .i32Add, .call (fnFeMul base),
     .i32Const 1]
  { name := "ed_decompress"
    sig := { params := [.i32, .i32], results := [.i32] }
    locals := [.i64, .i64]
    body := List.flatten [
      storeU256Const sOne UInt256.one,
      storeU256Const sZero UInt256.zero,
      storeU256Const sD ED25519_D,
      storeU256Const sExp ED25519_PM5_DIV8,
      storeU256Const sSqrt ED25519_SQRT_M1,
      loadY, calcX, checkSqrt, fixSign, writeOut
    ] }

private def rfcCopyRA : List Instr := [
  .i32Const 0, .localSet 6,
  .block .empty [
    .loop .empty [
      .localGet 6, .i32Const 32, .i32GeU, .brIf 1,
      .i32Const 0x7000, .localGet 6, .i32Add,
      .i32Const 36, .localGet 6, .i32Add, .i32Load8U 0 0, .i32Store8 0 0,
      .i32Const 0x7020, .localGet 6, .i32Add,
      .i32Const 4, .localGet 6, .i32Add, .i32Load8U 0 0, .i32Store8 0 0,
      .localGet 6, .i32Const 1, .i32Add, .localSet 6,
      .br 0
    ]
  ]
]

private def rfcCopyMsg : List Instr := [
  .i32Const 0, .localSet 6,
  .block .empty [
    .loop .empty [
      .localGet 6, .localGet 0, .i32Const 100, .i32Sub, .i32GeU, .brIf 1,
      .i32Const 0x7040, .localGet 6, .i32Add,
      .i32Const 100, .localGet 6, .i32Add, .i32Load8U 0 0, .i32Store8 0 0,
      .localGet 6, .i32Const 1, .i32Add, .localSet 6,
      .br 0
    ]
  ]
]

private def rfcRunEq (base : Nat) : List Instr := [
  .i32Const 0x5460, .i32Const 0x5400, .i32Const 0x5420, .call (fnFeMul base),
  .i32Const 0x5480, .i32Const 0x5400, .i32Const 0x5580, .i32Const 255, .call (fnEdScalarMul base),
  .i32Const 0x5500, .i32Const 0x5380, .i32Const 0x5900, .i32Const 511, .call (fnEdScalarMul base),
  .i32Const 0x5500, .i32Const 0x5300, .i32Const 0x5500, .call (fnEdAdd base),
  .i32Const 0x55C0, .i32Const 0x5480, .i32Const 0x5540, .call (fnFeMul base),
  .i32Const 0x55E0, .i32Const 0x5500, .i32Const 0x54C0, .call (fnFeMul base),
  .i32Const 0x5600, .i32Const 0x54A0, .i32Const 0x5540, .call (fnFeMul base),
  .i32Const 0x5620, .i32Const 0x5520, .i32Const 0x54C0, .call (fnFeMul base)
]

private def makeVerifyRfc8032Instrs (base : Nat) (retBool : List Instr → List Instr) : List Instr :=
  List.flatten [
    [.localGet 0, .i32Const 100, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
     .i32Const 0x5380, .i32Const 4, .call (fnEdDecompress base),
     .i32Eqz, .ifElse .empty (retBool [.i32Const 0]) [],
     .i32Const 0x5300, .i32Const 36, .call (fnEdDecompress base),
     .i32Eqz, .ifElse .empty (retBool [.i32Const 0]) []],
    rfcCopyRA,
    rfcCopyMsg,
    [.i32Const 0x5900, .i32Const 0x7000, .localGet 0, .i32Const 36, .i32Sub, .call (fnSha512 base)],
    (List.range 4).flatMap fun i => [.i32Const 0x5580, .i32Const 68, .i64Load 3 (i*8), .i64Store 3 (i*8)],
    storeU256Const 0x5400 ED25519_BX,
    storeU256Const 0x5420 ED25519_BY,
    storeU256Const 0x5440 UInt256.one,
    rfcRunEq base,
    retBool (emitEq256 0x55C0 0x55E0 ++ emitEq256 0x5600 0x5620 ++ [.i32And])
  ]

private def makeEntrypoint (base : Nat) : FuncDef :=
  -- Memory layout for entrypoint:
  -- 0x5300: x / R (128 B)
  -- 0x5380: y / A (128 B)
  -- 0x5400: B (128 B)
  -- 0x5480: lhs = [s]B (128 B)
  -- 0x5500: rhs = R + [h]A (128 B)
  -- 0x5580: s (32 B), 0x55A0: h (32 B)
  -- 0x55C0..0x5680: temps
  let pR   : UInt32 := 0x5300
  let pA   : UInt32 := 0x5380
  let pB   : UInt32 := 0x5400
  let pLhs : UInt32 := 0x5480
  let pRhs : UInt32 := 0x5500
  let pS   : UInt32 := 0x5580
  let pH   : UInt32 := 0x55A0
  let t1   : UInt32 := 0x55C0
  let t2   : UInt32 := 0x55E0
  let t3   : UInt32 := 0x5600
  let t4   : UInt32 := 0x5620
  let tD   : UInt32 := 0x5640
  let tOne : UInt32 := 0x5660
  let retBool (condInstrs : List Instr) : List Instr :=
    condInstrs ++ [.i64ExtendI32U, .localSet 2] ++
    emitStoreBeU256FromI64 MemMap.returnBase 2 [.localGet 2] ++
    [.i32Const MemMap.returnBase.toUInt32, .i32Const 32, .call HookIdx.writeResult, .i32Const 0, .ret]
  let handleIsOnCurve : List Instr := List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
     .i32Const pR, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const pA, .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base),
     -- t1 = x^2, t2 = y^2, t3 = y^2 - x^2
     .i32Const t1, .i32Const pR, .i32Const pR, .call (fnFeMul base),
     .i32Const t2, .i32Const pA, .i32Const pA, .call (fnFeMul base),
     .i32Const t3, .i32Const t2, .i32Const t1, .call (fnFeSub base)],
    storeU256Const tD ED25519_D,
    storeU256Const tOne UInt256.one,
    [.i32Const t4, .i32Const t1, .i32Const t2, .call (fnFeMul base),
     .i32Const t4, .i32Const tD, .i32Const t4, .call (fnFeMul base),
     .i32Const t4, .i32Const tOne, .i32Const t4, .call (fnFeAdd base)],
    retBool (emitEq256 t3 t4)
  ]
  let handleMulMod : List Instr := List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
     .i32Const pR, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const pA, .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base),
     .i32Const t1, .i32Const pR, .i32Const pA, .call (fnFeMul base),
     -- Load 4 limbs of t1 into locals 2..5 and write BE uint256
     .i32Const t1, .i64Load 3 0,  .localSet 2,
     .i32Const t1, .i64Load 3 8,  .localSet 3,
     .i32Const t1, .i64Load 3 16, .localSet 4,
     .i32Const t1, .i64Load 3 24, .localSet 5],
    emitStoreBeU256Limbs MemMap.returnBase 2,
    [.i32Const MemMap.returnBase.toUInt32, .i32Const 32, .call HookIdx.writeResult, .i32Const 0, .ret]
  ]
  let handleVerifyEq : List Instr := List.flatten [
    [.localGet 0, .i32Const 196, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
     -- Load R = (rx, ry, 1, rx*ry) at pR
     .i32Const pR, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const (pR + 32), .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base)],
    storeU256Const (pR + 64) UInt256.one,
    [.i32Const (pR + 96), .i32Const pR, .i32Const (pR + 32), .call (fnFeMul base),
     -- Load A = (ax, ay, 1, ax*ay) at pA
     .i32Const pA, .i32Const (MemMap.calldataBase + 68).toUInt32, .call (fnBeToLe base),
     .i32Const (pA + 32), .i32Const (MemMap.calldataBase + 100).toUInt32, .call (fnBeToLe base)],
    storeU256Const (pA + 64) UInt256.one,
    [.i32Const (pA + 96), .i32Const pA, .i32Const (pA + 32), .call (fnFeMul base),
     -- Load s and h
     .i32Const pS, .i32Const (MemMap.calldataBase + 132).toUInt32, .call (fnBeToLe base),
     .i32Const pH, .i32Const (MemMap.calldataBase + 164).toUInt32, .call (fnBeToLe base)],
    -- Init base point B at pB
    storeU256Const pB ED25519_BX,
    storeU256Const (pB + 32) ED25519_BY,
    storeU256Const (pB + 64) UInt256.one,
    [.i32Const (pB + 96), .i32Const pB, .i32Const (pB + 32), .call (fnFeMul base),
     -- lhs = [s]B
     .i32Const pLhs, .i32Const pB, .i32Const pS, .i32Const 255, .call (fnEdScalarMul base),
     -- rhs = [h]A then rhs = R + rhs
     .i32Const pRhs, .i32Const pA, .i32Const pH, .i32Const 255, .call (fnEdScalarMul base),
     .i32Const pRhs, .i32Const pR, .i32Const pRhs, .call (fnEdAdd base),
     -- Check projective equality: lhs.X * rhs.Z == rhs.X * lhs.Z && lhs.Y * rhs.Z == rhs.Y * lhs.Z
     .i32Const t1, .i32Const pLhs, .i32Const (pRhs + 64), .call (fnFeMul base),
     .i32Const t2, .i32Const pRhs, .i32Const (pLhs + 64), .call (fnFeMul base),
     .i32Const t3, .i32Const (pLhs + 32), .i32Const (pRhs + 64), .call (fnFeMul base),
     .i32Const t4, .i32Const (pRhs + 32), .i32Const (pLhs + 64), .call (fnFeMul base)],
    retBool (emitEq256 t1 t2 ++ emitEq256 t3 t4 ++ [.i32And])
  ]
  let handleVerifyRfc8032 := makeVerifyRfc8032Instrs base retBool
  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64, .i64, .i64, .i64, .i32]
    body := List.flatten [
      [.localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
       .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs],
      emitLoadSelector, [.localSet 1],
      [.localGet 1, .i32Const 0xed255191, .i32Eq, .ifElse .empty handleIsOnCurve []],
      [.localGet 1, .i32Const 0xed255192, .i32Eq, .ifElse .empty handleMulMod []],
      [.localGet 1, .i32Const 0xed255193, .i32Eq, .ifElse .empty handleVerifyEq []],
      [.localGet 1, .i32Const 0xed255195, .i32Eq, .ifElse .empty handleVerifyRfc8032 []],
      [.i32Const 1]
    ] }

def buildEd25519Module : WasmModule :=
  let base := standardImports.length
  let helpers := [
    makeFeAddFn,
    makeFeSubFn,
    makeFeMulFn,
    makeEdAddFn base,
    makeEdScalarMulFn base,
    makeBeToLeFn,
    makeFePowFn base,
    makeEdDecompressFn base,
    Contracts.Crypto.Sha512.makeSha512Fn
  ]
  let entry := makeEntrypoint base
  { imports := standardImports
    funcs := helpers ++ [entry]
    memoryPages := 1
    exports := [
      { name := "user_entrypoint", desc := .func (base + helpers.length) },
      { name := "memory", desc := .memory 0 }
    ] }

end Contracts.Crypto.Ed25519
