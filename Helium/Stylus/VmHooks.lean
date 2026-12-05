import Helium.IR.WasmIR

namespace Helium.Stylus

open Helium.IR

/-- Standard Arbitrum Stylus `vm_hooks` imports.
    Indices are assigned in list order starting at 0. -/
def standardImports : List ImportFunc := [
  { modName := "vm_hooks", fieldName := "read_args",
    sig := { params := [.i32], results := [] } },              -- 0
  { modName := "vm_hooks", fieldName := "write_result",
    sig := { params := [.i32, .i32], results := [] } },        -- 1
  { modName := "vm_hooks", fieldName := "storage_load_bytes32",
    sig := { params := [.i32, .i32], results := [] } },        -- 2
  { modName := "vm_hooks", fieldName := "storage_cache_bytes32",
    sig := { params := [.i32, .i32], results := [] } },        -- 3
  { modName := "vm_hooks", fieldName := "storage_flush_cache",
    sig := { params := [.i32], results := [] } },              -- 4
  { modName := "vm_hooks", fieldName := "msg_sender",
    sig := { params := [.i32], results := [] } },              -- 5
  { modName := "vm_hooks", fieldName := "msg_value",
    sig := { params := [.i32], results := [] } },              -- 6
  { modName := "vm_hooks", fieldName := "block_timestamp",
    sig := { params := [], results := [.i64] } },              -- 7
  { modName := "vm_hooks", fieldName := "native_keccak256",
    sig := { params := [.i32, .i32, .i32], results := [] } },  -- 8
  { modName := "vm_hooks", fieldName := "emit_log",
    sig := { params := [.i32, .i32, .i32], results := [] } }   -- 9
]

namespace HookIdx
def readArgs : Nat := 0
def writeResult : Nat := 1
def storageLoadBytes32 : Nat := 2
def storageCacheBytes32 : Nat := 3
def storageFlushCache : Nat := 4
def msgSender : Nat := 5
def msgValue : Nat := 6
def blockTimestamp : Nat := 7
def nativeKeccak256 : Nat := 8
def emitLog : Nat := 9
-- Extended CPI hooks (available when importing `stylusCpiImports`)
def callContract : Nat := 10
def readReturnData : Nat := 11
end HookIdx

/-- Extended Arbitrum Stylus `vm_hooks` including Cross-Contract Calls (CPI). -/
def stylusCpiImports : List ImportFunc := standardImports ++ [
  { modName := "vm_hooks", fieldName := "call_contract",
    sig := { params := [.i32, .i32, .i32, .i32, .i64, .i32], results := [.i32] } }, -- 10
  { modName := "vm_hooks", fieldName := "read_return_data",
    sig := { params := [.i32, .i32, .i32], results := [.i32] } }                     -- 11
]

/-- Emit a Stylus cross-contract call (`call_contract`) leaving the status `i32` (0 = ok) on stack. -/
def emitCallContract (contractPtr calldataPtr calldataLen valuePtr : UInt32)
    (gas : UInt64) (returnLenPtr : UInt32) : List Instr := [
  .i32Const contractPtr,
  .i32Const calldataPtr,
  .i32Const calldataLen,
  .i32Const valuePtr,
  .i64Const gas,
  .i32Const returnLenPtr,
  .call HookIdx.callContract
]

-- Static 1-page (64 KB) linear memory map for heap-free Stylus contracts.
namespace MemMap
def calldataBase : Nat := 0x0000    -- 4 KB input buffer
def returnBase   : Nat := 0x1000    -- 4 KB output buffer
def slotKeyPtr   : Nat := 0x2000    -- 32-byte storage key scratch
def slotValPtr   : Nat := 0x2020    -- 32-byte storage value scratch
def senderPtr    : Nat := 0x2040    -- 20-byte msg_sender scratch (padded to 32)
def valuePtr     : Nat := 0x2060    -- 32-byte msg_value scratch
def keccakInPtr  : Nat := 0x2080    -- 128-byte keccak input scratch
def keccakOutPtr : Nat := 0x2100    -- 32-byte keccak output scratch
def scratchBase  : Nat := 0x2200    -- Static frame / array scratch
end MemMap

end Helium.Stylus
