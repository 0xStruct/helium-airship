import Helium.IR.WasmIR

namespace Helium.Target.CosmWasm

open Helium.IR

/-- CosmWasm 1.x/2.x static bump allocator (`allocate(size: i32) -> i32` returning
    a fixed linear-memory region descriptor at `0x4000`) and `deallocate(ptr: i32)`. -/
def makeAllocateFn : FuncDef :=
  { name := "allocate"
    sig := { params := [.i32], results := [.i32] }
    locals := []
    body := [
      -- CosmWasm Region header at 0x4000: { offset: 0x4010, capacity: size, length: 0 }
      .i32Const 0x4000, .i32Const 0x4010, .i32Store 2 0,
      .i32Const 0x4000, .localGet 0,      .i32Store 2 4,
      .i32Const 0x4000, .i32Const 0,      .i32Store 2 8,
      .i32Const 0x4000
    ] }

def makeDeallocateFn : FuncDef :=
  { name := "deallocate"
    sig := { params := [.i32], results := [] }
    locals := []
    body := [] }

def makeInterfaceVersionFn : FuncDef :=
  { name := "interface_version_8"
    sig := { params := [], results := [] }
    locals := []
    body := [] }

/-- Canonical CosmWasm v8 `"env"` storage imports using 12-byte Region descriptors `{ offset, capacity, length }`. -/
def cosmWasmImports : List ImportFunc := [
  { modName := "env", fieldName := "db_read",
    sig := { params := [.i32], results := [.i32] } },        -- 0
  { modName := "env", fieldName := "db_write",
    sig := { params := [.i32, .i32], results := [] } },      -- 1
  { modName := "env", fieldName := "db_remove",
    sig := { params := [.i32], results := [] } }             -- 2
]

namespace CwHook
def dbRead   : Nat := 0
def dbWrite  : Nat := 1
def dbRemove : Nat := 2
end CwHook

-- Static CosmWasm memory layout:
-- 0x4000 : host allocate() Region descriptor + buffer at 0x4010
-- 0x4200 : key Region descriptor { offset: 0x4210, capacity: 16, length: 8 }
-- 0x4210 : key bytes (8-byte slot or 16-byte nonce key)
-- 0x4240 : val Region descriptor { offset: 0x4250, capacity: 8, length: 8 }
-- 0x4250 : val bytes (8-byte LE u64)

private def cwLoadSlot (slot : UInt64) (dstLocal : Nat) (regLocal : Nat) : List Instr := [
  .i32Const 0x4200, .i32Const 0x4210, .i32Store 2 0,
  .i32Const 0x4200, .i32Const 8, .i32Store 2 4,
  .i32Const 0x4200, .i32Const 8, .i32Store 2 8,
  .i32Const 0x4210, .i64Const slot, .i64Store 3 0,
  .i32Const 0x4200, .call CwHook.dbRead, .localSet regLocal,
  .localGet regLocal, .i32Const 0, .i32Ne,
  .ifElse .empty [
    -- Dereference returned Region.offset (at regLocal + 0) and load LE u64
    .localGet regLocal, .i32Load 2 0, .i64Load 3 0, .localSet dstLocal
  ] [
    .i64Const 0, .localSet dstLocal
  ]
]

private def cwStoreSlot (slot : UInt64) (srcLocal : Nat) : List Instr := [
  .i32Const 0x4200, .i32Const 0x4210, .i32Store 2 0,
  .i32Const 0x4200, .i32Const 8, .i32Store 2 4,
  .i32Const 0x4200, .i32Const 8, .i32Store 2 8,
  .i32Const 0x4210, .i64Const slot, .i64Store 3 0,
  .i32Const 0x4240, .i32Const 0x4250, .i32Store 2 0,
  .i32Const 0x4240, .i32Const 8, .i32Store 2 4,
  .i32Const 0x4240, .i32Const 8, .i32Store 2 8,
  .i32Const 0x4250, .localGet srcLocal, .i64Store 3 0,
  .i32Const 0x4200, .i32Const 0x4240, .call CwHook.dbWrite
]

private def cwCheckAndMarkNonce (nonceLocal : Nat) (regLocal : Nat) : List Instr := [
  .i32Const 0x4200, .i32Const 0x4210, .i32Store 2 0,
  .i32Const 0x4200, .i32Const 16, .i32Store 2 4,
  .i32Const 0x4200, .i32Const 16, .i32Store 2 8,
  .i32Const 0x4210, .i64Const 0x4E4F4E4345, .i64Store 3 0,
  .i32Const 0x4210, .localGet nonceLocal, .i64Store 3 8,
  .i32Const 0x4200, .call CwHook.dbRead, .localSet regLocal,
  .localGet regLocal, .i32Const 0, .i32Ne, .ifElse .empty [.unreachable] [],
  .i32Const 0x4240, .i32Const 0x4250, .i32Store 2 0,
  .i32Const 0x4240, .i32Const 8, .i32Store 2 4,
  .i32Const 0x4240, .i32Const 8, .i32Store 2 8,
  .i32Const 0x4250, .i64Const 1, .i64Store 3 0,
  .i32Const 0x4200, .i32Const 0x4240, .call CwHook.dbWrite
]

/-- Build full stateful CosmWasm v8 `CircuitBreaker` module (4th WASM chain Twin Guardrail).
    Slots: 0=admin, 1=paused, 2=globalSupply, 3=supplyCap, 4=windowLimit, 5=windowOutflow. -/
def buildCosmWasmCircuitBreakerModule : WasmModule :=
  let setLimitsFn : FuncDef := {
    -- params: 0=admin, 1=supplyCap, 2=windowLimit; locals: 3=storedAdmin(i64), 4=reg(i32)
    name := "set_limits"
    sig := { params := [.i64, .i64, .i64], results := [] }
    locals := [.i64, .i32]
    body := List.flatten [
      cwLoadSlot 0 3 4,
      [.localGet 3, .i64Const 0, .i64Ne,
       .ifElse .empty [.localGet 3, .localGet 0, .i64Ne, .ifElse .empty [.unreachable] []]
                      (cwStoreSlot 0 0)],
      cwStoreSlot 3 1,
      cwStoreSlot 4 2
    ]
  }
  let mintFn : FuncDef := {
    -- params: 0=nonce, 1=amount; locals: 2=paused, 3=supply, 4=cap, 5=newSupply (i64), 6=reg(i32)
    name := "check_and_record_mint"
    sig := { params := [.i64, .i64], results := [] }
    locals := [.i64, .i64, .i64, .i64, .i32]
    body := List.flatten [
      cwLoadSlot 1 2 6,
      [.localGet 2, .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] []],
      cwCheckAndMarkNonce 0 6,
      cwLoadSlot 2 3 6,
      cwLoadSlot 3 4 6,
      [.localGet 3, .localGet 1, .i64Add, .localSet 5,
       .localGet 5, .localGet 3, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 5, .localGet 4, .i64GtU, .ifElse .empty [.unreachable] []],
      cwStoreSlot 2 5
    ]
  }
  let outflowFn : FuncDef := {
    -- params: 0=nonce, 1=amount; locals: 2=paused, 3=outflow, 4=wLimit, 5=newOutflow (i64), 6=reg(i32)
    name := "check_and_record_outflow"
    sig := { params := [.i64, .i64], results := [] }
    locals := [.i64, .i64, .i64, .i64, .i32]
    body := List.flatten [
      cwLoadSlot 1 2 6,
      [.localGet 2, .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] []],
      cwCheckAndMarkNonce 0 6,
      cwLoadSlot 5 3 6,
      cwLoadSlot 4 4 6,
      [.localGet 3, .localGet 1, .i64Add, .localSet 5,
       .localGet 5, .localGet 3, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 5, .localGet 4, .i64GtU, .ifElse .empty [.unreachable] []],
      cwStoreSlot 5 5
    ]
  }
  let setPausedFn (fnName : String) (v : UInt64) : FuncDef := {
    name := fnName, sig := { params := [.i64], results := [] }
    locals := [.i64, .i64, .i32]
    body := List.flatten [
      cwLoadSlot 0 1 3,
      [.localGet 1, .localGet 0, .i64Ne, .ifElse .empty [.unreachable] [],
       .i64Const v, .localSet 2],
      cwStoreSlot 1 2
    ]
  }
  let viewSlot (fnName : String) (slot : UInt64) : FuncDef := {
    name := fnName, sig := { params := [], results := [.i64] }
    locals := [.i64, .i32]
    body := cwLoadSlot slot 0 1 ++ [.localGet 0]
  }
  let base := cosmWasmImports.length
  let funcs := [
    makeAllocateFn, makeDeallocateFn, makeInterfaceVersionFn,
    setLimitsFn, mintFn, outflowFn,
    setPausedFn "emergency_pause" 1, setPausedFn "unpause" 0,
    viewSlot "global_supply" 2, viewSlot "is_paused" 1
  ]
  { imports := cosmWasmImports
    funcs := funcs
    memoryPages := 1
    exports := [
      { name := "allocate", desc := .func (base + 0) },
      { name := "deallocate", desc := .func (base + 1) },
      { name := "interface_version_8", desc := .func (base + 2) },
      { name := "set_limits", desc := .func (base + 3) },
      { name := "check_and_record_mint", desc := .func (base + 4) },
      { name := "check_and_record_outflow", desc := .func (base + 5) },
      { name := "emergency_pause", desc := .func (base + 6) },
      { name := "unpause", desc := .func (base + 7) },
      { name := "global_supply", desc := .func (base + 8) },
      { name := "is_paused", desc := .func (base + 9) },
      { name := "memory", desc := .memory 0 }
    ] }

end Helium.Target.CosmWasm
