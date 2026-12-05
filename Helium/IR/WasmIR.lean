namespace Helium.IR

/-- WASM scalar value types supported by Helium's no-heap subset. -/
inductive ValType where
  | i32
  | i64
  deriving BEq, Repr, Inhabited

/-- Block result type (empty or single value). -/
inductive BlockType where
  | empty
  | val (ty : ValType)
  deriving BEq, Repr, Inhabited

/-- WASM function signature. -/
structure FuncType where
  params : List ValType
  results : List ValType
  deriving BEq, Repr, Inhabited

/-- Host function import declaration. -/
structure ImportFunc where
  modName : String
  fieldName : String
  sig : FuncType
  deriving BEq, Repr, Inhabited

/-- Export kind. -/
inductive ExportDesc where
  | func (idx : Nat)
  | memory (idx : Nat)
  deriving BEq, Repr, Inhabited

structure ExportDecl where
  name : String
  desc : ExportDesc
  deriving BEq, Repr, Inhabited

/-- Minimal Stylus-valid WASM instruction set. -/
inductive Instr where
  | unreachable
  | nop
  | block (bt : BlockType) (body : List Instr)
  | loop (bt : BlockType) (body : List Instr)
  | ifElse (bt : BlockType) (thenBody : List Instr) (elseBody : List Instr)
  | br (depth : Nat)
  | brIf (depth : Nat)
  | ret
  | call (funcIdx : Nat)
  | drop
  | select
  | localGet (idx : Nat)
  | localSet (idx : Nat)
  | localTee (idx : Nat)
  | i32Load (align : Nat) (offset : Nat)
  | i64Load (align : Nat) (offset : Nat)
  | i32Load8U (align : Nat) (offset : Nat)
  | i32Store (align : Nat) (offset : Nat)
  | i64Store (align : Nat) (offset : Nat)
  | i32Store8 (align : Nat) (offset : Nat)
  | i32Const (val : UInt32)
  | i64Const (val : UInt64)
  -- i32 comparisons & arithmetic
  | i32Eqz | i32Eq | i32Ne | i32LtU | i32GtU | i32LeU | i32GeU | i32LtS | i32GtS
  | i32Add | i32Sub | i32Mul | i32DivU | i32RemU
  | i32And | i32Or | i32Xor | i32Shl | i32ShrU
  -- i64 comparisons & arithmetic
  | i64Eqz | i64Eq | i64Ne | i64LtU | i64GtU | i64LeU | i64GeU
  | i64Add | i64Sub | i64Mul | i64DivU | i64RemU
  | i64And | i64Or | i64Xor | i64Shl | i64ShrU
  -- conversions
  | i32WrapI64
  | i64ExtendI32U
  | i64ExtendI32S
  deriving Repr, Inhabited

/-- Defined WASM function body. -/
structure FuncDef where
  name : String
  sig : FuncType
  locals : List ValType
  body : List Instr
  deriving Repr, Inhabited

/-- Static data segment placed in linear memory at `offset`. -/
structure DataSeg where
  offset : Nat
  bytes : ByteArray
  deriving Inhabited

/-- Complete WASM module ready for binary emission. -/
structure WasmModule where
  imports : List ImportFunc
  funcs : List FuncDef
  memoryPages : Nat := 1
  exports : List ExportDecl
  dataSegs : List DataSeg := []
  customSecs : List (String × ByteArray) := []
  deriving Inhabited

end Helium.IR
