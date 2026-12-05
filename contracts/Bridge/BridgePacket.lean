import Helium.IR.WasmIR
import Helium.Stylus.VmHooks

namespace Contracts.Bridge

open Helium.IR
open Helium.Stylus

/-- Canonical cross-chain bridge packet shared across Arbitrum Stylus, NEAR, and Stellar Soroban. -/
structure BridgePacket where
  srcChain : UInt64
  dstChain : UInt64
  nonce : UInt64
  amount : UInt64
  deriving BEq, DecidableEq, Repr

/-- Encode a `BridgePacket` into 4 canonical 64-bit words (32 bytes). -/
def encodePacket (p : BridgePacket) : List UInt64 :=
  [p.srcChain, p.dstChain, p.nonce, p.amount]

/-- Decode 4 canonical 64-bit words back into a `BridgePacket`. -/
def decodePacket : List UInt64 → Option BridgePacket
  | [src, dst, nonce, amt] => some { srcChain := src, dstChain := dst, nonce := nonce, amount := amt }
  | _ => none

/-- Zero-`sorry` round-trip proof: encoding and decoding never loses or mutates packet fields. -/
theorem decode_encode_packet (p : BridgePacket) :
    decodePacket (encodePacket p) = some p := by
  cases p
  rfl

/-- Minimal Stylus Cross-Contract Call (CPI) Router using `stylusCpiImports` (`call_contract` + `read_return_data`).
    Calldata format: `[20-byte target contract address][forwarded calldata...]`.
    Forwards the call via `vm_hooks.call_contract`, copies return data via `read_return_data`, and writes it out. -/
def buildStylusCpiRouterModule : WasmModule :=
  -- params: 0=argsLen(i32); locals: 1=status(i32), 2=retLen(i32)
  let zeroValPtr : UInt32 := MemMap.valuePtr.toUInt32
  let retLenPtr  : UInt32 := MemMap.scratchBase.toUInt32
  let entry : FuncDef := {
    name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i32]
    body := [
      .localGet 0, .i32Const 20, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs,
      -- Zero 32-byte value buffer at zeroValPtr
      .i32Const zeroValPtr, .i64Const 0, .i64Store 3 0,
      .i32Const zeroValPtr, .i64Const 0, .i64Store 3 8,
      .i32Const zeroValPtr, .i64Const 0, .i64Store 3 16,
      .i32Const zeroValPtr, .i64Const 0, .i64Store 3 24,
      -- call_contract(target=0x0000, calldata=0x0014, len=argsLen-20, value=zeroValPtr, gas=u64::MAX, retLenPtr)
      .i32Const MemMap.calldataBase.toUInt32,
      .i32Const (MemMap.calldataBase + 20).toUInt32,
      .localGet 0, .i32Const 20, .i32Sub,
      .i32Const zeroValPtr,
      .i64Const 0xFFFFFFFFFFFFFFFF,
      .i32Const retLenPtr,
      .call HookIdx.callContract,
      .localSet 1,
      .localGet 1, .i32Const 0, .i32Ne, .ifElse .empty [.localGet 1, .ret] [],
      -- Read return data length and copy return bytes to returnBase
      .i32Const retLenPtr, .i32Load 2 0, .localSet 2,
      .i32Const MemMap.returnBase.toUInt32, .i32Const 0, .localGet 2,
      .call HookIdx.readReturnData, .drop,
      .i32Const MemMap.returnBase.toUInt32, .localGet 2, .call HookIdx.writeResult,
      .i32Const 0
    ]
  }
  { imports := stylusCpiImports
    funcs := [entry]
    memoryPages := 1
    exports := [
      { name := "user_entrypoint", desc := .func stylusCpiImports.length },
      { name := "memory", desc := .memory 0 }
    ] }

end Contracts.Bridge
