import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi

namespace Contracts.MathCoprocessor.UInt256Math

open Helium.IR
open Helium.Stylus

def abiMethods : List AbiMethod := [
  { name := "add256", selector := 0x11223344,
    params := [("a", .uint256), ("b", .uint256)], returns := [.uint256], isView := true },
  { name := "sub256", selector := 0x22334455,
    params := [("a", .uint256), ("b", .uint256)], returns := [.uint256], isView := true },
  { name := "mul256", selector := 0x33445566,
    params := [("a", .uint256), ("b", .uint256)], returns := [.uint256], isView := true }
]

/-- Build `user_entrypoint` for full 256-bit `add256`, `sub256`, and `mul256` (4 × `i64` limbs),
    calling compiled `mul64Hi` at `mulHiIdx`. -/
def buildUInt256Entrypoint (mulHiIdx : Nat) : FuncDef :=
  -- Locals: 0=argsLen(i32), 1=sel(i32),
  --         2..5 = a (w0..w3), 6..9 = b (w0..w3), 10..13 = res (w0..w3), 14 = carry/borrow (i64), 15 = tmp (i64), 16 = prodLo (i64)
  let adcLimb (aLoc bLoc rLoc cLoc : Nat) : List Instr := [
    .localGet aLoc, .localGet bLoc, .i64Add, .localSet 15,
    .localGet 15, .localGet aLoc, .i64LtU, .i64ExtendI32U,
    .localGet 15, .localGet cLoc, .i64Add, .localSet rLoc,
    .localGet rLoc, .localGet 15, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet cLoc
  ]
  let sbbLimb (aLoc bLoc rLoc bOutLoc : Nat) : List Instr := [
    .localGet aLoc, .localGet bLoc, .i64Sub, .localSet 15,
    .localGet aLoc, .localGet bLoc, .i64LtU, .i64ExtendI32U,
    .localGet 15, .localGet bOutLoc, .i64Sub, .localSet rLoc,
    .localGet 15, .localGet bOutLoc, .i64LtU, .i64ExtendI32U,
    .i64Add, .localSet bOutLoc
  ]
  -- Multiply-accumulate: `res[rLoc] += a[aLoc] * b[bLoc] + carry`, updating `carry` (14)
  let macLimb (aLoc bLoc rLoc : Nat) : List Instr := [
    .localGet aLoc, .localGet bLoc, .i64Mul, .localSet 16,
    -- Add prodLo + res[rLoc] + carry -> res[rLoc], carry_add -> 15
    .localGet 16, .localGet rLoc, .i64Add, .localSet 15,
    .localGet 15, .localGet 16, .i64LtU, .i64ExtendI32U,
    .localGet 15, .localGet 14, .i64Add, .localSet rLoc,
    .localGet rLoc, .localGet 15, .i64LtU, .i64ExtendI32U,
    .i64Add,
    .localGet aLoc, .localGet bLoc, .call mulHiIdx,
    .i64Add, .localSet 14
  ]
  let loadAB : List Instr :=
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []]
    ++ emitLoadBeU256Limbs (MemMap.calldataBase + 4) 2
    ++ emitLoadBeU256Limbs (MemMap.calldataBase + 36) 6
  let finish : List Instr :=
    emitStoreBeU256Limbs MemMap.returnBase 10 ++ [
      .i32Const MemMap.returnBase.toUInt32, .i32Const 32,
      .call HookIdx.writeResult, .i32Const 0, .ret
    ]
  let handleAdd : List Instr :=
    loadAB
    ++ [.i64Const 0, .localSet 14]
    ++ adcLimb 2 6 10 14
    ++ adcLimb 3 7 11 14
    ++ adcLimb 4 8 12 14
    ++ adcLimb 5 9 13 14
    ++ [.localGet 14, .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []]
    ++ finish
  let handleSub : List Instr :=
    loadAB
    ++ [.i64Const 0, .localSet 14]
    ++ sbbLimb 2 6 10 14
    ++ sbbLimb 3 7 11 14
    ++ sbbLimb 4 8 12 14
    ++ sbbLimb 5 9 13 14
    ++ [.localGet 14, .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []]
    ++ finish
  let handleMul : List Instr := List.flatten [
    loadAB,
    [.i64Const 0, .localSet 10, .i64Const 0, .localSet 11, .i64Const 0, .localSet 12, .i64Const 0, .localSet 13],
    -- Row 0: a * b.w0
    [.i64Const 0, .localSet 14], macLimb 2 6 10, macLimb 3 6 11, macLimb 4 6 12, macLimb 5 6 13,
    -- Row 1: a * b.w1
    [.i64Const 0, .localSet 14], macLimb 2 7 11, macLimb 3 7 12, macLimb 4 7 13,
    -- Row 2: a * b.w2
    [.i64Const 0, .localSet 14], macLimb 2 8 12, macLimb 3 8 13,
    -- Row 3: a * b.w3
    [.i64Const 0, .localSet 14], macLimb 2 9 13,
    finish
  ]
  let body : List Instr := [
    .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
    .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs
  ] ++ emitLoadSelector ++ [
    .localSet 1,
    .localGet 1, .i32Const 0x11223344, .i32Eq, .ifElse .empty handleAdd [],
    .localGet 1, .i32Const 0x22334455, .i32Eq, .ifElse .empty handleSub [],
    .localGet 1, .i32Const 0x33445566, .i32Eq, .ifElse .empty handleMul [],
    .i32Const 1
  ]
  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32] ++ List.replicate 15 .i64
    body := body }

end Contracts.MathCoprocessor.UInt256Math
