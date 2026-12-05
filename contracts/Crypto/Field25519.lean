import Helium.Math.UInt256
import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi

namespace Contracts.Crypto.Field25519

open Helium.Math
open Helium.IR
open Helium.Stylus

/-- Curve25519 field prime `P = 2^255 - 19` in 4 little-endian `UInt64` limbs. -/
def P25519 : UInt256 :=
  ⟨0xFFFFFFFFFFFFFFED, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF⟩

def P25519_NAT : Nat := 2^255 - 19

theorem P25519_toNat : P25519.toNat = P25519_NAT := by
  decide

/-- Reduce `x < 2 * P25519` modulo `P25519`. -/
def reduceOnce (x : UInt256) : UInt256 :=
  if UInt256.le P25519 x then UInt256.sub x P25519 else x

/-- Field addition `(x + y) mod (2^255 - 19)` for canonical `x, y < P25519`.
    Since `x + y < 2^256 - 38 < 2^256`, `UInt256.add` never overflows 256 bits. -/
def addMod (x y : UInt256) : UInt256 :=
  reduceOnce (UInt256.add x y)

/-- Field subtraction `(x - y) mod (2^255 - 19)` for canonical `x, y < P25519`. -/
def subMod (x y : UInt256) : UInt256 :=
  if UInt256.lt x y then UInt256.sub (UInt256.add x P25519) y
  else UInt256.sub x y

/-- Reduce a 512-bit product `(lo, hi)` modulo `P25519 = 2^255 - 19`
    using the identity `2^256 ≡ 38 (mod P25519)`. -/
def reduce512Mod25519 (lo hi : UInt256) : UInt256 :=
  let (hi38Lo, hi38Hi) := UInt256.mul512 hi (UInt256.ofUInt64 38)
  let (s1, c1) := UInt256.addWithCarry lo hi38Lo
  -- Remaining top bits: (hi38Hi.w0 + c1) * 38 fits in UInt64 (< 38 * 39)
  let rem := (hi38Hi.w0 + c1) * 38
  let (s2, c2) := UInt256.addWithCarry s1 (UInt256.ofUInt64 rem)
  let s3 := if c2 != 0 then UInt256.add s2 (UInt256.ofUInt64 38) else s2
  reduceOnce (reduceOnce s3)

/-- Full 256-bit Curve25519 field multiplication `(x * y) mod (2^255 - 19)`. -/
def mulMod (x y : UInt256) : UInt256 :=
  let (lo, hi) := UInt256.mul512 x y
  reduce512Mod25519 lo hi

/-- Curve25519 field squaring `x^2 mod (2^255 - 19)`. -/
def sqMod (x : UInt256) : UInt256 := mulMod x x

/-- Twisted Edwards curve constant `d = -121665 / 121666 mod (2^255 - 19)`. -/
def ED25519_D : UInt256 :=
  ⟨0x75EB4DCA135978A3, 0x00700A4D4141D8AB, 0x8CC740797779E898, 0x52036CEE2B6FFE73⟩

/-- Check whether affine point `(x, y)` lies on Ed25519: `-x^2 + y^2 ≡ 1 + d*x^2*y^2 (mod P25519)`. -/
def isOnEd25519 (x y : UInt256) : Bool :=
  let x2 := sqMod x
  let y2 := sqMod y
  let lhs := subMod y2 x2
  let rhs := addMod UInt256.one (mulMod ED25519_D (mulMod x2 y2))
  UInt256.eq lhs rhs

/-! ### Formal Curve25519 Field Proofs (Zero `sorry`) -/

/-- Fundamental Curve25519 reduction identity: `2^256 ≡ 38 (mod 2^255 - 19)`. -/
theorem two_pow_256_mod_p25519 : 2^256 % P25519_NAT = 38 := by
  decide

set_option maxRecDepth 4000 in
/-- The neutral point `(0, 1)` lies on Ed25519. -/
theorem ed25519_neutral_on_curve : isOnEd25519 UInt256.zero UInt256.one = true := by
  decide

theorem addMod_no_overflow (x y : UInt256)
    (hx : x.toNat < P25519_NAT) (hy : y.toNat < P25519_NAT) :
    (UInt256.add x y).toNat = x.toNat + y.toNat := by
  have h := UInt256.addWithCarry_spec x y
  unfold UInt256.add
  dsimp only at h
  have hp : P25519_NAT = 2^255 - 19 := rfl
  have hc : (UInt256.addWithCarry x y).2.toNat = 0 := by omega
  omega

theorem addMod_sum_lt_two_p (x y : UInt256)
    (hx : x.toNat < P25519_NAT) (hy : y.toNat < P25519_NAT) :
    (UInt256.add x y).toNat < 2 * P25519_NAT := by
  rw [addMod_no_overflow x y hx hy]
  omega

def abiMethods : List AbiMethod := [
  { name := "addMod25519", selector := 0x25519001,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true },
  { name := "subMod25519", selector := 0x25519002,
    params := [("x", .uint256), ("y", .uint256)], returns := [.uint256], isView := true }
]

/-- Build Stylus WASM entrypoint for Curve25519 `addMod25519` and `subMod25519`. -/
def buildField25519Entrypoint : FuncDef :=
  -- Locals: 0=argsLen(i32), 1=sel(i32),
  --         2..5 = x (w0..w3), 6..9 = y (w0..w3),
  --         10..13 = r (w0..w3), 14 = carry/borrow (i64), 15 = tmp (i64), 16..19 = p (w0..w3)
  let initP : List Instr := [
    .i64Const 0xFFFFFFFFFFFFFFED, .localSet 16,
    .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 17,
    .i64Const 0xFFFFFFFFFFFFFFFF, .localSet 18,
    .i64Const 0x7FFFFFFFFFFFFFFF, .localSet 19
  ]
  let adcLimb (a b r c : Nat) : List Instr := [
    .localGet a, .localGet b, .i64Add, .localSet 15,
    .localGet 15, .localGet a, .i64LtU, .i64ExtendI32U,
    .localGet 15, .localGet c, .i64Add, .localSet r,
    .localGet r, .localGet 15, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet c
  ]
  let sbbLimb (a b r bo : Nat) : List Instr := [
    .localGet a, .localGet b, .i64Sub, .localSet 15,
    .localGet a, .localGet b, .i64LtU, .i64ExtendI32U,
    .localGet 15, .localGet bo, .i64Sub, .localSet r,
    .localGet 15, .localGet bo, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet bo
  ]
  -- Compare r (10..13) >= p (16..19) by subtracting p into x (2..5); if borrow == 0, copy x -> r
  let reduceRModP : List Instr := List.flatten [
    [.i64Const 0, .localSet 14],
    sbbLimb 10 16 2 14,
    sbbLimb 11 17 3 14,
    sbbLimb 12 18 4 14,
    sbbLimb 13 19 5 14,
    [
      .localGet 14, .i64Eqz,
      .ifElse .empty [
        .localGet 2, .localSet 10,
        .localGet 3, .localSet 11,
        .localGet 4, .localSet 12,
        .localGet 5, .localSet 13
      ] []
    ]
  ]
  let loadXY : List Instr := List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    initP,
    emitLoadBeU256Limbs (MemMap.calldataBase + 4) 2,
    emitLoadBeU256Limbs (MemMap.calldataBase + 36) 6
  ]
  let finish : List Instr :=
    emitStoreBeU256Limbs MemMap.returnBase 10 ++ [
      .i32Const MemMap.returnBase.toUInt32, .i32Const 32,
      .call HookIdx.writeResult, .i32Const 0, .ret
    ]
  let handleAdd : List Instr := List.flatten [
    loadXY,
    [.i64Const 0, .localSet 14],
    adcLimb 2 6 10 14,
    adcLimb 3 7 11 14,
    adcLimb 4 8 12 14,
    adcLimb 5 9 13 14,
    reduceRModP,
    finish
  ]
  let handleSub : List Instr := List.flatten [
    loadXY,
    [.i64Const 0, .localSet 14],
    sbbLimb 2 6 10 14,
    sbbLimb 3 7 11 14,
    sbbLimb 4 8 12 14,
    sbbLimb 5 9 13 14,
    -- If borrow != 0 (x < y), add P25519 back to r
    [
      .localGet 14, .i64Const 0, .i64Ne,
      .ifElse .empty (List.flatten [
        [.i64Const 0, .localSet 14],
        adcLimb 10 16 10 14,
        adcLimb 11 17 11 14,
        adcLimb 12 18 12 14,
        adcLimb 13 19 13 14
      ]) []
    ],
    finish
  ]
  let body : List Instr := List.flatten [
    [
      .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs
    ],
    emitLoadSelector,
    [
      .localSet 1,
      .localGet 1, .i32Const 0x25519001, .i32Eq, .ifElse .empty handleAdd [],
      .localGet 1, .i32Const 0x25519002, .i32Eq, .ifElse .empty handleSub [],
      .i32Const 1
    ]
  ]
  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32] ++ List.replicate 18 .i64
    body := body }

end Contracts.Crypto.Field25519
