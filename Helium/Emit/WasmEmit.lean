import Helium.IR.WasmIR
import Helium.Emit.Leb128

namespace Helium.Emit

open Helium.IR

private def encodeValType : ValType → UInt8
  | .i32 => 0x7F
  | .i64 => 0x7E

private def encodeBlockType : BlockType → UInt8
  | .empty => 0x40
  | .val .i32 => 0x7F
  | .val .i64 => 0x7E

private def encodeVec (items : List ByteArray) : ByteArray :=
  encodeNat items.length ++ items.foldl (· ++ ·) ByteArray.empty

private def encodeSection (secId : UInt8) (payload : ByteArray) : ByteArray :=
  if payload.isEmpty then ByteArray.empty
  else ByteArray.mk #[secId] ++ encodeNat payload.size ++ payload

private def encodeFuncType (ft : FuncType) : ByteArray :=
  let ps := encodeVec (ft.params.map fun t => ByteArray.mk #[encodeValType t])
  let rs := encodeVec (ft.results.map fun t => ByteArray.mk #[encodeValType t])
  ByteArray.mk #[0x60] ++ ps ++ rs

/-- Deduplicate function signatures and return `(uniqueTypes, typeIndexFor)`. -/
private def collectTypes (m : WasmModule) : List FuncType × (FuncType → Nat) := Id.run do
  let allSigs := m.imports.map (·.sig) ++ m.funcs.map (·.sig)
  let mut uniq : List FuncType := []
  for s in allSigs do
    if !(uniq.any (· == s)) then
      uniq := uniq ++ [s]
  let idxOf := fun (target : FuncType) =>
    match uniq.findIdx? (· == target) with
    | some i => i
    | none => 0
  return (uniq, idxOf)

private partial def encodeInstr : Instr → ByteArray
  | .unreachable => ByteArray.mk #[0x00]
  | .nop => ByteArray.mk #[0x01]
  | .block bt body =>
    ByteArray.mk #[0x02, encodeBlockType bt] ++ encodeInstrs body ++ ByteArray.mk #[0x0B]
  | .loop bt body =>
    ByteArray.mk #[0x03, encodeBlockType bt] ++ encodeInstrs body ++ ByteArray.mk #[0x0B]
  | .ifElse bt thenBody elseBody =>
    let head := ByteArray.mk #[0x04, encodeBlockType bt] ++ encodeInstrs thenBody
    if elseBody.isEmpty then
      head ++ ByteArray.mk #[0x0B]
    else
      head ++ ByteArray.mk #[0x05] ++ encodeInstrs elseBody ++ ByteArray.mk #[0x0B]
  | .br d => ByteArray.mk #[0x0C] ++ encodeNat d
  | .brIf d => ByteArray.mk #[0x0D] ++ encodeNat d
  | .ret => ByteArray.mk #[0x0F]
  | .call idx => ByteArray.mk #[0x10] ++ encodeNat idx
  | .drop => ByteArray.mk #[0x1A]
  | .select => ByteArray.mk #[0x1B]
  | .localGet idx => ByteArray.mk #[0x20] ++ encodeNat idx
  | .localSet idx => ByteArray.mk #[0x21] ++ encodeNat idx
  | .localTee idx => ByteArray.mk #[0x22] ++ encodeNat idx
  | .i32Load align off => ByteArray.mk #[0x28] ++ encodeNat align ++ encodeNat off
  | .i64Load align off => ByteArray.mk #[0x29] ++ encodeNat align ++ encodeNat off
  | .i32Load8U align off => ByteArray.mk #[0x2D] ++ encodeNat align ++ encodeNat off
  | .i32Store align off => ByteArray.mk #[0x36] ++ encodeNat align ++ encodeNat off
  | .i64Store align off => ByteArray.mk #[0x37] ++ encodeNat align ++ encodeNat off
  | .i32Store8 align off => ByteArray.mk #[0x3A] ++ encodeNat align ++ encodeNat off
  | .i32Const v => ByteArray.mk #[0x41] ++ encodeI32Bits v
  | .i64Const v => ByteArray.mk #[0x42] ++ encodeI64Bits v
  | .i32Eqz => ByteArray.mk #[0x45]
  | .i32Eq => ByteArray.mk #[0x46]
  | .i32Ne => ByteArray.mk #[0x47]
  | .i32LtS => ByteArray.mk #[0x48]
  | .i32LtU => ByteArray.mk #[0x49]
  | .i32GtS => ByteArray.mk #[0x4A]
  | .i32GtU => ByteArray.mk #[0x4B]
  | .i32LeU => ByteArray.mk #[0x4D]
  | .i32GeU => ByteArray.mk #[0x4F]
  | .i64Eqz => ByteArray.mk #[0x50]
  | .i64Eq => ByteArray.mk #[0x51]
  | .i64Ne => ByteArray.mk #[0x52]
  | .i64LtU => ByteArray.mk #[0x54]
  | .i64GtU => ByteArray.mk #[0x56]
  | .i64LeU => ByteArray.mk #[0x58]
  | .i64GeU => ByteArray.mk #[0x5A]
  | .i32Add => ByteArray.mk #[0x6A]
  | .i32Sub => ByteArray.mk #[0x6B]
  | .i32Mul => ByteArray.mk #[0x6C]
  | .i32DivU => ByteArray.mk #[0x6E]
  | .i32RemU => ByteArray.mk #[0x70]
  | .i32And => ByteArray.mk #[0x71]
  | .i32Or => ByteArray.mk #[0x72]
  | .i32Xor => ByteArray.mk #[0x73]
  | .i32Shl => ByteArray.mk #[0x74]
  | .i32ShrU => ByteArray.mk #[0x76]
  | .i64Add => ByteArray.mk #[0x7C]
  | .i64Sub => ByteArray.mk #[0x7D]
  | .i64Mul => ByteArray.mk #[0x7E]
  | .i64DivU => ByteArray.mk #[0x80]
  | .i64RemU => ByteArray.mk #[0x82]
  | .i64And => ByteArray.mk #[0x83]
  | .i64Or => ByteArray.mk #[0x84]
  | .i64Xor => ByteArray.mk #[0x85]
  | .i64Shl => ByteArray.mk #[0x86]
  | .i64ShrU => ByteArray.mk #[0x88]
  | .i32WrapI64 => ByteArray.mk #[0xA7]
  | .i64ExtendI32S => ByteArray.mk #[0xAC]
  | .i64ExtendI32U => ByteArray.mk #[0xAD]
where
  encodeInstrs (xs : List Instr) : ByteArray :=
    xs.foldl (fun acc i => acc ++ encodeInstr i) ByteArray.empty

private def encodeLocals (locals : List ValType) : ByteArray :=
  -- Group consecutive identical local types for compact encoding
  let rec group : List ValType → List (Nat × ValType)
    | [] => []
    | t :: ts =>
      match group ts with
      | (n, t') :: rest => if t == t' then (n + 1, t') :: rest else (1, t) :: (n, t') :: rest
      | [] => [(1, t)]
  let groups := group locals
  encodeVec (groups.map fun (n, t) => encodeNat n ++ ByteArray.mk #[encodeValType t])

private def encodeCodeBody (f : FuncDef) : ByteArray :=
  let body := encodeLocals f.locals
    ++ (f.body.foldl (fun acc i => acc ++ encodeInstr i) ByteArray.empty)
    ++ ByteArray.mk #[0x0B]
  encodeNat body.size ++ body

/-- Emit a complete valid `.wasm` binary from a `WasmModule`. -/
def emitWasm (m : WasmModule) : ByteArray :=
  let magicAndVersion := ByteArray.mk #[0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]
  let (types, typeIdx) := collectTypes m
  let typeSec :=
    if types.isEmpty then ByteArray.empty
    else encodeSection 1 (encodeVec (types.map encodeFuncType))
  let importSec :=
    if m.imports.isEmpty then ByteArray.empty
    else
      let entries := m.imports.map fun imp =>
        encodeName imp.modName ++ encodeName imp.fieldName ++ ByteArray.mk #[0x00] ++ encodeNat (typeIdx imp.sig)
      encodeSection 2 (encodeVec entries)
  let funcSec :=
    if m.funcs.isEmpty then ByteArray.empty
    else
      let entries := m.funcs.map fun f => encodeNat (typeIdx f.sig)
      encodeSection 3 (encodeVec entries)
  let memSec :=
    let lim := ByteArray.mk #[0x00] ++ encodeNat m.memoryPages
    encodeSection 5 (encodeVec [lim])
  let exportSec :=
    if m.exports.isEmpty then ByteArray.empty
    else
      let entries := m.exports.map fun ex =>
        let descBytes := match ex.desc with
          | .func idx => ByteArray.mk #[0x00] ++ encodeNat idx
          | .memory idx => ByteArray.mk #[0x02] ++ encodeNat idx
        encodeName ex.name ++ descBytes
      encodeSection 7 (encodeVec entries)
  let codeSec :=
    if m.funcs.isEmpty then ByteArray.empty
    else encodeSection 10 (encodeVec (m.funcs.map encodeCodeBody))
  let dataSec :=
    if m.dataSegs.isEmpty then ByteArray.empty
    else
      let entries := m.dataSegs.map fun seg =>
        ByteArray.mk #[0x00, 0x41] ++ encodeI32Bits seg.offset.toUInt32 ++ ByteArray.mk #[0x0B]
        ++ encodeNat seg.bytes.size ++ seg.bytes
      encodeSection 11 (encodeVec entries)
  let customSecBytes :=
    m.customSecs.foldl (fun acc (name, payload) =>
      let body := encodeName name ++ payload
      acc ++ ByteArray.mk #[0x00] ++ encodeNat body.size ++ body
    ) ByteArray.empty
  magicAndVersion ++ typeSec ++ importSec ++ funcSec ++ memSec ++ exportSec ++ codeSec ++ dataSec ++ customSecBytes

end Helium.Emit
