import Helium.IR.WasmIR

namespace Helium.Target.Soroban

open Helium.IR

/-- Stellar Soroban `Val` tags (64-bit tagged values). -/
def TAG_VOID      : UInt64 := 2
def TAG_U64_SMALL : UInt64 := 6
def TAG_STORAGE_PERSISTENT : UInt64 := 1 -- StorageType::Persistent = 1 (encoded as i64)

/-- Encode a 32-bit big-endian integer for XDR custom sections. -/
private def xdrU32 (v : UInt32) : ByteArray :=
  ByteArray.mk #[
    ((v >>> 24) &&& 0xFF).toUInt8,
    ((v >>> 16) &&& 0xFF).toUInt8,
    ((v >>> 8)  &&& 0xFF).toUInt8,
    (v          &&& 0xFF).toUInt8
  ]

/-- Encode an XDR variable-length opaque/string padded to a 4-byte boundary. -/
private def xdrString (s : String) : ByteArray :=
  let bytes := s.toUTF8
  let padLen := (4 - (bytes.size % 4)) % 4
  let pad := ByteArray.mk (Array.mkArray padLen 0)
  xdrU32 bytes.size.toUInt32 ++ bytes ++ pad

/-- Soroban `contractenvmetav0` XDR payload:
    `SCEnvMetaEntry::InterfaceVersion(protocol = 21, pre_release = 0)`. -/
def sorobanEnvMetaXdr (protocol : UInt32 := 21) : ByteArray :=
  -- discriminant = 0 (SC_ENV_META_KIND_INTERFACE_VERSION), followed by u64 (protocol << 32 | 0)
  xdrU32 0 ++ xdrU32 protocol ++ xdrU32 0

/-- Soroban `contractspecv0` XDR entry for a function `(name, paramNames)` taking `u64` args and returning `u64` (or void). -/
def sorobanFnSpecXdr (name : String) (params : List String) (returnsU64 : Bool) : ByteArray :=
  -- SCSpecEntry::FunctionV0 (discriminant = 0)
  -- doc (""), name, inputs (vec of SCSpecFunctionInputV0 { doc, name, type=SC_SPEC_TYPE_U64(6) }),
  -- outputs (vec of 0 or 1 SC_SPEC_TYPE_U64(6))
  let inputs := params.foldl (fun acc p =>
    acc ++ xdrString "" ++ xdrString p ++ xdrU32 6
  ) (xdrU32 params.length.toUInt32)
  let outputs := if returnsU64 then xdrU32 1 ++ xdrU32 6 else xdrU32 0
  xdrU32 0 ++ xdrString "" ++ xdrString name ++ inputs ++ outputs

/-- Standard Soroban host imports (`l` = ledger storage, `x` = context, `a` = auth).
    Short 1-char module/field names match Soroban's canonical WASM host ABI (`env.json`). -/
def sorobanImports : List ImportFunc := [
  { modName := "l", fieldName := "_", -- put_contract_data(k: Val, v: Val, t: StorageType) -> VoidVal
    sig := { params := [.i64, .i64, .i64], results := [.i64] } },     -- 0
  { modName := "l", fieldName := "0", -- has_contract_data(k: Val, t: StorageType) -> BoolVal
    sig := { params := [.i64, .i64], results := [.i64] } },           -- 1
  { modName := "l", fieldName := "1", -- get_contract_data(k: Val, t: StorageType) -> Val
    sig := { params := [.i64, .i64], results := [.i64] } },           -- 2
  { modName := "x", fieldName := "4", -- get_ledger_timestamp() -> U64Val
    sig := { params := [], results := [.i64] } },                     -- 3
  { modName := "a", fieldName := "0", -- require_auth(addr: AddressVal) -> VoidVal
    sig := { params := [.i64], results := [.i64] } }                  -- 4
]

namespace SoroHook
def putData : Nat := 0
def hasData : Nat := 1
def getData : Nat := 2
def getTimestamp : Nat := 3
def requireAuth : Nat := 4
-- Extended Soroban Cross-Contract Call hooks from canonical `env.json` (`mod=d`, `fn=_`/`0`)
def callContract : Nat := 5
def tryCallContract : Nat := 6
end SoroHook

/-- Extended Soroban host imports including canonical `env.json` Cross-Contract Calls (`d._` = `call`, `d.0` = `try_call`). -/
def sorobanCpiImports : List ImportFunc := sorobanImports ++ [
  { modName := "d", fieldName := "_", -- call(contract: AddressObject, func: Symbol, args: VecObject) -> Val
    sig := { params := [.i64, .i64, .i64], results := [.i64] } },     -- 5
  { modName := "d", fieldName := "0", -- try_call(contract: AddressObject, func: Symbol, args: VecObject) -> Val
    sig := { params := [.i64, .i64, .i64], results := [.i64] } }      -- 6
]

/-- Emit a Soroban cross-contract call `d._(contractVal, funcSymVal, argsVecVal)` leaving the returned `Val` (`i64`) on stack. -/
def emitSorobanCrossCall (contractLocal funcSymLocal argsVecLocal : Nat) : List Instr := [
  .localGet contractLocal,
  .localGet funcSymLocal,
  .localGet argsVecLocal,
  .call SoroHook.callContract
]

/-- Wrap an internal `i64 -> ... -> i64` Helium function with Stellar Soroban's
    64-bit tagged `U64Small` `Val` ABI. -/
def wrapSorobanU64Small (exportName : String) (numParams : Nat) (innerIdx : Nat) : FuncDef :=
  let decodeArgs := (List.range numParams).flatMap fun i =>
    [.localGet i, .i64Const 8, .i64ShrU]
  let body := decodeArgs ++ [
    .call innerIdx,
    .i64Const 8, .i64Shl,
    .i64Const TAG_U64_SMALL, .i64Or
  ]
  { name := exportName
    sig := { params := List.replicate numParams .i64, results := [.i64] }
    locals := []
    body := body }

private def encU64SmallConst (v : UInt64) : UInt64 := (v <<< 8) ||| TAG_U64_SMALL

private def emitLoadSlot (slot : UInt64) (dstLocal : Nat) : List Instr := [
  .i64Const (encU64SmallConst slot), .i64Const TAG_STORAGE_PERSISTENT,
  .call SoroHook.hasData,
  -- Soroban BoolVal: true = 1 (tag 1), false = 0 (tag 0)
  .i64Const 0, .i64Ne,
  .ifElse .empty [
    .i64Const (encU64SmallConst slot), .i64Const TAG_STORAGE_PERSISTENT,
    .call SoroHook.getData,
    .i64Const 8, .i64ShrU, .localSet dstLocal
  ] [
    .i64Const 0, .localSet dstLocal
  ]
]

private def emitStoreSlot (slot : UInt64) (srcLocal : Nat) : List Instr := [
  .i64Const (encU64SmallConst slot),
  .localGet srcLocal, .i64Const 8, .i64Shl, .i64Const TAG_U64_SMALL, .i64Or,
  .i64Const TAG_STORAGE_PERSISTENT,
  .call SoroHook.putData, .drop
]

/-- Require `admin` authorization via Soroban's native `a.require_auth(adminVal)`.
    Slot 0 stores the admin `Val` (initialized on first `set_limits`). -/
private def emitRequireAdmin (allowInit : Bool) (adminParamLocal : Nat) : List Instr := [
  .i64Const (encU64SmallConst 0), .i64Const TAG_STORAGE_PERSISTENT,
  .call SoroHook.hasData, .i64Const 0, .i64Ne,
  .ifElse .empty [
    -- Verify adminParam == stored admin, then call require_auth
    .i64Const (encU64SmallConst 0), .i64Const TAG_STORAGE_PERSISTENT,
    .call SoroHook.getData, .localGet adminParamLocal, .i64Ne,
    .ifElse .empty [.unreachable] [],
    .localGet adminParamLocal, .call SoroHook.requireAuth, .drop
  ] (
    if allowInit then [
      .localGet adminParamLocal, .call SoroHook.requireAuth, .drop,
      .i64Const (encU64SmallConst 0), .localGet adminParamLocal,
      .i64Const TAG_STORAGE_PERSISTENT, .call SoroHook.putData, .drop
    ] else [.unreachable]
  )
]

/-- Build full stateful Stellar Soroban `CircuitBreaker` WASM module with
    `contractenvmetav0` and `contractspecv0` XDR custom sections. -/
def buildSorobanCircuitBreakerModule : WasmModule :=
  -- Nonce keys use slot offset `1000 + nonce` encoded as U64Small
  let setLimitsFn : FuncDef := {
    name := "set_limits", sig := { params := [.i64, .i64, .i64, .i64], results := [.i64] }
    locals := List.replicate 5 .i64
    -- params: 0=admin, 1=capVal, 2=wLimVal, 3=wDurVal; locals: 4=cap, 5=wLim, 6=wDur, 7=supply, 8=wOut
    body := List.flatten [
      emitRequireAdmin true 0,
      [.localGet 1, .i64Const 8, .i64ShrU, .localSet 4,
       .localGet 2, .i64Const 8, .i64ShrU, .localSet 5,
       .localGet 3, .i64Const 8, .i64ShrU, .localSet 6],
      emitLoadSlot 2 7,
      emitLoadSlot 7 8,
      [.localGet 4, .localGet 7, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 5, .localGet 8, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 6, .i64Eqz, .ifElse .empty [.unreachable] []],
      emitStoreSlot 3 4,
      emitStoreSlot 5 5,
      emitStoreSlot 4 6,
      [.i64Const TAG_VOID]
    ]
  }

  let mintFn : FuncDef := {
    name := "check_and_record_mint", sig := { params := [.i64, .i64], results := [.i64] }
    locals := List.replicate 6 .i64
    -- params: 0=nonceVal, 1=amtVal; locals: 2=paused, 3=nonceKey, 4=amt, 5=supply, 6=cap, 7=next
    body := List.flatten [
      emitLoadSlot 1 2,
      [.localGet 2, .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] [],
       .localGet 0, .i64Const 8, .i64ShrU, .i64Const 1000, .i64Add,
       .i64Const 8, .i64Shl, .i64Const TAG_U64_SMALL, .i64Or, .localTee 3,
       .i64Const TAG_STORAGE_PERSISTENT, .call SoroHook.hasData,
       .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] [],
       .localGet 1, .i64Const 8, .i64ShrU, .localSet 4],
      emitLoadSlot 2 5,
      emitLoadSlot 3 6,
      [.localGet 5, .localGet 4, .i64Add, .localTee 7,
       .localGet 5, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 7, .localGet 6, .i64GtU, .ifElse .empty [.unreachable] []],
      emitStoreSlot 2 7,
      [.localGet 3, .i64Const (encU64SmallConst 1), .i64Const TAG_STORAGE_PERSISTENT,
       .call SoroHook.putData, .drop, .i64Const TAG_VOID]
    ]
  }

  let outflowFn : FuncDef := {
    name := "check_and_record_outflow", sig := { params := [.i64, .i64], results := [.i64] }
    locals := List.replicate 10 .i64
    -- params: 0=nonceVal, 1=amtVal
    -- locals: 2=paused, 3=nonceKey, 4=amt, 5=supply, 6=wDur, 7=wLim, 8=wStart, 9=wOut, 10=now, 11=nextOut
    body := List.flatten [
      emitLoadSlot 1 2,
      [.localGet 2, .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] [],
       .localGet 0, .i64Const 8, .i64ShrU, .i64Const 1000, .i64Add,
       .i64Const 8, .i64Shl, .i64Const TAG_U64_SMALL, .i64Or, .localTee 3,
       .i64Const TAG_STORAGE_PERSISTENT, .call SoroHook.hasData,
       .i64Const 0, .i64Ne, .ifElse .empty [.unreachable] [],
       .localGet 1, .i64Const 8, .i64ShrU, .localSet 4],
      emitLoadSlot 2 5,
      [.localGet 4, .localGet 5, .i64GtU, .ifElse .empty [.unreachable] []],
      emitLoadSlot 4 6,
      emitLoadSlot 5 7,
      emitLoadSlot 6 8,
      emitLoadSlot 7 9,
      [.call SoroHook.getTimestamp, .i64Const 8, .i64ShrU, .localSet 10,
       .localGet 10, .localGet 8, .localGet 6, .i64Add, .i64GeU,
       .ifElse .empty [.localGet 10, .localSet 8, .i64Const 0, .localSet 9] [],
       .localGet 9, .localGet 4, .i64Add, .localTee 11,
       .localGet 9, .i64LtU, .ifElse .empty [.unreachable] [],
       .localGet 11, .localGet 7, .i64GtU, .ifElse .empty [.unreachable] [],
       .localGet 5, .localGet 4, .i64Sub, .localSet 5],
      emitStoreSlot 2 5,
      emitStoreSlot 6 8,
      emitStoreSlot 7 11,
      [.localGet 3, .i64Const (encU64SmallConst 1), .i64Const TAG_STORAGE_PERSISTENT,
       .call SoroHook.putData, .drop, .i64Const TAG_VOID]
    ]
  }

  let pauseFn : FuncDef := {
    name := "emergency_pause", sig := { params := [.i64], results := [.i64] }
    locals := [.i64]
    body := emitRequireAdmin false 0 ++ [.i64Const 1, .localSet 1] ++ emitStoreSlot 1 1 ++ [.i64Const TAG_VOID]
  }

  let unpauseFn : FuncDef := {
    name := "unpause", sig := { params := [.i64], results := [.i64] }
    locals := [.i64]
    body := emitRequireAdmin false 0 ++ [.i64Const 0, .localSet 1] ++ emitStoreSlot 1 1 ++ [.i64Const TAG_VOID]
  }

  let viewSlot (name : String) (slot : UInt64) : FuncDef := {
    name := name, sig := { params := [], results := [.i64] }
    locals := [.i64]
    body := emitLoadSlot slot 0 ++ [.localGet 0, .i64Const 8, .i64Shl, .i64Const TAG_U64_SMALL, .i64Or]
  }

  let remCapFn : FuncDef := {
    name := "remaining_window_capacity", sig := { params := [], results := [.i64] }
    locals := List.replicate 5 .i64
    body := List.flatten [
      emitLoadSlot 4 0, emitLoadSlot 5 1, emitLoadSlot 6 2, emitLoadSlot 7 3,
      [.call SoroHook.getTimestamp, .i64Const 8, .i64ShrU, .localSet 4,
       .localGet 4, .localGet 2, .localGet 0, .i64Add, .i64GeU,
       .ifElse .empty [.i64Const 0, .localSet 3] [],
       .localGet 1, .localGet 3, .i64GtU,
       .ifElse (.val .i64) [.localGet 1, .localGet 3, .i64Sub] [.i64Const 0],
       .i64Const 8, .i64Shl, .i64Const TAG_U64_SMALL, .i64Or]
    ]
  }

  let specPayload :=
    sorobanFnSpecXdr "set_limits" ["admin", "supply_cap", "window_limit", "window_duration"] false
    ++ sorobanFnSpecXdr "check_and_record_mint" ["nonce", "amount"] false
    ++ sorobanFnSpecXdr "check_and_record_outflow" ["nonce", "amount"] false
    ++ sorobanFnSpecXdr "emergency_pause" ["admin"] false
    ++ sorobanFnSpecXdr "unpause" ["admin"] false
    ++ sorobanFnSpecXdr "global_supply" [] true
    ++ sorobanFnSpecXdr "is_paused" [] true
    ++ sorobanFnSpecXdr "remaining_window_capacity" [] true

  let base := sorobanImports.length
  let funcs := [setLimitsFn, mintFn, outflowFn, pauseFn, unpauseFn,
                viewSlot "global_supply" 2, viewSlot "is_paused" 1, remCapFn]
  { imports := sorobanImports
    funcs := funcs
    memoryPages := 1
    exports := [
      { name := "set_limits", desc := .func base },
      { name := "check_and_record_mint", desc := .func (base + 1) },
      { name := "check_and_record_outflow", desc := .func (base + 2) },
      { name := "emergency_pause", desc := .func (base + 3) },
      { name := "unpause", desc := .func (base + 4) },
      { name := "global_supply", desc := .func (base + 5) },
      { name := "is_paused", desc := .func (base + 6) },
      { name := "remaining_window_capacity", desc := .func (base + 7) },
      { name := "memory", desc := .memory 0 }
    ]
    customSecs := [
      ("contractenvmetav0", sorobanEnvMetaXdr 21),
      ("contractspecv0", specPayload)
    ] }

end Helium.Target.Soroban
