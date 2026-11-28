import Lean
import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi

namespace Helium.Lower

open Lean
open Lean.Compiler
open Lean.Compiler.LCNF
open Helium.IR
open Helium.Stylus

/-- Supported scalar WASM types in Helium's no-heap subset. -/
def typeOfExpr (e : Expr) : Option ValType :=
  match e with
  | .const ``UInt64 _ => some .i64
  | .const ``UInt32 _ => some .i32
  | .const ``UInt8  _ => some .i32
  | .const ``Bool   _ => some .i32
  | _ => none

/-- Compilation environment for lowering a single LCNF function to `FuncDef`. -/
structure LowerState where
  fnName : Name
  paramCount : Nat
  paramMap : Std.HashMap FVarId (Nat × ValType) := {}
  locals : Array ValType := #[]
  funcTable : Std.HashMap Name Nat := {}
  deriving Inhabited

abbrev LowerM := StateT LowerState (Except String)

private def allocLocal (ty : ValType) : LowerM Nat := do
  let st ← get
  let idx := st.paramCount + st.locals.size
  set { st with locals := st.locals.push ty }
  return idx

private def bindFVar (id : FVarId) (ty : ValType) : LowerM Nat := do
  let idx ← allocLocal ty
  modify fun st => { st with paramMap := st.paramMap.insert id (idx, ty) }
  return idx

private def getFVar (id : FVarId) : LowerM (Nat × ValType) := do
  let st ← get
  match st.paramMap.get? id with
  | some p => return p
  | none => throw s!"unbound FVar {id.name}"

private def lowerArg (arg : Arg) : LowerM (List Instr) := do
  match arg with
  | .fvar id =>
    let (idx, _) ← getFVar id
    return [.localGet idx]
  | .erased => return []
  | .type _ => return []

private def lowerLit (lit : LitValue) : List Instr :=
  match lit with
  | .natVal n => [.i64Const n.toUInt64]
  | .strVal _ => [.i32Const 0]

private def isTypeclassDictName (name : Name) : Bool :=
  name == ``Nat.decEq || name == ``Nat.decLt || name == ``Nat.decLe ||
  name == ``instAddUInt64 || name == ``instSubUInt64 || name == ``instMulUInt64 ||
  name == ``instDivUInt64 || name == ``instModUInt64 ||
  name == ``instAndOpUInt64 || name == ``instOrOpUInt64 || name == ``instXorUInt64 ||
  name == ``instShiftLeftUInt64 || name == ``instShiftRightUInt64 ||
  name == ``instLTUInt64 || name == ``instLEUInt64

private def lowerPrimConst (name : Name) (args : Array Arg) : LowerM (Option (List Instr)) := do
  let nonErased := args.filter fun a => match a with | .fvar _ => true | _ => false
  let emitArgs := fun (expected : Nat) => do
    if nonErased.size != expected then
      throw s!"primitive {name} expected {expected} args, got {nonErased.size}"
    let mut code : List Instr := []
    for a in nonErased do
      code := code ++ (← lowerArg a)
    return code
  let emitLastTwo := do
    if nonErased.size < 2 then
      throw s!"primitive {name} expected >= 2 args, got {nonErased.size}"
    let a := nonErased[nonErased.size - 2]!
    let b := nonErased[nonErased.size - 1]!
    return (← lowerArg a) ++ (← lowerArg b)
  if isTypeclassDictName name then
    return some [.i64Const 0]
  match name with
  | ``OfNat.ofNat | ``UInt64.instOfNat =>
    if nonErased.size >= 1 then
      return some (← lowerArg nonErased[0]!)
    else
      throw s!"{name} expected >= 1 arg, got {nonErased.size}"
  | ``HAdd.hAdd | ``instHAdd => return some ((← emitLastTwo) ++ [.i64Add])
  | ``HSub.hSub | ``instHSub => return some ((← emitLastTwo) ++ [.i64Sub])
  | ``HMul.hMul | ``instHMul => return some ((← emitLastTwo) ++ [.i64Mul])
  | ``HDiv.hDiv | ``instHDiv => return some ((← emitLastTwo) ++ [.i64DivU])
  | ``HMod.hMod | ``instHMod => return some ((← emitLastTwo) ++ [.i64RemU])
  | ``UInt64.ofNat =>
    let code ← emitArgs 1
    return some code
  | ``UInt64.add => return some ((← emitArgs 2) ++ [.i64Add])
  | ``UInt64.sub => return some ((← emitArgs 2) ++ [.i64Sub])
  | ``UInt64.mul => return some ((← emitArgs 2) ++ [.i64Mul])
  | ``UInt64.div => return some ((← emitArgs 2) ++ [.i64DivU])
  | ``UInt64.mod => return some ((← emitArgs 2) ++ [.i64RemU])
  | ``UInt64.land => return some ((← emitArgs 2) ++ [.i64And])
  | ``UInt64.lor => return some ((← emitArgs 2) ++ [.i64Or])
  | ``UInt64.xor => return some ((← emitArgs 2) ++ [.i64Xor])
  | ``UInt64.shiftLeft => return some ((← emitArgs 2) ++ [.i64Shl])
  | ``UInt64.shiftRight => return some ((← emitArgs 2) ++ [.i64ShrU])
  | ``UInt64.decEq | ``BEq.beq =>
    if nonErased.size == 2 then
      return some ((← emitArgs 2) ++ [.i64Eq])
    else
      return none
  | ``UInt64.decLt => return some ((← emitArgs 2) ++ [.i64LtU])
  | ``UInt64.decLe => return some ((← emitArgs 2) ++ [.i64LeU])
  | ``UInt32.add => return some ((← emitArgs 2) ++ [.i32Add])
  | ``UInt32.sub => return some ((← emitArgs 2) ++ [.i32Sub])
  | ``UInt32.mul => return some ((← emitArgs 2) ++ [.i32Mul])
  | ``UInt32.div => return some ((← emitArgs 2) ++ [.i32DivU])
  | ``Bool.and => return some ((← emitArgs 2) ++ [.i32And])
  | ``Bool.or => return some ((← emitArgs 2) ++ [.i32Or])
  | ``Bool.not => return some ((← emitArgs 1) ++ [.i32Eqz])
  | _ => return none

private partial def lowerCode (code : Code) : LowerM (List Instr) := do
  match code with
  | .let decl k =>
    let ty := (typeOfExpr decl.type).getD .i64
    let rhsInstrs ← match decl.value with
      | .value l => pure (lowerLit l)
      | .fvar id _ =>
        let (idx, _) ← getFVar id
        pure [.localGet idx]
      | .erased => pure [.i64Const 0]
      | .const name _ args =>
        if let some prim ← lowerPrimConst name args then
          pure prim
        else
          let st ← get
          match st.funcTable.get? name with
          | some funcIdx =>
            let mut argCode : List Instr := []
            for a in args do
              argCode := argCode ++ (← lowerArg a)
            pure (argCode ++ [.call funcIdx])
          | none =>
            if name == ``Bool.true then pure [.i32Const 1]
            else if name == ``Bool.false then pure [.i32Const 0]
            else if name == ``Unit.unit then pure [.i32Const 0]
            else throw s!"unsupported LCNF constant in no-heap subset: {name}"
      | .proj _ idx structId =>
        let (baseIdx, _) ← getFVar structId
        pure [.localGet (baseIdx + idx)]
    let dstIdx ← bindFVar decl.fvarId ty
    let rest ← lowerCode k
    return rhsInstrs ++ [.localSet dstIdx] ++ rest
  | .return fvarId =>
    let (idx, _) ← getFVar fvarId
    return [.localGet idx, .ret]
  | .unreach _ =>
    return [.unreachable]
  | .cases cs =>
    let (discrIdx, _) ← getFVar cs.discr
    if cs.alts.size == 2 then
      let alt0 := cs.alts[0]!
      let alt1 := cs.alts[1]!
      let (elseBody, thenBody) ← match alt0, alt1 with
        | .alt ctor0 _ c0, .alt _ _ c1 =>
          if ctor0 == ``Bool.false || ctor0 == ``Decidable.isFalse then
            pure (← lowerCode c0, ← lowerCode c1)
          else
            pure (← lowerCode c1, ← lowerCode c0)
        | .alt _ _ c0, .default c1 =>
          pure (← lowerCode c1, ← lowerCode c0)
        | .default c0, .alt _ _ c1 =>
          pure (← lowerCode c0, ← lowerCode c1)
        | .default c0, .default c1 =>
          pure (← lowerCode c0, ← lowerCode c1)
      return [.localGet discrIdx, .ifElse .empty thenBody elseBody]
    else
      throw s!"unsupported cases with {cs.alts.size} alternatives"
  | .fun _ _ | .jp _ _ | .jmp _ _ =>
    throw "local closures / join points not yet lowered in MVP"

/-- Compile a monomorphized Lean `LCNF.Decl` into a WASM `FuncDef`. -/
def compileLcnfDecl (decl : Decl) (funcTable : Std.HashMap Name Nat := {}) : Except String FuncDef := do
  let params := decl.params.filter fun p => (typeOfExpr p.type).isSome
  let paramTypes := params.toList.map fun p => (typeOfExpr p.type).getD .i64
  let retType := (typeOfExpr decl.type).getD .i64
  let mut pMap : Std.HashMap FVarId (Nat × ValType) := {}
  let mut idx := 0
  for p in params do
    let ty := (typeOfExpr p.type).getD .i64
    pMap := pMap.insert p.fvarId (idx, ty)
    idx := idx + 1
  let initSt : LowerState := {
    fnName := decl.name
    paramCount := params.size
    paramMap := pMap
    funcTable := funcTable
  }
  let (instrs, finalSt) ← (lowerCode decl.value).run initSt
  return {
    name := decl.name.toString
    sig := { params := paramTypes, results := [retType] }
    locals := finalSt.locals.toList
    body := instrs
  }

/-- Extract monomorphized LCNF declarations for a named Lean definition via `LCNF.compile`. -/
def compileNamedDef (env : Environment) (name : Name) (funcTable : Std.HashMap Name Nat := {}) : IO (Except String FuncDef) := do
  let coreCtx : Core.Context := { fileName := "<helium>", fileMap := default }
  let coreState : Core.State := { env := env }
  let action : CoreM (Except String FuncDef) := do
    let decls ← LCNF.compile #[name]
    match decls.find? (·.name == name) with
    | some decl => return compileLcnfDecl decl funcTable
    | none =>
      match decls[0]? with
      | some decl => return compileLcnfDecl decl funcTable
      | none => return .error s!"LCNF.compile produced no decl for {name}"
  let (res, _) ← action.toIO coreCtx coreState
  return res

end Helium.Lower
