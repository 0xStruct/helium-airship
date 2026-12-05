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
    params := [("a", .uint256), ("b", .uint256)], returns := [.uint256], isView := true }
]

/-- Build `user_entrypoint` for full 256-bit `add256` & `sub256` (4 × `i64` limbs). -/
def buildUInt256Entrypoint : FuncDef :=
  -- Locals: 0=argsLen(i32), 1=sel(i32),
  --         2..5 = a (w0..w3), 6..9 = b (w0..w3), 10..13 = res (w0..w3), 14 = carry/borrow (i64), 15 = tmp (i64)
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
    -- Revert on 256-bit overflow (carry != 0)
    ++ [.localGet 14, .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []]
    ++ finish
  let handleSub : List Instr :=
    loadAB
    ++ [.i64Const 0, .localSet 14]
    ++ sbbLimb 2 6 10 14
    ++ sbbLimb 3 7 11 14
    ++ sbbLimb 4 8 12 14
    ++ sbbLimb 5 9 13 14
    -- Revert on 256-bit underflow (borrow != 0)
    ++ [.localGet 14, .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []]
    ++ finish
  let body : List Instr := [
    .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
    .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs
  ] ++ emitLoadSelector ++ [
    .localSet 1,
    .localGet 1, .i32Const 0x11223344, .i32Eq, .ifElse .empty handleAdd [],
    .localGet 1, .i32Const 0x22334455, .i32Eq, .ifElse .empty handleSub [],
    .i32Const 1
  ]
  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32] ++ List.replicate 14 .i64
    body := body }

end Contracts.MathCoprocessor.UInt256Math
