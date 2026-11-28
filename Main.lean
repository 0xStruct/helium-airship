import Lean
import Helium
import Contracts

open Lean
open Helium.IR
open Helium.Emit
open Helium.Stylus
open Helium.Lower

/-- Build `user_entrypoint(argsLen: i32) -> i32` for `Counter` using LCNF-compiled
    `stepInc` (funcIdx = standardImports.length) and `stepAdd` (funcIdx = standardImports.length + 1). -/
def buildCounterEntrypoint (incIdx addIdx : Nat) : FuncDef :=
  -- Locals: 0=argsLen (param), 1=selector (i32), 2=curVal (i64), 3=newVal (i64)
  let loadSlot0 : List Instr := [
    -- Zero 32-byte key at slotKeyPtr (slot 0)
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
    .i32Const MemMap.slotKeyPtr.toUInt32,
    .i32Const MemMap.slotValPtr.toUInt32,
    .call HookIdx.storageLoadBytes32
  ] ++ emitLoadBeU64 MemMap.slotValPtr 24 ++ [.localSet 2]

  let storeAndReturnNewVal : List Instr :=
    emitStoreBeU256FromI64 MemMap.slotValPtr 3 [.localGet 3] ++ [
      .i32Const MemMap.slotKeyPtr.toUInt32,
      .i32Const MemMap.slotValPtr.toUInt32,
      .call HookIdx.storageCacheBytes32,
      .i32Const 1,
      .call HookIdx.storageFlushCache
    ] ++ emitStoreBeU256FromI64 MemMap.returnBase 3 [.localGet 3] ++ [
      .i32Const MemMap.returnBase.toUInt32,
      .i32Const 32,
      .call HookIdx.writeResult,
      .i32Const 0,
      .ret
    ]

  let returnCurVal : List Instr :=
    emitStoreBeU256FromI64 MemMap.returnBase 3 [.localGet 2] ++ [
      .i32Const MemMap.returnBase.toUInt32,
      .i32Const 32,
      .call HookIdx.writeResult,
      .i32Const 0,
      .ret
    ]

  let body : List Instr := [
    -- Require calldata >= 4 bytes
    .localGet 0,
    .i32Const 4,
    .i32LtU,
    .ifElse .empty [.i32Const 1, .ret] [],
    -- Read calldata into calldataBase
    .i32Const MemMap.calldataBase.toUInt32,
    .call HookIdx.readArgs
  ] ++ emitLoadSelector ++ [.localSet 1] ++ loadSlot0 ++ [
    -- get(): 0x6d4ce63c
    .localGet 1, .i32Const 0x6d4ce63c, .i32Eq,
    .ifElse .empty returnCurVal [],
    -- increment(): 0xd09de08a
    .localGet 1, .i32Const 0xd09de08a, .i32Eq,
    .ifElse .empty ([.localGet 2, .call incIdx, .localSet 3] ++ storeAndReturnNewVal) [],
    -- add(uint256): 0x1003e2d2
    .localGet 1, .i32Const 0x1003e2d2, .i32Eq,
    .ifElse .empty (
      [.localGet 0, .i32Const 36, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
       .localGet 2]
      ++ emitLoadBeU64 (MemMap.calldataBase + 4) 24
      ++ [.call addIdx, .localSet 3]
      ++ storeAndReturnNewVal
    ) [],
    -- Unknown selector -> revert (status 1)
    .i32Const 1
  ]

  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64, .i64]
    body := body }

def main (args : List String) : IO UInt32 := do
  let outDir := args.headD "build"
  IO.FS.createDirAll outDir

  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Counter.Counter }] {}

  let baseIdx := standardImports.length
  let incFn ← match ← compileNamedDef env ``Contracts.Counter.stepInc with
    | .ok f => pure f
    | .error e => IO.eprintln s!"Error compiling stepInc: {e}"; return 1
  let addFn ← match ← compileNamedDef env ``Contracts.Counter.stepAdd with
    | .ok f => pure f
    | .error e => IO.eprintln s!"Error compiling stepAdd: {e}"; return 1

  let entryFn := buildCounterEntrypoint baseIdx (baseIdx + 1)
  let entryIdx := baseIdx + 2

  let mod : WasmModule := {
    imports := standardImports
    funcs := [incFn, addFn, entryFn]
    memoryPages := 1
    exports := [
      { name := "user_entrypoint", desc := .func entryIdx },
      { name := "memory", desc := .memory 0 }
    ]
  }

  let wasmBytes := emitWasm mod
  let wasmPath := s!"{outDir}/counter.wasm"
  IO.FS.writeBinFile wasmPath wasmBytes

  let solText := generateSolInterface "ICounter" Contracts.Counter.abiMethods
  let solPath := s!"{outDir}/ICounter.sol"
  IO.FS.writeFile solPath solText

  IO.println s!"Emitted {wasmPath} ({wasmBytes.size} bytes) and {solPath}"
  return 0
