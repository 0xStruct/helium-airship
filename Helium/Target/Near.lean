import Helium.IR.WasmIR

namespace Helium.Target.Near

open Helium.IR

/-- Full NEAR Protocol `"env"` register-based host imports for stateful contracts. -/
def nearImports : List ImportFunc := [
  { modName := "env", fieldName := "input",
    sig := { params := [.i64], results := [] } },                        -- 0
  { modName := "env", fieldName := "read_register",
    sig := { params := [.i64, .i64], results := [] } },                  -- 1
  { modName := "env", fieldName := "value_return",
    sig := { params := [.i64, .i64], results := [] } },                  -- 2
  { modName := "env", fieldName := "storage_read",
    sig := { params := [.i64, .i64, .i64], results := [.i64] } },        -- 3
  { modName := "env", fieldName := "storage_write",
    sig := { params := [.i64, .i64, .i64, .i64, .i64], results := [.i64] } }, -- 4
  { modName := "env", fieldName := "storage_has_key",
    sig := { params := [.i64, .i64], results := [.i64] } },              -- 5
  { modName := "env", fieldName := "predecessor_account_id",
    sig := { params := [.i64], results := [] } },                        -- 6
  { modName := "env", fieldName := "register_len",
    sig := { params := [.i64], results := [.i64] } },                    -- 7
  { modName := "env", fieldName := "block_timestamp",
    sig := { params := [], results := [.i64] } },                        -- 8
  { modName := "env", fieldName := "keccak256",
    sig := { params := [.i64, .i64, .i64], results := [] } },            -- 9
  { modName := "env", fieldName := "panic_utf8",
    sig := { params := [.i64, .i64], results := [] } }                   -- 10
]

namespace NearHook
def input : Nat := 0
def readRegister : Nat := 1
def valueReturn : Nat := 2
def storageRead : Nat := 3
def storageWrite : Nat := 4
def storageHasKey : Nat := 5
def predecessorAccountId : Nat := 6
def registerLen : Nat := 7
def blockTimestamp : Nat := 8
def keccak256 : Nat := 9
def panicUtf8 : Nat := 10
-- Extended NEAR Cross-Contract Call (Promise) hooks (when importing `nearCpiImports`)
def promiseBatchCreate : Nat := 11
def promiseBatchActionFunctionCall : Nat := 12
def promiseReturn : Nat := 13
end NearHook

/-- Extended NEAR `"env"` host imports including cross-contract Promise Batch CPI (e.g., NEP-141 transfers). -/
def nearCpiImports : List ImportFunc := nearImports ++ [
  { modName := "env", fieldName := "promise_batch_create",
    sig := { params := [.i64, .i64], results := [.i64] } },                              -- 11
  { modName := "env", fieldName := "promise_batch_action_function_call",
    sig := { params := [.i64, .i64, .i64, .i64, .i64, .i64, .i64], results := [] } },    -- 12
  { modName := "env", fieldName := "promise_return",
    sig := { params := [.i64], results := [] } }                                         -- 13
]

/-- Emit a NEAR cross-contract Promise call (`promise_batch_create` + `action_function_call` + `promise_return`).
    `promiseIdxLocal` is an `i64` local holding the promise ID. -/
def emitNearCrossCall (acctLen acctPtr methodLen methodPtr argsLen argsPtr amountPtr gas : UInt64)
    (promiseIdxLocal : Nat) : List Instr := [
  .i64Const acctLen, .i64Const acctPtr, .call NearHook.promiseBatchCreate,
  .localSet promiseIdxLocal,
  .localGet promiseIdxLocal,
  .i64Const methodLen, .i64Const methodPtr,
  .i64Const argsLen, .i64Const argsPtr,
  .i64Const amountPtr, .i64Const gas,
  .call NearHook.promiseBatchActionFunctionCall,
  .localGet promiseIdxLocal, .call NearHook.promiseReturn
]

-- Static linear memory map for heap-free NEAR contracts:
-- 0x0000..0x0FFF : Borsh input buffer
-- 0x1000..0x1FFF : Borsh return buffer
-- 0x2000..0x20FF : storage key scratch (8 bytes for scalar slots, 32 bytes for nonce hash)
-- 0x2100..0x21FF : storage value scratch (8 bytes LE u64, or up to 64 bytes for admin AccountId)
-- 0x2200..0x22FF : predecessor_account_id scratch (up to 64 bytes)
-- 0x2300..0x23FF : panic message scratch

/-- Wrap a compiled Lean `UInt64^n -> UInt64` function with NEAR's register + Borsh LE ABI. -/
def wrapNearBorshFn (exportName : String) (numParams : Nat) (innerIdx : Nat) : FuncDef :=
  let loadArgs := (List.range numParams).flatMap fun i =>
    [.i32Const 0x0000, .i64Load 3 (i * 8)]
  let body := [
    .i64Const 0, .call NearHook.input,
    .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister
  ] ++ [.i32Const 0x1000] ++ loadArgs ++ [
    .call innerIdx,
    .i64Store 3 0,
    .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn
  ]
  { name := exportName
    sig := { params := [], results := [] }
    locals := []
    body := body }

private def emitNearPanic : List Instr :=
  [.i64Const 0, .i64Const 0x2300, .call NearHook.panicUtf8, .unreachable]

private def emitLoadSlotU64 (slot : UInt64) (dstLocal : Nat) : List Instr := [
  .i32Const 0x2000, .i64Const slot, .i64Store 3 0,
  .i64Const 8, .i64Const 0x2000, .i64Const 1, .call NearHook.storageRead,
  .i64Const 1, .i64Eq,
  .ifElse .empty [
    .i64Const 1, .i64Const 0x2100, .call NearHook.readRegister,
    .i32Const 0x2100, .i64Load 3 0, .localSet dstLocal
  ] [
    .i64Const 0, .localSet dstLocal
  ]
]

private def emitStoreSlotU64 (slot : UInt64) (srcLocal : Nat) : List Instr := [
  .i32Const 0x2000, .i64Const slot, .i64Store 3 0,
  .i32Const 0x2100, .localGet srcLocal, .i64Store 3 0,
  .i64Const 8, .i64Const 0x2000, .i64Const 8, .i64Const 0x2100, .i64Const 2,
  .call NearHook.storageWrite, .drop
]

/-- Require `predecessor_account_id() == admin` (stored at slot 0 as 32-byte keccak256 hash).
    If `allowInit = true` and slot 0 is absent, initializes `admin = keccak256(predecessor_account_id)`. -/
private def emitRequireAdmin (allowInit : Bool) (lenLocal : Nat) : List Instr :=
  let hashPred : List Instr := [
    .i64Const 3, .call NearHook.predecessorAccountId,
    .i64Const 3, .call NearHook.registerLen, .localSet lenLocal,
    .i64Const 3, .i64Const 0x2200, .call NearHook.readRegister,
    .localGet lenLocal, .i64Const 0x2200, .i64Const 4, .call NearHook.keccak256,
    .i64Const 4, .i64Const 0x2200, .call NearHook.readRegister
  ]
  let isEq32 : List Instr := [0, 8, 16, 24].foldl (fun acc off =>
    let c := [.i32Const 0x2100, .i64Load 3 off, .i32Const 0x2200, .i64Load 3 off, .i64Eq]
    if acc.isEmpty then c else acc ++ c ++ [.i32And]) []
  let storeAdmin : List Instr := [
    .i32Const 0x2000, .i64Const 0, .i64Store 3 0,
    .i64Const 8, .i64Const 0x2000, .i64Const 32, .i64Const 0x2200, .i64Const 2,
    .call NearHook.storageWrite, .drop
  ]
  hashPred ++ [
    .i32Const 0x2000, .i64Const 0, .i64Store 3 0,
    .i64Const 8, .i64Const 0x2000, .i64Const 1, .call NearHook.storageRead,
    .i64Const 1, .i64Eq,
    .ifElse .empty (
      [.i64Const 1, .i64Const 0x2100, .call NearHook.readRegister]
      ++ isEq32 ++ [.i32Eqz, .ifElse .empty emitNearPanic []]
    ) (
      if allowInit then storeAdmin else emitNearPanic
    )
  ]

/-- Build full stateful NEAR `CircuitBreaker` WASM module sharing the exact same
    invariants and state model as Arbitrum Stylus `CircuitBreaker`. -/
def buildNearCircuitBreakerModule : WasmModule :=
  -- Methods:
  -- 0: set_limits(cap: u64, window_limit: u64, window_duration: u64) [24B Borsh]
  -- 1: check_and_record_mint(nonce: [u8;32], amount: u64) [40B Borsh]
  -- 2: check_and_record_outflow(nonce: [u8;32], amount: u64) [40B Borsh]
  -- 3: emergency_pause()
  -- 4: unpause()
  -- 5: global_supply() -> u64
  -- 6: is_paused() -> u64
  -- 7: remaining_window_capacity() -> u64
  let setLimitsFn : FuncDef := {
    name := "set_limits", sig := { params := [], results := [] }
    locals := List.replicate 7 .i64
    -- locals: 0=len, 1=cap, 2=wLim, 3=wDur, 4=supply, 5=wOut
    body := List.flatten [
      emitRequireAdmin true 0,
      [.i64Const 0, .call NearHook.input, .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
       .i32Const 0x0000, .i64Load 3 0,  .localSet 1,
       .i32Const 0x0000, .i64Load 3 8,  .localSet 2,
       .i32Const 0x0000, .i64Load 3 16, .localSet 3],
      emitLoadSlotU64 2 4,
      emitLoadSlotU64 7 5,
      [.localGet 1, .localGet 4, .i64LtU, .ifElse .empty emitNearPanic [],
       .localGet 2, .localGet 5, .i64LtU, .ifElse .empty emitNearPanic [],
       .localGet 3, .i64Eqz, .ifElse .empty emitNearPanic []],
      emitStoreSlotU64 3 1,
      emitStoreSlotU64 5 2,
      emitStoreSlotU64 4 3
    ]
  }

  let checkNonceAndHash : List Instr := [
    -- Copy 32-byte nonce from 0x0000..0x0020 and tag byte 8 at 0x0020 -> keccak256 into 0x2000
    .i32Const 0x0000, .i64Const 8, .i64Store 3 32,
    .i64Const 40, .i64Const 0x0000, .i64Const 5, .call NearHook.keccak256,
    .i64Const 5, .i64Const 0x2000, .call NearHook.readRegister,
    .i64Const 32, .i64Const 0x2000, .call NearHook.storageHasKey,
    .i64Const 0, .i64Ne, .ifElse .empty emitNearPanic []
  ]

  let markNonceUsed : List Instr := [
    .i64Const 5, .i64Const 0x2000, .call NearHook.readRegister,
    .i32Const 0x2100, .i64Const 1, .i64Store 3 0,
    .i64Const 32, .i64Const 0x2000, .i64Const 8, .i64Const 0x2100, .i64Const 2,
    .call NearHook.storageWrite, .drop
  ]

  let mintFn : FuncDef := {
    name := "check_and_record_mint", sig := { params := [], results := [] }
    locals := List.replicate 6 .i64
    -- locals: 0=paused, 1=amount, 2=supply, 3=cap, 4=next
    body := List.flatten [
      emitLoadSlotU64 1 0,
      [.localGet 0, .i64Const 0, .i64Ne, .ifElse .empty emitNearPanic [],
       .i64Const 0, .call NearHook.input, .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
       .i32Const 0x0000, .i64Load 3 32, .localSet 1],
      checkNonceAndHash,
      emitLoadSlotU64 2 2,
      emitLoadSlotU64 3 3,
      [.localGet 2, .localGet 1, .i64Add, .localTee 4,
       .localGet 2, .i64LtU, .ifElse .empty emitNearPanic [],
       .localGet 4, .localGet 3, .i64GtU, .ifElse .empty emitNearPanic []],
      emitStoreSlotU64 2 4,
      markNonceUsed
    ]
  }

  let outflowFn : FuncDef := {
    name := "check_and_record_outflow", sig := { params := [], results := [] }
    locals := List.replicate 9 .i64
    -- locals: 0=paused, 1=amount, 2=supply, 3=wDur, 4=wLim, 5=wStart, 6=wOut, 7=nowSec, 8=nextOut
    body := List.flatten [
      emitLoadSlotU64 1 0,
      [.localGet 0, .i64Const 0, .i64Ne, .ifElse .empty emitNearPanic [],
       .i64Const 0, .call NearHook.input, .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
       .i32Const 0x0000, .i64Load 3 32, .localSet 1],
      checkNonceAndHash,
      emitLoadSlotU64 2 2,
      [.localGet 1, .localGet 2, .i64GtU, .ifElse .empty emitNearPanic []],
      emitLoadSlotU64 4 3,
      emitLoadSlotU64 5 4,
      emitLoadSlotU64 6 5,
      emitLoadSlotU64 7 6,
      -- NEAR block_timestamp is in nanoseconds -> convert to seconds
      [.call NearHook.blockTimestamp, .i64Const 1000000000, .i64DivU, .localSet 7,
       .localGet 7, .localGet 5, .localGet 3, .i64Add, .i64GeU,
       .ifElse .empty [.localGet 7, .localSet 5, .i64Const 0, .localSet 6] [],
       .localGet 6, .localGet 1, .i64Add, .localTee 8,
       .localGet 6, .i64LtU, .ifElse .empty emitNearPanic [],
       .localGet 8, .localGet 4, .i64GtU, .ifElse .empty emitNearPanic [],
       .localGet 2, .localGet 1, .i64Sub, .localSet 2],
      emitStoreSlotU64 2 2,
      emitStoreSlotU64 6 5,
      emitStoreSlotU64 7 8,
      markNonceUsed
    ]
  }

  let pauseFn : FuncDef := {
    name := "emergency_pause", sig := { params := [], results := [] }
    locals := [.i64, .i64]
    body := emitRequireAdmin false 0 ++ [.i64Const 1, .localSet 1] ++ emitStoreSlotU64 1 1
  }

  let unpauseFn : FuncDef := {
    name := "unpause", sig := { params := [], results := [] }
    locals := [.i64, .i64]
    body := emitRequireAdmin false 0 ++ [.i64Const 0, .localSet 1] ++ emitStoreSlotU64 1 1
  }

  let viewSlot (name : String) (slot : UInt64) : FuncDef := {
    name := name, sig := { params := [], results := [] }
    locals := [.i64]
    body := emitLoadSlotU64 slot 0 ++ [
      .i32Const 0x1000, .localGet 0, .i64Store 3 0,
      .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn
    ]
  }

  let remCapFn : FuncDef := {
    name := "remaining_window_capacity", sig := { params := [], results := [] }
    locals := List.replicate 6 .i64
    body := List.flatten [
      emitLoadSlotU64 4 0, emitLoadSlotU64 5 1, emitLoadSlotU64 6 2, emitLoadSlotU64 7 3,
      [.call NearHook.blockTimestamp, .i64Const 1000000000, .i64DivU, .localSet 4,
       .localGet 4, .localGet 2, .localGet 0, .i64Add, .i64GeU,
       .ifElse .empty [.i64Const 0, .localSet 3] [],
       .i32Const 0x1000,
       .localGet 1, .localGet 3, .i64GtU,
       .ifElse (.val .i64) [.localGet 1, .localGet 3, .i64Sub] [.i64Const 0],
       .i64Store 3 0,
       .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn]
    ]
  }

  let base := nearImports.length
  let funcs := [setLimitsFn, mintFn, outflowFn, pauseFn, unpauseFn,
                viewSlot "global_supply" 2, viewSlot "is_paused" 1, remCapFn]
  { imports := nearImports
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
    ] }

/-- Build stateful NEAR Chain Signatures (`v1.signer`) MPC Guard WASM module.
    Tracks `admin`, `allowed_chain_id`, `max_tx_amount`, `daily_limit`, `daily_used`, `paused`,
    and `signer_account_id` in NEAR storage, and ONLY dispatches a `promise_batch_action_function_call`
    to `<signer_account_id>.sign(payload)` when the Lean-verified `canSignMpcTx` policy returns `1`. -/
def buildNearMpcGuardModule (pureFns : List FuncDef) (canSignIdx canSignDomainIdx : Nat) : WasmModule :=
  -- Storage slots:
  -- 0: admin (32B keccak256 of predecessor_account_id)
  -- 1: allowed_chain_id (u64, ECDSA domain 0)
  -- 2: max_tx_amount (u64)
  -- 3: daily_limit (u64)
  -- 4: daily_used (u64)
  -- 5: paused (u64)
  -- 6: signer_account_id (UTF-8 bytes, e.g. "v1.signer-prod.testnet")
  -- 7: window_start_sec (u64, auto-rolls every 86400s via block_timestamp / 1e9)
  -- 8: allowed_eddsa_chain_id (u64, EdDSA domain 1, e.g. Solana/Stellar)
  -- 9: allowed_domain_mask (u64, bit 0 = ECDSA, bit 1 = EdDSA; 0 unset defaults to 1 = ECDSA)
  -- 32B key keccak256(payload_json) -> 1u64 (replay guard)

  let configurePolicyFn : FuncDef := {
    name := "configure_policy"
    sig := { params := [], results := [] }
    locals := [.i64, .i64, .i64, .i64] -- 0=lenLocal, 1=inputLen, 2=tmp, 3=signerLen
    body := List.flatten [
      emitRequireAdmin true 0,
      [ .i64Const 0, .call NearHook.input,
        .i64Const 0, .call NearHook.registerLen, .localSet 1,
        .localGet 1, .i64Const 25, .i64LtU, .ifElse .empty emitNearPanic [],
        .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
        .i32Const 0x0000, .i64Load 3 0, .localSet 2 ],
      emitStoreSlotU64 1 2,
      [ .i32Const 0x0000, .i64Load 3 8, .localSet 2 ],
      emitStoreSlotU64 2 2,
      [ .i32Const 0x0000, .i64Load 3 16, .localSet 2 ],
      emitStoreSlotU64 3 2,
      [ .i64Const 0, .localSet 2 ],
      emitStoreSlotU64 5 2,
      [ .localGet 1, .i64Const 24, .i64Sub, .localSet 3,
        .i32Const 0x2000, .i64Const 6, .i64Store 3 0,
        .i64Const 8, .i64Const 0x2000, .localGet 3, .i64Const 0x0018, .i64Const 2,
        .call NearHook.storageWrite, .drop,
        .i32Const 0x1000, .i64Const 1, .i64Store 3 0,
        .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn ]
    ]
  }

  let setPausedFn : FuncDef := {
    name := "set_paused"
    sig := { params := [], results := [] }
    locals := [.i64, .i64]
    body := List.flatten [
      emitRequireAdmin false 0,
      [ .i64Const 0, .call NearHook.input,
        .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
        .i32Const 0x0000, .i64Load 3 0, .localSet 1 ],
      emitStoreSlotU64 5 1,
      [ .i32Const 0x1000, .localGet 1, .i64Store 3 0,
        .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn ]
    ]
  }

  let resetDailyFn : FuncDef := {
    name := "reset_daily_used"
    sig := { params := [], results := [] }
    locals := [.i64, .i64]
    body := List.flatten [
      emitRequireAdmin false 0,
      [ .i64Const 0, .localSet 1 ],
      emitStoreSlotU64 4 1,
      [ .i32Const 0x1000, .i64Const 0, .i64Store 3 0,
        .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn ]
    ]
  }

  let getDailyUsedFn : FuncDef := {
    name := "get_daily_used"
    sig := { params := [], results := [] }
    locals := [.i64]
    body := emitLoadSlotU64 4 0 ++ [
      .i32Const 0x1000, .localGet 0, .i64Store 3 0,
      .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn
    ]
  }

  -- configure_domains(allowed_eddsa_chain_id: u64, allowed_domain_mask: u64)
  let configureDomainsFn : FuncDef := {
    name := "configure_domains"
    sig := { params := [], results := [] }
    locals := [.i64, .i64, .i64]
    body := List.flatten [
      emitRequireAdmin false 0,
      [ .i64Const 0, .call NearHook.input,
        .i64Const 0, .call NearHook.registerLen, .localSet 1,
        .localGet 1, .i64Const 16, .i64LtU, .ifElse .empty emitNearPanic [],
        .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
        .i32Const 0x0000, .i64Load 3 0, .localSet 2 ],
      emitStoreSlotU64 8 2,
      [ .i32Const 0x0000, .i64Load 3 8, .localSet 2 ],
      emitStoreSlotU64 9 2,
      [ .i32Const 0x1000, .i64Const 1, .i64Store 3 0,
        .i64Const 8, .i64Const 0x1000, .call NearHook.valueReturn ]
    ]
  }

  -- request_mpc_domain_signature(dst_chain_id: u64, domain_id: u64, amount: u64, payload_json: [u8; ...])
  let requestMpcDomainFn : FuncDef := {
    name := "request_mpc_domain_signature"
    sig := { params := [], results := [] }
    locals := List.replicate 17 .i64
    -- 0=inputLen, 1=dstChainId, 2=domainId, 3=amount, 4=allowedEcdsa, 5=allowedEddsa,
    -- 6=domainMask, 7=maxTxAmount, 8=dailyLimit, 9=dailyUsed, 10=paused, 11=allowed,
    -- 12=signerLen, 13=promiseId, 14=newDaily, 15=nowSec, 16=windowStart
    body := List.flatten [
      [ .i64Const 0, .call NearHook.input,
        .i64Const 0, .call NearHook.registerLen, .localSet 0,
        .localGet 0, .i64Const 25, .i64LtU, .ifElse .empty emitNearPanic [],
        .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
        .i32Const 0x0000, .i64Load 3 0, .localSet 1,
        .i32Const 0x0000, .i64Load 3 8, .localSet 2,
        .i32Const 0x0000, .i64Load 3 16, .localSet 3,
        -- Replay protection: keccak256(payload_json)
        .localGet 0, .i64Const 24, .i64Sub, .i64Const 0x0018, .i64Const 3, .call NearHook.keccak256,
        .i64Const 3, .i64Const 0x2000, .call NearHook.readRegister,
        .i64Const 32, .i64Const 0x2000, .call NearHook.storageHasKey,
        .i64Const 1, .i64Eq, .ifElse .empty emitNearPanic [] ],
      emitLoadSlotU64 1 4,
      emitLoadSlotU64 8 5,
      emitLoadSlotU64 9 6,
      [ .localGet 6, .i64Eqz, .ifElse .empty [.i64Const 1, .localSet 6] [] ],
      emitLoadSlotU64 2 7,
      emitLoadSlotU64 3 8,
      emitLoadSlotU64 4 9,
      emitLoadSlotU64 5 10,
      emitLoadSlotU64 7 16,
      [ .call NearHook.blockTimestamp, .i64Const 1000000000, .i64DivU, .localSet 15,
        .localGet 16, .i64Eqz,
        .ifElse .empty (emitStoreSlotU64 7 15) [
          .localGet 15, .localGet 16, .i64Const 86400, .i64Add, .i64GeU,
          .ifElse .empty ([.i64Const 0, .localSet 9] ++ emitStoreSlotU64 7 15) []
        ],
        -- Call Lean-verified canSignMpcDomainTx
        .localGet 1, .localGet 4, .localGet 5, .localGet 2, .localGet 6,
        .localGet 3, .localGet 7, .localGet 9, .localGet 8, .localGet 10,
        .call canSignDomainIdx, .localSet 11,
        .localGet 11, .i64Eqz, .ifElse .empty emitNearPanic [],
        -- Approved: record payload hash & update daily_used
        .i64Const 3, .i64Const 0x2000, .call NearHook.readRegister,
        .i32Const 0x2100, .i64Const 1, .i64Store 3 0,
        .i64Const 32, .i64Const 0x2000, .i64Const 8, .i64Const 0x2100, .i64Const 2,
        .call NearHook.storageWrite, .drop,
        .localGet 9, .localGet 3, .i64Add, .localSet 14 ],
      emitStoreSlotU64 4 14,
      [ .i32Const 0x2000, .i64Const 6, .i64Store 3 0,
        .i64Const 8, .i64Const 0x2000, .i64Const 1, .call NearHook.storageRead,
        .i64Eqz, .ifElse .empty emitNearPanic [],
        .i64Const 1, .call NearHook.registerLen, .localSet 12,
        .i64Const 1, .i64Const 0x2420, .call NearHook.readRegister,
        .i32Const 0x2400, .i32Const 0x6e676973, .i32Store 2 0,
        .i32Const 0x2410, .i64Const 1, .i64Store 3 0,
        .i32Const 0x2418, .i64Const 0, .i64Store 3 0,
        .localGet 12, .i64Const 0x2420, .call NearHook.promiseBatchCreate, .localSet 13,
        .localGet 13,
        .i64Const 4, .i64Const 0x2400,
        .localGet 0, .i64Const 24, .i64Sub, .i64Const 0x0018,
        .i64Const 0x2410, .i64Const 150000000000000,
        .call NearHook.promiseBatchActionFunctionCall,
        .localGet 13, .call NearHook.promiseReturn ]
    ]
  }

  -- request_mpc_signature(dst_chain_id: u64, amount: u64, payload_json: [u8; ...])
  let requestMpcFn : FuncDef := {
    name := "request_mpc_signature"
    sig := { params := [], results := [] }
    locals := List.replicate 14 .i64
    -- 0=inputLen, 1=dstChainId, 2=amount, 3=allowedChainId, 4=maxTxAmount,
    -- 5=dailyLimit, 6=dailyUsed, 7=paused, 8=allowed, 9=signerLen, 10=promiseId,
    -- 11=newDaily, 12=nowSec, 13=windowStart
    body := List.flatten [
      [ .i64Const 0, .call NearHook.input,
        .i64Const 0, .call NearHook.registerLen, .localSet 0,
        .localGet 0, .i64Const 17, .i64LtU, .ifElse .empty emitNearPanic [],
        .i64Const 0, .i64Const 0x0000, .call NearHook.readRegister,
        .i32Const 0x0000, .i64Load 3 0, .localSet 1,
        .i32Const 0x0000, .i64Load 3 8, .localSet 2,
        -- Replay protection: keccak256(payload_json) -> reject if already seen
        .localGet 0, .i64Const 16, .i64Sub, .i64Const 0x0010, .i64Const 3, .call NearHook.keccak256,
        .i64Const 3, .i64Const 0x2000, .call NearHook.readRegister,
        .i64Const 32, .i64Const 0x2000, .call NearHook.storageHasKey,
        .i64Const 1, .i64Eq, .ifElse .empty emitNearPanic [] ],
      emitLoadSlotU64 1 3,
      emitLoadSlotU64 2 4,
      emitLoadSlotU64 3 5,
      emitLoadSlotU64 4 6,
      emitLoadSlotU64 5 7,
      emitLoadSlotU64 7 13,
      -- Auto-rolling 24h (86400s) window via NEAR block_timestamp (ns -> s)
      [ .call NearHook.blockTimestamp, .i64Const 1000000000, .i64DivU, .localSet 12,
        .localGet 13, .i64Eqz,
        .ifElse .empty (
          emitStoreSlotU64 7 12
        ) [
          .localGet 12, .localGet 13, .i64Const 86400, .i64Add, .i64GeU,
          .ifElse .empty ([.i64Const 0, .localSet 6] ++ emitStoreSlotU64 7 12) []
        ],
        -- Call Lean-verified canSignMpcTx(dstChainId, allowedChainId, amount, maxTxAmount, dailyUsed, dailyLimit, paused)
        .localGet 1, .localGet 3, .localGet 2, .localGet 4,
        .localGet 6, .localGet 5, .localGet 7,
        .call canSignIdx, .localSet 8,
        .localGet 8, .i64Eqz, .ifElse .empty emitNearPanic [],
        -- Approved: record payload hash in storage (replay guard) & update daily_used
        .i64Const 3, .i64Const 0x2000, .call NearHook.readRegister,
        .i32Const 0x2100, .i64Const 1, .i64Store 3 0,
        .i64Const 32, .i64Const 0x2000, .i64Const 8, .i64Const 0x2100, .i64Const 2,
        .call NearHook.storageWrite, .drop,
        .localGet 6, .localGet 2, .i64Add, .localSet 11 ],
      emitStoreSlotU64 4 11,
      -- Load signer_account_id from slot 6 into 0x2420
      [ .i32Const 0x2000, .i64Const 6, .i64Store 3 0,
        .i64Const 8, .i64Const 0x2000, .i64Const 1, .call NearHook.storageRead,
        .i64Eqz, .ifElse .empty emitNearPanic [],
        .i64Const 1, .call NearHook.registerLen, .localSet 9,
        .i64Const 1, .i64Const 0x2420, .call NearHook.readRegister,
        -- Write method name "sign" (0x6e676973 LE) at 0x2400
        .i32Const 0x2400, .i32Const 0x6e676973, .i32Store 2 0,
        -- Write 1 yoctoNEAR u128 deposit at 0x2410
        .i32Const 0x2410, .i64Const 1, .i64Store 3 0,
        .i32Const 0x2418, .i64Const 0, .i64Store 3 0,
        -- Dispatch promise_batch_create(signer_account_id) -> sign(payload_json) with 150 Tgas
        .localGet 9, .i64Const 0x2420, .call NearHook.promiseBatchCreate, .localSet 10,
        .localGet 10,
        .i64Const 4, .i64Const 0x2400,
        .localGet 0, .i64Const 16, .i64Sub, .i64Const 0x0010,
        .i64Const 0x2410, .i64Const 150000000000000,
        .call NearHook.promiseBatchActionFunctionCall,
        .localGet 10, .call NearHook.promiseReturn ]
    ]
  }

  let wrapBase := nearCpiImports.length + pureFns.length
  let wrappers := [configurePolicyFn, setPausedFn, resetDailyFn, getDailyUsedFn, requestMpcFn,
                  configureDomainsFn, requestMpcDomainFn]
  { imports := nearCpiImports
    funcs := pureFns ++ wrappers
    memoryPages := 1
    exports := [
      { name := "configure_policy", desc := .func wrapBase },
      { name := "set_paused", desc := .func (wrapBase + 1) },
      { name := "reset_daily_used", desc := .func (wrapBase + 2) },
      { name := "get_daily_used", desc := .func (wrapBase + 3) },
      { name := "request_mpc_signature", desc := .func (wrapBase + 4) },
      { name := "configure_domains", desc := .func (wrapBase + 5) },
      { name := "request_mpc_domain_signature", desc := .func (wrapBase + 6) },
      { name := "memory", desc := .memory 0 }
    ] }

end Helium.Target.Near
