import Helium.Math.UInt256
import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi

namespace Contracts.Crypto.Secp256r1

open Helium.Math
open Helium.IR
open Helium.Stylus

/-! ### NIST P-256 (secp256r1 / WebAuthn Passkey) Field & Curve Arithmetic

Field prime: `P256 = 2^256 - 2^224 + 2^192 + 2^96 - 1`
Curve:       `y^2 = x^3 - 3x + b (mod P256)`
Because `P256 ≡ -1 (mod 2^32)`, the 32-bit Montgomery inverse `-P256^(-1) mod 2^32 = 1`,
yielding ultra-compact zero-LLVM CIOS Montgomery multiplication in WASM.
-/

def P256 : UInt256 :=
  ⟨0xFFFFFFFFFFFFFFFF, 0x00000000FFFFFFFF, 0x0000000000000000, 0xFFFFFFFF00000001⟩

def P256_NAT : Nat := 2^256 - 2^224 + 2^192 + 2^96 - 1

/-- `R^2 mod P256` where `R = 2^256`, used to enter Montgomery representation. -/
def P256_R2 : UInt256 :=
  ⟨0x0000000000000003, 0xFFFFFFFBFFFFFFFF, 0xFFFFFFFFFFFFFFFE, 0x00000004FFFFFFFD⟩

def P256_B : UInt256 :=
  ⟨0x3BCE3C3E27D2604B, 0x651D06B0CC53B0F6, 0xB3EBBD55769886BC, 0x5AC635D8AA3A93E7⟩

def P256_GX : UInt256 :=
  ⟨0xF4A13945D898C296, 0x77037D812DEB33A0, 0xF8BCE6E563A440F2, 0x6B17D1F2E12C4247⟩

def P256_GY : UInt256 :=
  ⟨0xCBB6406837BF51F5, 0x2BCE33576B315ECE, 0x8EE7EB4A7C0F9E16, 0x4FE342E2FE1A7F9B⟩

def P256_B_NAT  : Nat := 0x5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B
def P256_GX_NAT : Nat := 0x6B17D1F2E12C4247F8BCE6E563A440F277037D812DEB33A0F4A13945D898C296
def P256_GY_NAT : Nat := 0x4FE342E2FE1A7F9B8EE7EB4A7C0F9E162BCE33576B315ECECBB6406837BF51F5

/-- Pure GMP `Nat` P-256 field ops for instant kernel verification. -/
def addModP (x y : Nat) : Nat := (x + y) % P256_NAT
def subModP (x y : Nat) : Nat := (x + P256_NAT - (y % P256_NAT)) % P256_NAT
def mulModP (x y : Nat) : Nat := (x * y) % P256_NAT
def sqModP  (x : Nat)   : Nat := mulModP x x

/-- Check whether affine `(x, y)` lies on NIST P-256: `y^2 ≡ x^3 - 3x + b (mod P256)`. -/
def isOnP256 (x y : Nat) : Bool :=
  let lhs := sqModP y
  let x3 := mulModP (sqModP x) x
  let threeX := mulModP 3 x
  let rhs := addModP (subModP x3 threeX) P256_B_NAT
  lhs == rhs

/-- Jacobian coordinates `(X, Y, Z)` representing affine `(X/Z^2, Y/Z^3)`; `Z = 0` is point at infinity. -/
structure JacPoint where
  X : Nat
  Y : Nat
  Z : Nat
  deriving Repr, BEq

def isInf (p : JacPoint) : Bool := p.Z == 0
def jacInf : JacPoint := { X := 0, Y := 1, Z := 0 }
def jacG   : JacPoint := { X := P256_GX_NAT, Y := P256_GY_NAT, Z := 1 }

/-- Check Jacobian curve equation: `Y^2 ≡ X^3 - 3*X*Z^4 + b*Z^6 (mod P256)`. -/
def isOnP256Jac (p : JacPoint) : Bool :=
  if isInf p then true
  else
    let z2 := sqModP p.Z
    let z4 := sqModP z2
    let z6 := mulModP z4 z2
    let lhs := sqModP p.Y
    let rhs := addModP (subModP (mulModP (sqModP p.X) p.X) (mulModP 3 (mulModP p.X z4)))
                       (mulModP P256_B_NAT z6)
    lhs == rhs

/-- NIST P-256 Jacobian doubling (`a = -3` optimization: `M = 3*(X - Z^2)*(X + Z^2)`). -/
def p256Double (p : JacPoint) : JacPoint :=
  if isInf p || p.Y == 0 then jacInf
  else
    let z2 := sqModP p.Z
    let m  := mulModP 3 (mulModP (subModP p.X z2) (addModP p.X z2))
    let y2 := sqModP p.Y
    let xy2 := mulModP p.X y2
    let s  := mulModP 4 xy2
    let x3 := subModP (sqModP m) (addModP s s)
    let y4 := sqModP y2
    let y3 := subModP (mulModP m (subModP s x3)) (mulModP 8 y4)
    let z3 := mulModP 2 (mulModP p.Y p.Z)
    { X := x3, Y := y3, Z := z3 }

/-- Complete NIST P-256 Jacobian addition handling infinity, doubling, and inverses. -/
def p256Add (p q : JacPoint) : JacPoint :=
  if isInf p then q
  else if isInf q then p
  else
    let z1z1 := sqModP p.Z
    let z2z2 := sqModP q.Z
    let u1 := mulModP p.X z2z2
    let u2 := mulModP q.X z1z1
    let s1 := mulModP p.Y (mulModP q.Z z2z2)
    let s2 := mulModP q.Y (mulModP p.Z z1z1)
    if u1 == u2 then
      if s1 == s2 then p256Double p else jacInf
    else
      let h := subModP u2 u1
      let r := subModP s2 s1
      let hh := sqModP h
      let hhh := mulModP h hh
      let v := mulModP u1 hh
      let x3 := subModP (subModP (sqModP r) hhh) (addModP v v)
      let y3 := subModP (mulModP r (subModP v x3)) (mulModP s1 hhh)
      let z3 := mulModP (mulModP p.Z q.Z) h
      { X := x3, Y := y3, Z := z3 }

def p256ScalarMulAux (p : JacPoint) (s : Nat) : Nat → JacPoint → JacPoint
  | 0, acc => acc
  | n + 1, acc =>
    let dbl := p256Double acc
    let next := if ((s >>> n) &&& 1) != 0 then p256Add dbl p else dbl
    p256ScalarMulAux p s n next

def p256ScalarMul (p : JacPoint) (s : Nat) (bits : Nat := 256) : JacPoint :=
  p256ScalarMulAux p s bits jacInf

/-- Core WebAuthn / P-256 ECDSA verification equation check (inversion-free):
    Given `u1 = z * s^-1 mod N`, `u2 = r * s^-1 mod N`, public key `Q = (qx, qy)`, and `r`:
    compute `(X, Y, Z) = [u1]G + [u2]Q`, and check `Z != 0 && X == r * Z^2 (mod P256)`. -/
def verifyP256Eq (u1 u2 qx qy r : Nat) (bits : Nat := 256) : Bool :=
  let q : JacPoint := { X := qx, Y := qy, Z := 1 }
  let res := p256Add (p256ScalarMul jacG u1 bits) (p256ScalarMul q u2 bits)
  if isInf res then false
  else res.X == mulModP r (sqModP res.Z)

/-! ### Formal NIST P-256 Field & Curve Proofs (Zero `sorry`) -/

theorem P256_toNat : P256.toNat = P256_NAT := by decide
theorem P256_GX_toNat : P256_GX.toNat = P256_GX_NAT := by decide
theorem P256_GY_toNat : P256_GY.toNat = P256_GY_NAT := by decide
theorem P256_B_toNat  : P256_B.toNat  = P256_B_NAT  := by decide

theorem P256_R2_correct : (2^256 * 2^256) % P256_NAT = P256_R2.toNat := by decide

/-- Montgomery 32-bit inverse property: `P256 * 1 + 1 ≡ 0 (mod 2^32)`. -/
theorem P256_mont_inv_is_one : (P256_NAT + 1) % 2^32 = 0 := by decide

/-- Generator `G = (P256_GX, P256_GY)` lies on NIST P-256. -/
theorem p256_G_on_curve : isOnP256 P256_GX_NAT P256_GY_NAT = true := by decide

/-- `2G` computed via Jacobian doubling lies on NIST P-256. -/
theorem p256_double_G_on_curve : isOnP256Jac (p256Double jacG) = true := by decide

/-- Verification equation sanity check: `[1]G + [0]G = G`, whose `x`-coordinate is `P256_GX`. -/
theorem p256_verify_eq_1G :
    verifyP256Eq 1 0 P256_GX_NAT P256_GY_NAT P256_GX_NAT 4 = true := by decide

/-- NIST P-256 curve order `N256` and Montgomery constants for on-chain `s^(-1) mod N256`. -/
def N256 : UInt256 :=
  ⟨0xF3B9CAC2FC632551, 0xBCE6FAADA7179E84, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFF00000000⟩

def N256_NAT : Nat := 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551

def N256_R2 : UInt256 :=
  ⟨0x83244C95BE79EEA2, 0x4699799C49BD6FA6, 0x2845B2392B6BEC59, 0x66E12D94F3D95620⟩

def N256_M2 : UInt256 :=
  ⟨0xF3B9CAC2FC63254F, 0xBCE6FAADA7179E84, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFF00000000⟩

def N256_MONT_INV : UInt64 := 0xEE00BC4F

theorem N256_toNat : N256.toNat = N256_NAT := by decide
theorem N256_R2_correct : (2^256 * 2^256) % N256_NAT = N256_R2.toNat := by decide
theorem N256_mont_inv_correct : (N256_NAT * N256_MONT_INV.toNat + 1) % 2^32 = 0 := by decide

/-! ### Compact Zero-LLVM Stylus WASM Codegen (`p256_passkey.wasm`)

Uses 8 × 32-bit CIOS Montgomery multiplication (`m' = 1` for `P256`, `m' = 0xEE00BC4F` for `N256`)!
Exposes both `verifyP256Eq` (pre-inverted `u1, u2`) and full drop-in RIP-7212 `verifyP256(hash, r, s, qx, qy)`.
-/

def abiMethods : List AbiMethod := [
  { name := "isOnP256", selector := 0x25600001,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true },
  { name := "mulModP256", selector := 0x25600002,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true },
  { name := "verifyP256Eq", selector := 0x25600003,
    params := [("u1", .uint256), ("u2", .uint256), ("qx", .uint256), ("qy", .uint256), ("r", .uint256)],
    returns := [.uint256], isView := true },
  { name := "verifyP256", selector := 0x25600004,
    params := [("hash", .bytes32), ("r", .uint256), ("s", .uint256), ("qx", .uint256), ("qy", .uint256)],
    returns := [.uint256], isView := true }
]

private def fnPAdd (base : Nat) : Nat := base + 0
private def fnPSub (base : Nat) : Nat := base + 1
private def fnMontMul (base : Nat) : Nat := base + 2
private def fnPDbl (base : Nat) : Nat := base + 3
private def fnPJacAdd (base : Nat) : Nat := base + 4
private def fnPScalarMul (base : Nat) : Nat := base + 5
private def fnBeToLe (base : Nat) : Nat := base + 6
private def fnMontMulN (base : Nat) : Nat := base + 7
private def fnModInvN (base : Nat) : Nat := base + 8

private def storeU256Const (addr : UInt32) (v : UInt256) : List Instr := [
  .i32Const addr, .i64Const v.w0, .i64Store 3 0,
  .i32Const addr, .i64Const v.w1, .i64Store 3 8,
  .i32Const addr, .i64Const v.w2, .i64Store 3 16,
  .i32Const addr, .i64Const v.w3, .i64Store 3 24
]

private def makePAddFn : FuncDef :=
  -- params: 0=dst, 1=a, 2=b; locals: 3..6=r0..r3, 7=carry, 8=tmp, 9..12=t0..t3, 13..16=p0..p3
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
  { name := "p256_add"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := List.replicate 14 .i64
    body := List.flatten [
      [.i64Const 0, .localSet 7],
      adc 0 3, adc 8 4, adc 16 5, adc 24 6,
      [.i64Const P256.w0, .localSet 13,
       .i64Const P256.w1, .localSet 14,
       .i64Const P256.w2, .localSet 15,
       .i64Const P256.w3, .localSet 16,
       -- Save overflow carry in local 8? Use local 7: if carry != 0, subtract P256 unconditionally
       .localGet 7, .i64Const 0, .i64Ne,
       .ifElse .empty (
         [.i64Const 0, .localSet 7] ++
         sbb 3 13 9 ++ sbb 4 14 10 ++ sbb 5 15 11 ++ sbb 6 16 12 ++
         [.localGet 9, .localSet 3, .localGet 10, .localSet 4,
          .localGet 11, .localSet 5, .localGet 12, .localSet 6]
       ) (
         [.i64Const 0, .localSet 7] ++
         sbb 3 13 9 ++ sbb 4 14 10 ++ sbb 5 15 11 ++ sbb 6 16 12 ++
         [.localGet 7, .i64Eqz,
          .ifElse .empty [
            .localGet 9, .localSet 3, .localGet 10, .localSet 4,
            .localGet 11, .localSet 5, .localGet 12, .localSet 6
          ] []]
       ),
       .localGet 0, .localGet 3, .i64Store 3 0,
       .localGet 0, .localGet 4, .i64Store 3 8,
       .localGet 0, .localGet 5, .i64Store 3 16,
       .localGet 0, .localGet 6, .i64Store 3 24]
    ] }

private def makePSubFn : FuncDef :=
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
  { name := "p256_sub"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := List.replicate 10 .i64
    body := List.flatten [
      [.i64Const 0, .localSet 7],
      sbb 0 3, sbb 8 4, sbb 16 5, sbb 24 6,
      [.localGet 7, .i64Const 0, .i64Ne,
       .ifElse .empty (
         [.i64Const P256.w0, .localSet 9,
          .i64Const P256.w1, .localSet 10,
          .i64Const P256.w2, .localSet 11,
          .i64Const P256.w3, .localSet 12,
          .i64Const 0, .localSet 7] ++
         adcP 3 9 ++ adcP 4 10 ++ adcP 5 11 ++ adcP 6 12
       ) [],
       .localGet 0, .localGet 3, .i64Store 3 0,
       .localGet 0, .localGet 4, .i64Store 3 8,
       .localGet 0, .localGet 5, .i64Store 3 16,
       .localGet 0, .localGet 6, .i64Store 3 24]
    ] }

set_option maxHeartbeats 800000 in
/-- Generic CIOS 8×32-bit Montgomery multiplication `a * b * 2^(-256) mod M`.
    Scratch: `0x5000..0x504F` = 10 × u64 `t[0..9]`, `0x5060..0x507F` = `M` (8 × u32). -/
private def makeMontMulModFn (fnName : String) (modVal : UInt256) (mInv : UInt64) : FuncDef :=
  -- params: 0=dst, 1=a, 2=b
  -- locals (i32): 3=i, 4=j
  -- locals (i64): 5=ai, 6=c, 7=u, 8=sum, 9..12=r0..r3, 13..16=s0..s3, 17=tmp
  let tBase : UInt32 := 0x5000
  let pBase : UInt32 := 0x5060
  let sbbP (r : Nat) (pVal : UInt64) (s : Nat) : List Instr := [
    .localGet r, .i64Const pVal, .i64Sub, .localSet 17,
    .localGet r, .i64Const pVal, .i64LtU, .i64ExtendI32U,
    .localGet 17, .localGet 6, .i64Sub, .localSet s,
    .localGet 17, .localGet 6, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet 6
  ]
  { name := fnName
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := [.i32, .i32] ++ List.replicate 13 .i64
    body := List.flatten [
      storeU256Const pBase modVal,
      -- Zero t[0..9]
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 10, .i32GeU, .brIf 1,
           .i32Const tBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Const 0, .i64Store 3 0,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ]],
      -- CIOS outer loop: i = 0..7
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .i32Const 8, .i32GeU, .brIf 1,
           .localGet 1, .localGet 3, .i32Const 2, .i32Shl, .i32Add, .i32Load 2 0, .i64ExtendI32U, .localSet 5,
           -- Multiply-accumulate: c = 0; for j=0..7: sum = t[j] + a[i]*b[j] + c; t[j] = sum & mask; c = sum >> 32
           .i64Const 0, .localSet 6,
           .i32Const 0, .localSet 4,
           .block .empty [
             .loop .empty [
               .localGet 4, .i32Const 8, .i32GeU, .brIf 1,
               .i32Const tBase, .localGet 4, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
               .localGet 5,
               .localGet 2, .localGet 4, .i32Const 2, .i32Shl, .i32Add, .i32Load 2 0, .i64ExtendI32U,
               .i64Mul, .i64Add, .localGet 6, .i64Add, .localSet 8,
               .i32Const tBase, .localGet 4, .i32Const 3, .i32Shl, .i32Add,
               .localGet 8, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 0,
               .localGet 8, .i64Const 32, .i64ShrU, .localSet 6,
               .localGet 4, .i32Const 1, .i32Add, .localSet 4,
               .br 0
             ]
           ],
           -- sum = t[8] + c; t[8] = sum & mask; t[9] = sum >> 32
           .i32Const tBase, .i64Load 3 64, .localGet 6, .i64Add, .localSet 8,
           .i32Const tBase, .localGet 8, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 64,
           .i32Const tBase, .localGet 8, .i64Const 32, .i64ShrU, .i64Store 3 72,
           -- Reduction step: u = (t[0] * mInv) & 0xFFFFFFFF
           .i32Const tBase, .i64Load 3 0, .i64Const mInv, .i64Mul, .i64Const 0xFFFFFFFF, .i64And, .localSet 7,
           -- c = (t[0] + u * p[0]) >> 32
           .i32Const tBase, .i64Load 3 0,
           .localGet 7, .i32Const pBase, .i32Load 2 0, .i64ExtendI32U, .i64Mul,
           .i64Add, .i64Const 32, .i64ShrU, .localSet 6,
           -- for j=1..7: sum = t[j] + u*p[j] + c; t[j-1] = sum & mask; c = sum >> 32
           .i32Const 1, .localSet 4,
           .block .empty [
             .loop .empty [
               .localGet 4, .i32Const 8, .i32GeU, .brIf 1,
               .i32Const tBase, .localGet 4, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
               .localGet 7,
               .i32Const pBase, .localGet 4, .i32Const 2, .i32Shl, .i32Add, .i32Load 2 0, .i64ExtendI32U,
               .i64Mul, .i64Add, .localGet 6, .i64Add, .localSet 8,
               .i32Const tBase, .localGet 4, .i32Const 1, .i32Sub, .i32Const 3, .i32Shl, .i32Add,
               .localGet 8, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 0,
               .localGet 8, .i64Const 32, .i64ShrU, .localSet 6,
               .localGet 4, .i32Const 1, .i32Add, .localSet 4,
               .br 0
             ]
           ],
           -- sum = t[8] + c; t[7] = sum & mask; t[8] = t[9] + (sum >> 32)
           .i32Const tBase, .i64Load 3 64, .localGet 6, .i64Add, .localSet 8,
           .i32Const tBase, .localGet 8, .i64Const 0xFFFFFFFF, .i64And, .i64Store 3 56,
           .i32Const tBase, .i32Const tBase, .i64Load 3 72, .localGet 8, .i64Const 32, .i64ShrU, .i64Add, .i64Store 3 64,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ]],
      -- Pack t[0..7] into r0..r3 (locals 9..12)
      [.i32Const tBase, .i64Load 3 0,  .i32Const tBase, .i64Load 3 8,  .i64Const 32, .i64Shl, .i64Or, .localSet 9,
       .i32Const tBase, .i64Load 3 16, .i32Const tBase, .i64Load 3 24, .i64Const 32, .i64Shl, .i64Or, .localSet 10,
       .i32Const tBase, .i64Load 3 32, .i32Const tBase, .i64Load 3 40, .i64Const 32, .i64Shl, .i64Or, .localSet 11,
       .i32Const tBase, .i64Load 3 48, .i32Const tBase, .i64Load 3 56, .i64Const 32, .i64Shl, .i64Or, .localSet 12,
       -- Conditional subtract modVal if t[8] != 0 or r >= modVal
       .i64Const 0, .localSet 6],
      sbbP 9 modVal.w0 13, sbbP 10 modVal.w1 14, sbbP 11 modVal.w2 15, sbbP 12 modVal.w3 16,
      [.i32Const tBase, .i64Load 3 64, .i64Const 0, .i64Ne, .localGet 6, .i64Eqz, .i32Or,
       .ifElse .empty [
         .localGet 13, .localSet 9, .localGet 14, .localSet 10,
         .localGet 15, .localSet 11, .localGet 16, .localSet 12
       ] [],
       .localGet 0, .localGet 9,  .i64Store 3 0,
       .localGet 0, .localGet 10, .i64Store 3 8,
       .localGet 0, .localGet 11, .i64Store 3 16,
       .localGet 0, .localGet 12, .i64Store 3 24]
    ] }

private def makeMontMulFn : FuncDef := makeMontMulModFn "p256_mont_mul" P256 1
private def makeMontMulNFn : FuncDef := makeMontMulModFn "p256_mont_mul_n" N256 N256_MONT_INV

/-- Compute `s^(-1) * R mod N256` (Montgomery form) via Fermat's little theorem `s^(N256 - 2) mod N256`.
    Scratch: `0x5700` = base_mont, `0x5720` = exp (`N256 - 2`), `0x5740` = R2_N, `0x5760` = 1. -/
private def makeModInvNFn (base : Nat) : FuncDef :=
  -- params: 0=dst, 1=sPtr; locals: 2=bitIdx, 3=limbIdx, 4=bitOff
  let sBase : UInt32 := 0x5700
  let sExp  : UInt32 := 0x5720
  let sR2N  : UInt32 := 0x5740
  let sOne  : UInt32 := 0x5760
  { name := "p256_modinv_n_mont"
    sig := { params := [.i32, .i32], results := [] }
    locals := [.i32, .i32, .i32]
    body := List.flatten [
      storeU256Const sExp N256_M2,
      storeU256Const sR2N N256_R2,
      storeU256Const sOne UInt256.one,
      -- sBase = mont(s), dst = mont(1)
      [.i32Const sBase, .localGet 1, .i32Const sR2N, .call (fnMontMulN base),
       .localGet 0, .i32Const sOne, .i32Const sR2N, .call (fnMontMulN base),
       .i32Const 255, .localSet 2,
       .block .empty [
         .loop .empty [
           .localGet 0, .localGet 0, .localGet 0, .call (fnMontMulN base),
           .localGet 2, .i32Const 6, .i32ShrU, .localSet 3,
           .localGet 2, .i32Const 63, .i32And, .localSet 4,
           .i32Const sExp, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
           .localGet 4, .i64ExtendI32U, .i64ShrU, .i64Const 1, .i64And,
           .i64Const 0, .i64Ne,
           .ifElse .empty [
             .localGet 0, .localGet 0, .i32Const sBase, .call (fnMontMulN base)
           ] [],
           .localGet 2, .i32Eqz, .brIf 1,
           .localGet 2, .i32Const 1, .i32Sub, .localSet 2,
           .br 0
         ]
       ]]
    ] }

private def emitIsZero256 (ptrInstr : List Instr) : List Instr :=
  ptrInstr ++ [.i64Load 3 0] ++
  ptrInstr ++ [.i64Load 3 8, .i64Or] ++
  ptrInstr ++ [.i64Load 3 16, .i64Or] ++
  ptrInstr ++ [.i64Load 3 24, .i64Or, .i64Eqz]

private def emitCopy96 (dstLocal srcLocal : Nat) : List Instr :=
  (List.range 12).flatMap fun i =>
    [.localGet dstLocal, .localGet srcLocal, .i64Load 3 (i * 8), .i64Store 3 (i * 8)]

private def emitSetInf (dstLocal : Nat) : List Instr :=
  (List.range 12).flatMap fun i =>
    [.localGet dstLocal, .i64Const 0, .i64Store 3 (i * 8)]

/-- Emit `p256_double(dst: i32, p: i32)` in Montgomery Jacobian coordinates (96 B: X@0, Y@32, Z@64). -/
private def makePDblFn (base : Nat) : FuncDef :=
  let sZ2 : UInt32 := 0x5100
  let sT1 : UInt32 := 0x5120
  let sT2 : UInt32 := 0x5140
  let sM  : UInt32 := 0x5160
  let sY2 : UInt32 := 0x5180
  let sS  : UInt32 := 0x51A0
  let sX3 : UInt32 := 0x51C0
  let sY4 : UInt32 := 0x51E0
  let sZ3 : UInt32 := 0x5200
  let c3 (f : Nat) (d a b : List Instr) : List Instr := d ++ a ++ b ++ [.call f]
  let pX := [.localGet 1]
  let pY := [.localGet 1, .i32Const 32, .i32Add]
  let pZ := [.localGet 1, .i32Const 64, .i32Add]
  { name := "p256_double"
    sig := { params := [.i32, .i32], results := [] }
    locals := []
    body := List.flatten [
      emitIsZero256 pZ, emitIsZero256 pY, [.i32Or,
      .ifElse .empty (emitSetInf 0 ++ [.ret]) []],
      -- Z2 = Z^2; T1 = X - Z2; T2 = X + Z2; M = 3 * T1 * T2
      c3 (fnMontMul base) [.i32Const sZ2] pZ pZ,
      c3 (fnPSub base) [.i32Const sT1] pX [.i32Const sZ2],
      c3 (fnPAdd base) [.i32Const sT2] pX [.i32Const sZ2],
      c3 (fnMontMul base) [.i32Const sM] [.i32Const sT1] [.i32Const sT2],
      c3 (fnPAdd base) [.i32Const sT1] [.i32Const sM] [.i32Const sM],
      c3 (fnPAdd base) [.i32Const sM] [.i32Const sT1] [.i32Const sM],
      -- Y2 = Y^2; S = 4 * X * Y2
      c3 (fnMontMul base) [.i32Const sY2] pY pY,
      c3 (fnMontMul base) [.i32Const sS] pX [.i32Const sY2],
      c3 (fnPAdd base) [.i32Const sS] [.i32Const sS] [.i32Const sS],
      c3 (fnPAdd base) [.i32Const sS] [.i32Const sS] [.i32Const sS],
      -- X3 = M^2 - 2*S
      c3 (fnMontMul base) [.i32Const sX3] [.i32Const sM] [.i32Const sM],
      c3 (fnPAdd base) [.i32Const sT1] [.i32Const sS] [.i32Const sS],
      c3 (fnPSub base) [.i32Const sX3] [.i32Const sX3] [.i32Const sT1],
      -- Y4 = 8 * Y2^2; Y3 = M*(S - X3) - Y4
      c3 (fnMontMul base) [.i32Const sY4] [.i32Const sY2] [.i32Const sY2],
      c3 (fnPAdd base) [.i32Const sY4] [.i32Const sY4] [.i32Const sY4],
      c3 (fnPAdd base) [.i32Const sY4] [.i32Const sY4] [.i32Const sY4],
      c3 (fnPAdd base) [.i32Const sY4] [.i32Const sY4] [.i32Const sY4],
      c3 (fnPSub base) [.i32Const sT1] [.i32Const sS] [.i32Const sX3],
      c3 (fnMontMul base) [.i32Const sT2] [.i32Const sM] [.i32Const sT1],
      c3 (fnPSub base) [.i32Const sT2] [.i32Const sT2] [.i32Const sY4],
      -- Z3 = 2 * Y * Z
      c3 (fnMontMul base) [.i32Const sZ3] pY pZ,
      c3 (fnPAdd base) [.i32Const sZ3] [.i32Const sZ3] [.i32Const sZ3],
      -- Write (X3, T2, Z3) to dst (safe when dst == p)
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sX3, .i64Load 3 (i*8), .i64Store 3 (i*8)],
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sT2, .i64Load 3 (i*8), .i64Store 3 (32 + i*8)],
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sZ3, .i64Load 3 (i*8), .i64Store 3 (64 + i*8)]
    ] }

/-- Emit `p256_add_jac(dst: i32, p: i32, q: i32)` in Montgomery Jacobian coordinates (96 B each). -/
private def makePJacAddFn (base : Nat) : FuncDef :=
  let sZ1Z1 : UInt32 := 0x5220
  let sZ2Z2 : UInt32 := 0x5240
  let sU1   : UInt32 := 0x5260
  let sU2   : UInt32 := 0x5280
  let sS1   : UInt32 := 0x52A0
  let sS2   : UInt32 := 0x52C0
  let sH    : UInt32 := 0x52E0
  let sR    : UInt32 := 0x5300
  let sHH   : UInt32 := 0x5320
  let sHHH  : UInt32 := 0x5340
  let sV    : UInt32 := 0x5360
  let sX3   : UInt32 := 0x5380
  let sY3   : UInt32 := 0x53A0
  let sZ3   : UInt32 := 0x53C0
  let sTmp  : UInt32 := 0x53E0
  let c3 (f : Nat) (d a b : List Instr) : List Instr := d ++ a ++ b ++ [.call f]
  let pX := [.localGet 1]; let pY := [.localGet 1, .i32Const 32, .i32Add]; let pZ := [.localGet 1, .i32Const 64, .i32Add]
  let qX := [.localGet 2]; let qY := [.localGet 2, .i32Const 32, .i32Add]; let qZ := [.localGet 2, .i32Const 64, .i32Add]
  { name := "p256_add_jac"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := []
    body := List.flatten [
      emitIsZero256 pZ, [.ifElse .empty (emitCopy96 0 2 ++ [.ret]) []],
      emitIsZero256 qZ, [.ifElse .empty (emitCopy96 0 1 ++ [.ret]) []],
      c3 (fnMontMul base) [.i32Const sZ1Z1] pZ pZ,
      c3 (fnMontMul base) [.i32Const sZ2Z2] qZ qZ,
      c3 (fnMontMul base) [.i32Const sU1] pX [.i32Const sZ2Z2],
      c3 (fnMontMul base) [.i32Const sU2] qX [.i32Const sZ1Z1],
      c3 (fnMontMul base) [.i32Const sTmp] qZ [.i32Const sZ2Z2],
      c3 (fnMontMul base) [.i32Const sS1] pY [.i32Const sTmp],
      c3 (fnMontMul base) [.i32Const sTmp] pZ [.i32Const sZ1Z1],
      c3 (fnMontMul base) [.i32Const sS2] qY [.i32Const sTmp],
      c3 (fnPSub base) [.i32Const sH] [.i32Const sU2] [.i32Const sU1],
      c3 (fnPSub base) [.i32Const sR] [.i32Const sS2] [.i32Const sS1],
      emitIsZero256 [.i32Const sH],
      [.ifElse .empty (
        emitIsZero256 [.i32Const sR] ++
        [.ifElse .empty [.localGet 0, .localGet 1, .call (fnPDbl base), .ret]
                        (emitSetInf 0 ++ [.ret])]
      ) []],
      c3 (fnMontMul base) [.i32Const sHH] [.i32Const sH] [.i32Const sH],
      c3 (fnMontMul base) [.i32Const sHHH] [.i32Const sH] [.i32Const sHH],
      c3 (fnMontMul base) [.i32Const sV] [.i32Const sU1] [.i32Const sHH],
      -- X3 = R^2 - HHH - 2*V
      c3 (fnMontMul base) [.i32Const sX3] [.i32Const sR] [.i32Const sR],
      c3 (fnPSub base) [.i32Const sX3] [.i32Const sX3] [.i32Const sHHH],
      c3 (fnPAdd base) [.i32Const sTmp] [.i32Const sV] [.i32Const sV],
      c3 (fnPSub base) [.i32Const sX3] [.i32Const sX3] [.i32Const sTmp],
      -- Y3 = R*(V - X3) - S1*HHH
      c3 (fnPSub base) [.i32Const sTmp] [.i32Const sV] [.i32Const sX3],
      c3 (fnMontMul base) [.i32Const sY3] [.i32Const sR] [.i32Const sTmp],
      c3 (fnMontMul base) [.i32Const sTmp] [.i32Const sS1] [.i32Const sHHH],
      c3 (fnPSub base) [.i32Const sY3] [.i32Const sY3] [.i32Const sTmp],
      -- Z3 = Z1 * Z2 * H
      c3 (fnMontMul base) [.i32Const sTmp] pZ qZ,
      c3 (fnMontMul base) [.i32Const sZ3] [.i32Const sTmp] [.i32Const sH],
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sX3, .i64Load 3 (i*8), .i64Store 3 (i*8)],
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sY3, .i64Load 3 (i*8), .i64Store 3 (32 + i*8)],
      (List.range 4).flatMap fun i => [.localGet 0, .i32Const sZ3, .i64Load 3 (i*8), .i64Store 3 (64 + i*8)]
    ] }

private def makePScalarMulFn (base : Nat) : FuncDef :=
  -- params: 0=dst, 1=p, 2=sPtr; locals: 3=bitIdx, 4=limbIdx, 5=bitOff
  { name := "p256_scalarmul"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := [.i32, .i32, .i32]
    body := emitSetInf 0 ++ [
      .i32Const 255, .localSet 3,
      .block .empty [
        .loop .empty [
          .localGet 0, .localGet 0, .call (fnPDbl base),
          .localGet 3, .i32Const 6, .i32ShrU, .localSet 4,
          .localGet 3, .i32Const 63, .i32And, .localSet 5,
          .localGet 2, .localGet 4, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
          .localGet 5, .i64ExtendI32U, .i64ShrU, .i64Const 1, .i64And,
          .i64Const 0, .i64Ne,
          .ifElse .empty [
            .localGet 0, .localGet 0, .localGet 1, .call (fnPJacAdd base)
          ] [],
          .localGet 3, .i32Eqz, .brIf 1,
          .localGet 3, .i32Const 1, .i32Sub, .localSet 3,
          .br 0
        ]
      ]
    ] }

private def makeBeToLeFn : FuncDef :=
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

private def makeEntrypoint (base : Nat) : FuncDef :=
  let sR2  : UInt32 := 0x5400
  let sOne : UInt32 := 0x5420
  let sB   : UInt32 := 0x5440
  let pG   : UInt32 := 0x5460 -- 96 B
  let pQ   : UInt32 := 0x54C0 -- 96 B
  let p1   : UInt32 := 0x5520 -- 96 B
  let p2   : UInt32 := 0x5580 -- 96 B
  let pU1  : UInt32 := 0x55E0 -- 32 B
  let pU2  : UInt32 := 0x5600 -- 32 B
  let pR   : UInt32 := 0x5620 -- 32 B
  let t1   : UInt32 := 0x5640
  let t2   : UInt32 := 0x5660
  let t3   : UInt32 := 0x5680
  let retBool (cond : List Instr) : List Instr :=
    cond ++ [.i64ExtendI32U, .localSet 2] ++
    emitStoreBeU256FromI64 MemMap.returnBase 2 [.localGet 2] ++
    [.i32Const MemMap.returnBase.toUInt32, .i32Const 32, .call HookIdx.writeResult, .i32Const 0, .ret]
  let initConsts : List Instr :=
    storeU256Const sR2 P256_R2 ++ storeU256Const sOne UInt256.one
  let toMont (dst src : UInt32) : List Instr :=
    [.i32Const dst, .i32Const src, .i32Const sR2, .call (fnMontMul base)]
  let handleIsOnP256 : List Instr := List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    initConsts,
    storeU256Const sB P256_B,
    toMont sB sB,
    [.i32Const pG, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const (pG + 32), .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base)],
    toMont pG pG,
    toMont (pG + 32) (pG + 32),
    -- t1 = y^2, t2 = x^3 - 3x + b (all in Montgomery form!)
    [.i32Const t1, .i32Const (pG + 32), .i32Const (pG + 32), .call (fnMontMul base),
     .i32Const t2, .i32Const pG, .i32Const pG, .call (fnMontMul base),
     .i32Const t2, .i32Const t2, .i32Const pG, .call (fnMontMul base),
     .i32Const t3, .i32Const pG, .i32Const pG, .call (fnPAdd base),
     .i32Const t3, .i32Const t3, .i32Const pG, .call (fnPAdd base),
     .i32Const t2, .i32Const t2, .i32Const t3, .call (fnPSub base),
     .i32Const t2, .i32Const t2, .i32Const sB, .call (fnPAdd base)],
    retBool (emitEq256 t1 t2)
  ]
  let handleMulMod : List Instr := List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    initConsts,
    [.i32Const t1, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const t2, .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base),
     -- montMul(montMul(x, y), R2) = x * y mod P256!
     .i32Const t3, .i32Const t1, .i32Const t2, .call (fnMontMul base),
     .i32Const t3, .i32Const t3, .i32Const sR2, .call (fnMontMul base),
     .i32Const t3, .i64Load 3 0,  .localSet 2,
     .i32Const t3, .i64Load 3 8,  .localSet 3,
     .i32Const t3, .i64Load 3 16, .localSet 4,
     .i32Const t3, .i64Load 3 24, .localSet 5],
    emitStoreBeU256Limbs MemMap.returnBase 2,
    [.i32Const MemMap.returnBase.toUInt32, .i32Const 32, .call HookIdx.writeResult, .i32Const 0, .ret]
  ]
  let handleVerifyEq : List Instr := List.flatten [
    [.localGet 0, .i32Const 164, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    initConsts,
    -- Load u1, u2, qx, qy, r
    [.i32Const pU1, .i32Const (MemMap.calldataBase + 4).toUInt32, .call (fnBeToLe base),
     .i32Const pU2, .i32Const (MemMap.calldataBase + 36).toUInt32, .call (fnBeToLe base),
     .i32Const pQ,  .i32Const (MemMap.calldataBase + 68).toUInt32, .call (fnBeToLe base),
     .i32Const (pQ + 32), .i32Const (MemMap.calldataBase + 100).toUInt32, .call (fnBeToLe base),
     .i32Const pR,  .i32Const (MemMap.calldataBase + 132).toUInt32, .call (fnBeToLe base)],
    -- Convert G, Q, r to Montgomery form (Z = mont(1))
    storeU256Const pG P256_GX,
    storeU256Const (pG + 32) P256_GY,
    toMont pG pG,
    toMont (pG + 32) (pG + 32),
    toMont (pG + 64) sOne,
    toMont pQ pQ,
    toMont (pQ + 32) (pQ + 32),
    toMont (pQ + 64) sOne,
    toMont pR pR,
    -- p1 = [u1]G, p2 = [u2]Q, p1 = p1 + p2
    [.i32Const p1, .i32Const pG, .i32Const pU1, .call (fnPScalarMul base),
     .i32Const p2, .i32Const pQ, .i32Const pU2, .call (fnPScalarMul base),
     .i32Const p1, .i32Const p1, .i32Const p2, .call (fnPJacAdd base)],
    -- Check Z != 0 and p1.X == r * p1.Z^2 (in Montgomery form!)
    emitIsZero256 [.i32Const (p1 + 64)],
    [.ifElse .empty (retBool [.i32Const 0]) []],
    [.i32Const t1, .i32Const (p1 + 64), .i32Const (p1 + 64), .call (fnMontMul base),
     .i32Const t2, .i32Const pR, .i32Const t1, .call (fnMontMul base)],
    retBool (emitEq256 p1 t2)
  ]
  let handleVerifyRip7212 : List Instr := List.flatten [
    [.localGet 0, .i32Const 164, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    initConsts,
    -- Calldata: hash@4, r@36, s@68, qx@100, qy@132
    [.i32Const t1,  .i32Const (MemMap.calldataBase + 4).toUInt32,   .call (fnBeToLe base), -- hash
     .i32Const pR,  .i32Const (MemMap.calldataBase + 36).toUInt32,  .call (fnBeToLe base), -- r
     .i32Const t2,  .i32Const (MemMap.calldataBase + 68).toUInt32,  .call (fnBeToLe base), -- s
     .i32Const pQ,  .i32Const (MemMap.calldataBase + 100).toUInt32, .call (fnBeToLe base), -- qx
     .i32Const (pQ + 32), .i32Const (MemMap.calldataBase + 132).toUInt32, .call (fnBeToLe base)], -- qy
    -- Reject r == 0 or s == 0
    emitIsZero256 [.i32Const pR], emitIsZero256 [.i32Const t2],
    [.i32Or, .ifElse .empty (retBool [.i32Const 0]) [],
     -- t3 = s^(-1) * R mod N256
     .i32Const t3, .i32Const t2, .call (fnModInvN base),
     -- u1 = hash * s^(-1) mod N256; u2 = r * s^(-1) mod N256 (directly in standard form!)
     .i32Const pU1, .i32Const t1, .i32Const t3, .call (fnMontMulN base),
     .i32Const pU2, .i32Const pR, .i32Const t3, .call (fnMontMulN base)],
    -- Convert G, Q, r to Montgomery form mod P256
    storeU256Const pG P256_GX,
    storeU256Const (pG + 32) P256_GY,
    toMont pG pG,
    toMont (pG + 32) (pG + 32),
    toMont (pG + 64) sOne,
    toMont pQ pQ,
    toMont (pQ + 32) (pQ + 32),
    toMont (pQ + 64) sOne,
    toMont pR pR,
    [.i32Const p1, .i32Const pG, .i32Const pU1, .call (fnPScalarMul base),
     .i32Const p2, .i32Const pQ, .i32Const pU2, .call (fnPScalarMul base),
     .i32Const p1, .i32Const p1, .i32Const p2, .call (fnPJacAdd base)],
    emitIsZero256 [.i32Const (p1 + 64)],
    [.ifElse .empty (retBool [.i32Const 0]) []],
    [.i32Const t1, .i32Const (p1 + 64), .i32Const (p1 + 64), .call (fnMontMul base),
     .i32Const t2, .i32Const pR, .i32Const t1, .call (fnMontMul base)],
    retBool (emitEq256 p1 t2)
  ]
  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64, .i64, .i64, .i64]
    body := List.flatten [
      [.localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
       .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs],
      emitLoadSelector, [.localSet 1],
      [.localGet 1, .i32Const 0x25600001, .i32Eq, .ifElse .empty handleIsOnP256 []],
      [.localGet 1, .i32Const 0x25600002, .i32Eq, .ifElse .empty handleMulMod []],
      [.localGet 1, .i32Const 0x25600003, .i32Eq, .ifElse .empty handleVerifyEq []],
      [.localGet 1, .i32Const 0x25600004, .i32Eq, .ifElse .empty handleVerifyRip7212 []],
      [.i32Const 1]
    ] }

def buildP256Module : WasmModule :=
  let base := standardImports.length
  let helpers := [
    makePAddFn,
    makePSubFn,
    makeMontMulFn,
    makePDblFn base,
    makePJacAddFn base,
    makePScalarMulFn base,
    makeBeToLeFn,
    makeMontMulNFn,
    makeModInvNFn base
  ]
  let entry := makeEntrypoint base
  { imports := standardImports
    funcs := helpers ++ [entry]
    memoryPages := 1
    exports := [
      { name := "user_entrypoint", desc := .func (base + helpers.length) },
      { name := "memory", desc := .memory 0 }
    ] }

end Contracts.Crypto.Secp256r1
