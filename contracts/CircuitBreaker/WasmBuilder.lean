import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi

namespace Contracts.CircuitBreaker

open Helium.IR
open Helium.Stylus

/-- Helper: emit instructions to load a `UInt64` from storage slot `slotIdx` (0..7) into `dstLocal`. -/
private def emitLoadSlotU64 (slotIdx : Nat) (dstLocal : Nat) : List Instr := [
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const slotIdx.toUInt32, .i32Store8 0 31,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
  .call HookIdx.storageLoadBytes32
] ++ emitLoadBeU64 MemMap.slotValPtr 24 ++ [.localSet dstLocal]

/-- Helper: emit instructions to store `srcLocal` (`i64`) into storage slot `slotIdx` (0..7) via `tmpLocal`. -/
private def emitStoreSlotU64 (slotIdx : Nat) (srcLocal tmpLocal : Nat) : List Instr := [
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
  .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const slotIdx.toUInt32, .i32Store8 0 31
] ++ emitStoreBeU256FromI64 MemMap.slotValPtr tmpLocal [.localGet srcLocal] ++ [
  .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
  .call HookIdx.storageCacheBytes32
]

/-- Helper: compute `keccak256(nonce_32bytes || slot_8)` into `slotKeyPtr` and load value into `slotValPtr`.
    `nonce` is read from `calldataBase + 4` (32 bytes). -/
private def emitCheckNonceUnused : List Instr :=
  -- Copy 32 bytes from calldataBase+4 -> keccakInPtr (4x i64 load/store)
  ([0, 8, 16, 24].flatMap fun off => [
    .i32Const MemMap.keccakInPtr.toUInt32,
    .i32Const (MemMap.calldataBase + 4).toUInt32,
    .i64Load 3 off,
    .i64Store 3 off
  ]) ++
  -- Zero bytes 32..63 at keccakInPtr and set byte 63 = 8 (mapping slot 8)
  [
    .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 32,
    .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 40,
    .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 48,
    .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 56,
    .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 8, .i32Store8 0 63,
    .i32Const MemMap.keccakInPtr.toUInt32,
    .i32Const 64,
    .i32Const MemMap.slotKeyPtr.toUInt32,
    .call HookIdx.nativeKeccak256,
    .i32Const MemMap.slotKeyPtr.toUInt32,
    .i32Const MemMap.slotValPtr.toUInt32,
    .call HookIdx.storageLoadBytes32
  ] ++ emitLoadBeU64 MemMap.slotValPtr 24 ++ [
    -- If != 0, revert (replay!)
    .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []
  ]

/-- Mark the nonce (whose keccak key is still in `slotKeyPtr`) as used (`= 1`). -/
private def emitMarkNonceUsed (tmpLocal : Nat) : List Instr :=
  emitStoreBeU256FromI64 MemMap.slotValPtr tmpLocal [.i64Const 1] ++ [
    .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
    .call HookIdx.storageCacheBytes32
  ]

/-- Check `msg_sender() == admin` (slot 0, bytes 12..32). If slot 0 is all zero,
    `setLimits` can initialize `admin = msg_sender()`. -/
private def emitRequireAdmin (allowInit : Bool) (tmpLocal : Nat) : List Instr :=
  let loadAdminSlot : List Instr := [
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
    .call HookIdx.storageLoadBytes32,
    -- Zero senderPtr (32 bytes) then call msg_sender(senderPtr + 12)
    .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 0,
    .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 8,
    .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 16,
    .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 24,
    .i32Const (MemMap.senderPtr + 12).toUInt32,
    .call HookIdx.msgSender
  ]
  -- Compare 32 bytes (4x i64) between slotValPtr and senderPtr
  let isEqual : List Instr :=
    ([0, 8, 16, 24].foldl (fun acc off =>
      let cmp := [
        .i32Const MemMap.slotValPtr.toUInt32, .i64Load 3 off,
        .i32Const MemMap.senderPtr.toUInt32, .i64Load 3 off,
        .i64Eq
      ]
      if acc.isEmpty then cmp else acc ++ cmp ++ [.i32And]
    ) [])
  let isZeroAdmin : List Instr :=
    ([0, 8, 16, 24].foldl (fun acc off =>
      let z := [.i32Const MemMap.slotValPtr.toUInt32, .i64Load 3 off, .i64Eqz]
      if acc.isEmpty then z else acc ++ z ++ [.i32And]
    ) [])
  let storeSenderAsAdmin : List Instr :=
    ([0, 8, 16, 24].flatMap fun off => [
      .i32Const MemMap.slotValPtr.toUInt32,
      .i32Const MemMap.senderPtr.toUInt32, .i64Load 3 off,
      .i64Store 3 off
    ]) ++ [
      .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
      .call HookIdx.storageCacheBytes32
    ]
  let _ := tmpLocal
  loadAdminSlot ++
  if allowInit then
    isZeroAdmin ++ [.ifElse .empty storeSenderAsAdmin (isEqual ++ [.i32Eqz, .ifElse .empty [.i32Const 1, .ret] []])]
  else
    isEqual ++ [.i32Eqz, .ifElse .empty [.i32Const 1, .ret] []]

private def requireNotPaused : List Instr :=
  emitLoadSlotU64 1 2 ++ [.localGet 2, .i64Const 0, .i64Ne, .ifElse .empty [.i32Const 1, .ret] []]

private def returnU64 (valInstrs : List Instr) : List Instr :=
  emitStoreBeU256FromI64 MemMap.returnBase 11 valInstrs ++ [
    .i32Const MemMap.returnBase.toUInt32, .i32Const 32,
    .call HookIdx.writeResult,
    .i32Const 0, .ret
  ]

private def handleMint : List Instr :=
  List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    requireNotPaused,
    emitCheckNonceUnused,
    emitLoadBeU64 (MemMap.calldataBase + 36) 24,
    [.localSet 9],
    emitLoadSlotU64 2 3,
    emitLoadSlotU64 3 4,
    [
      .localGet 3, .localGet 9, .i64Add, .localTee 11,
      .localGet 3, .i64LtU,
      .ifElse .empty [.i32Const 1, .ret] [],
      .localGet 11, .localGet 4, .i64GtU,
      .ifElse .empty [.i32Const 1, .ret] []
    ],
    emitStoreSlotU64 2 11 10,
    [
      .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 64, .i32Const MemMap.slotKeyPtr.toUInt32,
      .call HookIdx.nativeKeccak256
    ],
    emitMarkNonceUsed 10,
    [.i32Const 1, .call HookIdx.storageFlushCache, .i32Const 0, .ret]
  ]

private def handleOutflow : List Instr :=
  List.flatten [
    [.localGet 0, .i32Const 68, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    requireNotPaused,
    emitCheckNonceUnused,
    emitLoadBeU64 (MemMap.calldataBase + 36) 24,
    [.localSet 9],
    emitLoadSlotU64 2 3,
    [.localGet 9, .localGet 3, .i64GtU, .ifElse .empty [.i32Const 1, .ret] []],
    emitLoadSlotU64 4 5,
    emitLoadSlotU64 5 6,
    emitLoadSlotU64 6 7,
    emitLoadSlotU64 7 8,
    [.call HookIdx.blockTimestamp, .localSet 10],
    [
      .localGet 10, .localGet 7, .localGet 5, .i64Add, .i64GeU,
      .ifElse .empty [.localGet 10, .localSet 7, .i64Const 0, .localSet 8] [],
      .localGet 8, .localGet 9, .i64Add, .localTee 11,
      .localGet 8, .i64LtU,
      .ifElse .empty [.i32Const 1, .ret] [],
      .localGet 11, .localGet 6, .i64GtU,
      .ifElse .empty [.i32Const 1, .ret] [],
      .localGet 3, .localGet 9, .i64Sub, .localSet 3
    ],
    emitStoreSlotU64 2 3 9,
    emitStoreSlotU64 6 7 9,
    emitStoreSlotU64 7 11 9,
    [
      .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 64, .i32Const MemMap.slotKeyPtr.toUInt32,
      .call HookIdx.nativeKeccak256
    ],
    emitMarkNonceUsed 9,
    [.i32Const 1, .call HookIdx.storageFlushCache, .i32Const 0, .ret]
  ]

private def handlePause : List Instr :=
  List.flatten [
    emitRequireAdmin false 11,
    [.i64Const 1, .localSet 2],
    emitStoreSlotU64 1 2 11,
    [.i32Const 1, .call HookIdx.storageFlushCache, .i32Const 0, .ret]
  ]

private def handleUnpause : List Instr :=
  List.flatten [
    emitRequireAdmin false 11,
    [.i64Const 0, .localSet 2],
    emitStoreSlotU64 1 2 11,
    [.i32Const 1, .call HookIdx.storageFlushCache, .i32Const 0, .ret]
  ]

private def handleSetLimits : List Instr :=
  List.flatten [
    [.localGet 0, .i32Const 100, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []],
    emitRequireAdmin true 11,
    emitLoadBeU64 (MemMap.calldataBase + 4) 24, [.localSet 4],
    emitLoadBeU64 (MemMap.calldataBase + 36) 24, [.localSet 6],
    emitLoadBeU64 (MemMap.calldataBase + 68) 24, [.localSet 5],
    emitLoadSlotU64 2 3,
    emitLoadSlotU64 7 8,
    [
      .localGet 4, .localGet 3, .i64LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .localGet 6, .localGet 8, .i64LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .localGet 5, .i64Eqz, .ifElse .empty [.i32Const 1, .ret] []
    ],
    emitStoreSlotU64 3 4 11,
    emitStoreSlotU64 5 6 11,
    emitStoreSlotU64 4 5 11,
    [.i32Const 1, .call HookIdx.storageFlushCache, .i32Const 0, .ret]
  ]

private def handleGlobalSupply : List Instr :=
  emitLoadSlotU64 2 3 ++ returnU64 [.localGet 3]

private def handleIsPaused : List Instr :=
  emitLoadSlotU64 1 2 ++ returnU64 [.localGet 2]

private def handleRemainingCap : List Instr :=
  List.flatten [
    emitLoadSlotU64 4 5,
    emitLoadSlotU64 5 6,
    emitLoadSlotU64 6 7,
    emitLoadSlotU64 7 8,
    [.call HookIdx.blockTimestamp, .localSet 10],
    [
      .localGet 10, .localGet 7, .localGet 5, .i64Add, .i64GeU,
      .ifElse .empty [.i64Const 0, .localSet 8] []
    ],
    returnU64 [
      .localGet 6, .localGet 8, .i64GtU,
      .ifElse (.val .i64) [.localGet 6, .localGet 8, .i64Sub] [.i64Const 0]
    ]
  ]

/-- Build `user_entrypoint(argsLen: i32) -> i32` for `CircuitBreaker`. -/
def buildCircuitBreakerEntrypoint : FuncDef :=
  let body : List Instr := List.flatten [
    [
      .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs
    ],
    emitLoadSelector,
    [
      .localSet 1,
      .localGet 1, .i32Const 0x1a2b3c4d, .i32Eq, .ifElse .empty handleMint [],
      .localGet 1, .i32Const 0x2b3c4d5e, .i32Eq, .ifElse .empty handleOutflow [],
      .localGet 1, .i32Const 0x3c4d5e6f, .i32Eq, .ifElse .empty handlePause [],
      .localGet 1, .i32Const 0x3f4ba83a, .i32Eq, .ifElse .empty handleUnpause [],
      .localGet 1, .i32Const 0x4d5e6f70, .i32Eq, .ifElse .empty handleSetLimits [],
      .localGet 1, .i32Const 0x5e6f7081, .i32Eq, .ifElse .empty handleGlobalSupply [],
      .localGet 1, .i32Const 0xb187bd26, .i32Eq, .ifElse .empty handleIsPaused [],
      .localGet 1, .i32Const 0x6f708192, .i32Eq, .ifElse .empty handleRemainingCap [],
      .i32Const 1
    ]
  ]

  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64, .i64, .i64, .i64, .i64, .i64, .i64, .i64, .i64, .i64]
    body := body }

end Contracts.CircuitBreaker
