import Helium.IR.WasmIR
import Helium.Stylus.VmHooks

namespace Helium.Stylus

open Helium.IR

/-- Solidity ABI types supported by Helium contracts. -/
inductive AbiType where
  | uint256
  | uint64
  | uint32
  | bool
  | address
  | bytes32
  deriving BEq, Repr, Inhabited

def AbiType.solName : AbiType → String
  | .uint256 => "uint256"
  | .uint64  => "uint64"
  | .uint32  => "uint32"
  | .bool    => "bool"
  | .address => "address"
  | .bytes32 => "bytes32"

/-- A contract method signature for ABI dispatch and `.sol` interface generation. -/
structure AbiMethod where
  name : String
  selector : UInt32   -- 4-byte Solidity function selector (big-endian)
  params : List (String × AbiType)
  returns : List AbiType
  isView : Bool := false
  deriving Repr, Inhabited

/-- Generate a standard Solidity interface (`.sol`) from a list of `AbiMethod`s. -/
def generateSolInterface (ifaceName : String) (methods : List AbiMethod) : String :=
  let header := "// SPDX-License-Identifier: MIT\npragma solidity ^0.8.20;\n\ninterface " ++ ifaceName ++ " {\n"
  let body := methods.foldl (fun acc m =>
    let ps := String.intercalate ", " (m.params.map fun (pn, pt) => pt.solName ++ " " ++ pn)
    let mutAttr := if m.isView then " external view" else " external"
    let retAttr :=
      if m.returns.isEmpty then ""
      else " returns (" ++ String.intercalate ", " (m.returns.map AbiType.solName) ++ ")"
    acc ++ "    function " ++ m.name ++ "(" ++ ps ++ ")" ++ mutAttr ++ retAttr ++ ";\n"
  ) ""
  header ++ body ++ "}\n"

/-- Emit WASM instructions to load a big-endian 64-bit integer from `addr`
    (last 8 bytes of a 32-byte ABI word at `wordPtr`, i.e., `wordPtr + 24`).
    Leaves `i64` on the WASM stack. -/
def emitLoadBeU64 (wordPtr : Nat) (extraOffset : Nat := 0) : List Instr :=
  let base := wordPtr + extraOffset
  -- Load 8 bytes big-endian: sum_{i=0..7} (mem[base+i] << (56 - 8*i))
  [0, 1, 2, 3, 4, 5, 6, 7].foldl (fun acc i =>
    let byteLoad := [
      .i32Const base.toUInt32,
      .i32Load8U 0 i,
      .i64ExtendI32U,
      .i64Const ((7 - i) * 8).toUInt64,
      .i64Shl
    ]
    if acc.isEmpty then byteLoad else acc ++ byteLoad ++ [.i64Or]
  ) []

/-- Emit WASM instructions to store an `i64` (evaluated by `valInstrs`, using `tmpLocal` of type `i64`)
    as big-endian 8 bytes at `addr + 24`, zeroing bytes `0..23` of the 32-byte ABI word. -/
def emitStoreBeU256FromI64 (wordPtr : Nat) (tmpLocal : Nat) (valInstrs : List Instr) : List Instr :=
  let zeroPrefix := [0, 8, 16].flatMap fun off =>
    [.i32Const wordPtr.toUInt32, .i64Const 0, .i64Store 3 off]
  let storeBytes := [0, 1, 2, 3, 4, 5, 6, 7].flatMap fun i =>
    [ .i32Const wordPtr.toUInt32,
      .localGet tmpLocal,
      .i64Const ((7 - i) * 8).toUInt64,
      .i64ShrU,
      .i64Const 0xFF,
      .i64And,
      .i32WrapI64,
      .i32Store8 0 (24 + i) ]
  valInstrs ++ [.localSet tmpLocal] ++ zeroPrefix ++ storeBytes

/-- Emit WASM instructions to load a 4-limb little-endian `UInt256` (`w0, w1, w2, w3`)
    from a 32-byte big-endian ABI word at `wordPtr` into locals `[baseLocal..baseLocal+3]`. -/
def emitLoadBeU256Limbs (wordPtr : Nat) (baseLocal : Nat) : List Instr :=
  -- Big-endian word: bytes 24..32 -> w0, 16..24 -> w1, 8..16 -> w2, 0..8 -> w3
  (emitLoadBeU64 wordPtr 24 ++ [.localSet baseLocal])
  ++ (emitLoadBeU64 wordPtr 16 ++ [.localSet (baseLocal + 1)])
  ++ (emitLoadBeU64 wordPtr 8  ++ [.localSet (baseLocal + 2)])
  ++ (emitLoadBeU64 wordPtr 0  ++ [.localSet (baseLocal + 3)])

/-- Emit WASM instructions to store a 4-limb `UInt256` from locals `[baseLocal..baseLocal+3]`
    into a 32-byte big-endian ABI word at `wordPtr`. -/
def emitStoreBeU256Limbs (wordPtr : Nat) (baseLocal : Nat) : List Instr :=
  let storeLimb (limbLocal : Nat) (wordOffset : Nat) : List Instr :=
    [0, 1, 2, 3, 4, 5, 6, 7].flatMap fun i => [
      .i32Const wordPtr.toUInt32,
      .localGet limbLocal,
      .i64Const ((7 - i) * 8).toUInt64,
      .i64ShrU,
      .i64Const 0xFF,
      .i64And,
      .i32WrapI64,
      .i32Store8 0 (wordOffset + i)
    ]
  storeLimb baseLocal 24
  ++ storeLimb (baseLocal + 1) 16
  ++ storeLimb (baseLocal + 2) 8
  ++ storeLimb (baseLocal + 3) 0

/-- Emit WASM instructions to load a 4-byte big-endian selector from `calldataBase`.
    Leaves `i32` on the WASM stack. -/
def emitLoadSelector : List Instr :=
  [0, 1, 2, 3].foldl (fun acc i =>
    let b := [
      .i32Const MemMap.calldataBase.toUInt32,
      .i32Load8U 0 i,
      .i32Const ((3 - i) * 8).toUInt32,
      .i32Shl
    ]
    if acc.isEmpty then b else acc ++ b ++ [.i32Or]
  ) []

end Helium.Stylus
