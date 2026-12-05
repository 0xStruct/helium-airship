import Lean
import Helium.IR.WasmIR
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi
import Helium.Stylus.Intrinsics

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
  | .const ``Nat    _ => some .i64
  | .const ``UInt32 _ => some .i32
  | .const ``UInt8  _ => some .i32
  | .const ``Bool   _ => some .i32
  | _ =>
    if e.isAppOf ``Decidable then some .i32
    else none

/-- Compilation environment for lowering a single LCNF function to `FuncDef`. -/
structure LowerState where
  fnName : Name
  paramCount : Nat
  paramTypes : Array ValType := #[]
  paramMap : Std.HashMap FVarId (Nat × ValType) := {}
  locals : Array ValType := #[]
  funcTable : Std.HashMap Name Nat := {}
  jpMap : Std.HashMap FVarId (Array Param × Code) := {}
  loopDepth : Nat := 0
  hasTailLoop : Bool := false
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
  | none => throw s!"unbound FVar {id.name} in {st.fnName}"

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

private def isComputationalInst (name : Name) : Bool :=
  let s := name.toString
  s == "instHAdd" || s == "instHSub" || s == "instHMul" || s == "instHDiv" || s == "instHMod" ||
  s == "instHAndOfAndOp" || s == "instHOrOfOrOp" || s == "instHXorOfXorOp" ||
  s == "instHShiftLeft" || s == "instHShiftLeftOfShiftLeft" ||
  s == "instHShiftRight" || s == "instHShiftRightOfShiftRight" ||
  s == "instBEqOfDecidableEq" || s == "instDecidableEqBool" ||
  s == "instDecidableLtUInt64" || s == "instDecidableLeUInt64" ||
  s == "UInt64.instOfNat" || s == "instOfNatNat"

private def isTypeclassDictName (name : Name) : Bool :=
  let s := name.toString
  let last := match name with | .str _ tail => tail | _ => s
  (!isComputationalInst name && (last.startsWith "inst" || s.startsWith "inst")) ||
  s == "Nat.decEq" || s == "Nat.decLt" || s == "Nat.decLe" ||
  s == "UInt64.decLt" || s == "UInt64.decLe" || s == "UInt64.decEq"

private def lowerPrimConst (name : Name) (retTy : ValType) (args : Array Arg) : LowerM (Option (List Instr)) := do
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
  if isTypeclassDictName name || (nonErased.size == 0 && name.toString.startsWith "inst") then
    return some [match retTy with | .i32 => .i32Const 0 | .i64 => .i64Const 0]
  match name with
  | ``OfNat.ofNat | ``UInt64.instOfNat | .str .anonymous "instOfNatNat" =>
    if nonErased.size >= 1 then
      return some (← lowerArg nonErased[0]!)
    else
      throw s!"{name} expected >= 1 arg, got {nonErased.size}"
  | ``HAdd.hAdd | ``instHAdd | ``Nat.add | ``UInt64.add =>
    return some ((← emitLastTwo) ++ [.i64Add])
  | ``HSub.hSub | ``instHSub | ``Nat.sub | ``UInt64.sub =>
    return some ((← emitLastTwo) ++ [.i64Sub])
  | ``HMul.hMul | ``instHMul | ``Nat.mul | ``UInt64.mul =>
    return some ((← emitLastTwo) ++ [.i64Mul])
  | ``HDiv.hDiv | ``instHDiv | ``Nat.div | ``UInt64.div =>
    return some ((← emitLastTwo) ++ [.i64DivU])
  | ``HMod.hMod | ``instHMod | ``Nat.mod | ``UInt64.mod =>
    return some ((← emitLastTwo) ++ [.i64RemU])
  | ``HAnd.hAnd | ``UInt64.land | .str .anonymous "instHAndOfAndOp" =>
    return some ((← emitLastTwo) ++ [.i64And])
  | ``HOr.hOr | ``UInt64.lor | .str .anonymous "instHOrOfOrOp" =>
    return some ((← emitLastTwo) ++ [.i64Or])
  | ``HXor.hXor | ``UInt64.xor | .str .anonymous "instHXorOfXorOp" =>
    return some ((← emitLastTwo) ++ [.i64Xor])
  | ``HShiftLeft.hShiftLeft | ``UInt64.shiftLeft | .str .anonymous "instHShiftLeft" | .str .anonymous "instHShiftLeftOfShiftLeft" =>
    return some ((← emitLastTwo) ++ [.i64Shl])
  | ``HShiftRight.hShiftRight | ``UInt64.shiftRight | .str .anonymous "instHShiftRight" | .str .anonymous "instHShiftRightOfShiftRight" =>
    return some ((← emitLastTwo) ++ [.i64ShrU])
  | .str .anonymous "instBEqOfDecidableEq" =>
    if nonErased.size < 2 then return some [.i64Const 0]
    else return some ((← emitLastTwo) ++ [.i64Eq])
  | ``BEq.beq | ``UInt64.decEq | ``Nat.beq =>
    return some ((← emitLastTwo) ++ [.i64Eq])
  | ``bne =>
    return some ((← emitLastTwo) ++ [.i64Ne])
  | .str .anonymous "instDecidableEqBool" =>
    return some ((← emitLastTwo) ++ [.i32Eq])
  | ``UInt64.decLt | ``Nat.blt | .str .anonymous "instDecidableLtUInt64" =>
    return some ((← emitLastTwo) ++ [.i64LtU])
  | ``UInt64.decLe | ``Nat.ble | .str .anonymous "instDecidableLeUInt64" =>
    return some ((← emitLastTwo) ++ [.i64LeU])
  | ``decide =>
    if nonErased.size >= 1 then
      return some (← lowerArg nonErased[nonErased.size - 1]!)
    else
      throw s!"decide expected >= 1 arg, got {nonErased.size}"
  | ``UInt64.ofNat =>
    let code ← emitArgs 1
    return some code
  | ``UInt32.add => return some ((← emitArgs 2) ++ [.i32Add])
  | ``UInt32.sub => return some ((← emitArgs 2) ++ [.i32Sub])
  | ``UInt32.mul => return some ((← emitArgs 2) ++ [.i32Mul])
  | ``UInt32.div => return some ((← emitArgs 2) ++ [.i32DivU])
  | ``Bool.and => return some ((← emitArgs 2) ++ [.i32And])
  | ``Bool.or => return some ((← emitArgs 2) ++ [.i32Or])
  | ``Bool.not => return some ((← emitArgs 1) ++ [.i32Eqz])
  -- Stylus vm_hooks intrinsics
  | ``Helium.Stylus.Intrinsics.sload =>
    let slotArg ← emitArgs 1
    let tmp ← allocLocal .i64
    let code :=
      slotArg ++ [
        .localSet tmp,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
        .i32Const MemMap.slotKeyPtr.toUInt32, .localGet tmp, .i32WrapI64, .i32Store8 0 31,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
        .call HookIdx.storageLoadBytes32
      ] ++ emitLoadBeU64 MemMap.slotValPtr 24
    return some code
  | ``Helium.Stylus.Intrinsics.sstore =>
    let argsCode ← emitArgs 2
    let slotTmp ← allocLocal .i64
    let valTmp ← allocLocal .i64
    let code :=
      argsCode ++ [
        .localSet valTmp, .localSet slotTmp,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
        .i32Const MemMap.slotKeyPtr.toUInt32, .localGet slotTmp, .i32WrapI64, .i32Store8 0 31
      ] ++ emitStoreBeU256FromI64 MemMap.slotValPtr valTmp [.localGet valTmp] ++ [
        .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
        .call HookIdx.storageCacheBytes32,
        .i64Const 0
      ]
    return some code
  | ``Helium.Stylus.Intrinsics.sflush =>
    return some [.i32Const 1, .call HookIdx.storageFlushCache, .i64Const 0]
  | ``Helium.Stylus.Intrinsics.blockTimestamp =>
    return some [.call HookIdx.blockTimestamp]
  | ``Helium.Stylus.Intrinsics.writeReturnU64 =>
    let valCode ← emitArgs 1
    let tmp ← allocLocal .i64
    return some (emitStoreBeU256FromI64 MemMap.returnBase tmp valCode ++ [
      .i32Const MemMap.returnBase.toUInt32, .i32Const 32,
      .call HookIdx.writeResult, .i64Const 0
    ])
  | ``Helium.Stylus.Intrinsics.isNonceUsed =>
    let code :=
      ([0, 8, 16, 24].flatMap fun off => [
        .i32Const MemMap.keccakInPtr.toUInt32,
        .i32Const (MemMap.calldataBase + 4).toUInt32,
        .i64Load 3 off, .i64Store 3 off
      ]) ++ [
        .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 32,
        .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 40,
        .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 48,
        .i32Const MemMap.keccakInPtr.toUInt32, .i64Const 0, .i64Store 3 56,
        .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 8, .i32Store8 0 63,
        .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 64,
        .i32Const MemMap.slotKeyPtr.toUInt32, .call HookIdx.nativeKeccak256,
        .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
        .call HookIdx.storageLoadBytes32
      ] ++ emitLoadBeU64 MemMap.slotValPtr 24 ++ [.i64Const 0, .i64Ne, .i64ExtendI32U]
    return some code
  | ``Helium.Stylus.Intrinsics.markNonceUsed =>
    let tmp ← allocLocal .i64
    let code := [
      .i32Const MemMap.keccakInPtr.toUInt32, .i32Const 64,
      .i32Const MemMap.slotKeyPtr.toUInt32, .call HookIdx.nativeKeccak256
    ] ++ emitStoreBeU256FromI64 MemMap.slotValPtr tmp [.i64Const 1] ++ [
      .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
      .call HookIdx.storageCacheBytes32, .i64Const 0
    ]
    return some code
  | ``Helium.Stylus.Intrinsics.isAdminOrInit =>
    let allowCode ← emitArgs 1
    let allowTmp ← allocLocal .i64
    let resTmp ← allocLocal .i64
    let isEq : List Instr := [0, 8, 16, 24].foldl (fun acc off =>
      let c := [.i32Const MemMap.slotValPtr.toUInt32, .i64Load 3 off,
                .i32Const MemMap.senderPtr.toUInt32, .i64Load 3 off, .i64Eq]
      if acc.isEmpty then c else acc ++ c ++ [.i32And]) []
    let isZero : List Instr := [0, 8, 16, 24].foldl (fun acc off =>
      let z := [.i32Const MemMap.slotValPtr.toUInt32, .i64Load 3 off, .i64Eqz]
      if acc.isEmpty then z else acc ++ z ++ [.i32And]) []
    let storeAdmin : List Instr :=
      ([0, 8, 16, 24].flatMap fun off => [
        .i32Const MemMap.slotValPtr.toUInt32,
        .i32Const MemMap.senderPtr.toUInt32, .i64Load 3 off, .i64Store 3 off
      ]) ++ [
        .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
        .call HookIdx.storageCacheBytes32, .i64Const 1, .localSet resTmp
      ]
    let code := allowCode ++ [
      .localSet allowTmp,
      .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
      .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
      .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
      .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
      .i32Const MemMap.slotKeyPtr.toUInt32, .i32Const MemMap.slotValPtr.toUInt32,
      .call HookIdx.storageLoadBytes32,
      .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 0,
      .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 8,
      .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 16,
      .i32Const MemMap.senderPtr.toUInt32, .i64Const 0, .i64Store 3 24,
      .i32Const (MemMap.senderPtr + 12).toUInt32, .call HookIdx.msgSender
    ] ++ isEq ++ [.i64ExtendI32U, .localSet resTmp] ++ [
      .localGet allowTmp, .i64Const 0, .i64Ne,
      .ifElse .empty (isZero ++ [.ifElse .empty storeAdmin []]) [],
      .localGet resTmp
    ]
    return some code
  | _ => return none

private partial def lowerCode (code : Code) : LowerM (List Instr) := do
  match code with
  | .let decl k =>
    -- Check for tail-recursive self-call: `let _x := fnName args; return _x`
    let st ← get
    match decl.value, k with
    | .const name _ args, .return retId =>
      if name == st.fnName && decl.fvarId == retId then
        let mut argInstrs : List Instr := []
        let mut tmpLocals : List Nat := []
        let mut pIdx := 0
        for a in args do
          match a with
          | .fvar _ =>
            let argCode ← lowerArg a
            let ty := st.paramTypes[pIdx]?.getD .i64
            let tmp ← allocLocal ty
            argInstrs := argInstrs ++ argCode ++ [.localSet tmp]
            tmpLocals := tmpLocals ++ [tmp]
            pIdx := pIdx + 1
          | .erased | .type _ => pure ()
        let mut assignParams : List Instr := []
        for (tmp, i) in tmpLocals.zip (List.range tmpLocals.length) do
          assignParams := assignParams ++ [.localGet tmp, .localSet i]
        modify fun s => { s with hasTailLoop := true }
        return argInstrs ++ assignParams ++ [.br st.loopDepth]
      else
        lowerLetDefault decl k
    | _, _ => lowerLetDefault decl k
  | .return fvarId =>
    let (idx, _) ← getFVar fvarId
    return [.localGet idx, .ret]
  | .unreach _ =>
    return [.unreachable]
  | .jp jpDecl k =>
    modify fun st => { st with jpMap := st.jpMap.insert jpDecl.fvarId (jpDecl.params, jpDecl.value) }
    lowerCode k
  | .jmp jpId args =>
    let st ← get
    match st.jpMap.get? jpId with
    | some (jpParams, jpBody) =>
      let mut bindCode : List Instr := []
      let mut fvarArgs : List Arg := []
      for a in args do
        match a with
        | .fvar _ => fvarArgs := fvarArgs ++ [a]
        | _ => pure ()
      let mut fvarParams : List Param := []
      for p in jpParams do
        if (typeOfExpr p.type).isSome then
          fvarParams := fvarParams ++ [p]
      for (p, a) in fvarParams.zip fvarArgs do
        let ty := (typeOfExpr p.type).getD .i64
        let dst ← bindFVar p.fvarId ty
        let aCode ← lowerArg a
        bindCode := bindCode ++ aCode ++ [.localSet dst]
      let bodyCode ← lowerCode jpBody
      return bindCode ++ bodyCode
    | none => throw s!"unbound join point {jpId.name}"
  | .cases cs =>
    let (discrIdx, discrTy) ← getFVar cs.discr
    if cs.alts.size == 2 then
      let alt0 := cs.alts[0]!
      let alt1 := cs.alts[1]!
      -- Check for Nat.zero / Nat.succ pattern
      let isNatCases := match alt0, alt1 with
        | .alt c0 _ _, .alt c1 _ _ => c0 == ``Nat.zero || c1 == ``Nat.zero || c0 == ``Nat.succ || c1 == ``Nat.succ
        | _, _ => false
      if isNatCases then
        let (zeroCode, succAlt) := match alt0, alt1 with
          | .alt ``Nat.zero _ c0, .alt ``Nat.succ ps1 c1 => (c0, (ps1, c1))
          | .alt ``Nat.succ ps0 c0, .alt ``Nat.zero _ c1 => (c1, (ps0, c0))
          | .alt ``Nat.zero _ c0, .default c1 => (c0, (#[], c1))
          | .default c0, .alt ``Nat.zero _ c1 => (c1, (#[], c0))
          | _, _ => (default, (#[], default))
        modify fun st => { st with loopDepth := st.loopDepth + 1 }
        let thenInstrs ← lowerCode zeroCode
        let mut predSetup : List Instr := []
        let (ps, succCode) := succAlt
        if h : ps.size > 0 then
          let p := ps[0]
          let pLocal ← bindFVar p.fvarId .i64
          predSetup := [.localGet discrIdx, .i64Const 1, .i64Sub, .localSet pLocal]
        let elseInstrs ← lowerCode succCode
        modify fun st => { st with loopDepth := st.loopDepth - 1 }
        return [.localGet discrIdx, .i64Eqz, .ifElse .empty thenInstrs (predSetup ++ elseInstrs)]
      else
        -- Standard Bool/Decidable if-else
        let (elseCode, thenCode) := match alt0, alt1 with
          | .alt ctor0 _ c0, .alt _ _ c1 =>
            if ctor0 == ``Bool.false || ctor0 == ``Decidable.isFalse then (c0, c1) else (c1, c0)
          | .alt _ _ c0, .default c1 => (c1, c0)
          | .default c0, .alt _ _ c1 => (c0, c1)
          | .default c0, .default c1 => (c0, c1)
        let condInstr := match discrTy with
          | .i64 => [.localGet discrIdx, .i64Eqz, .i32Eqz]
          | .i32 => [.localGet discrIdx]
        modify fun st => { st with loopDepth := st.loopDepth + 1 }
        let thenInstrs ← lowerCode thenCode
        let elseInstrs ← lowerCode elseCode
        modify fun st => { st with loopDepth := st.loopDepth - 1 }
        return condInstr ++ [.ifElse .empty thenInstrs elseInstrs]
    else
      throw s!"unsupported cases with {cs.alts.size} alternatives"
  | .fun _ _ =>
    throw "local closures not yet lowered in MVP"
where
  lowerLetDefault (decl : LetDecl) (k : Code) : LowerM (List Instr) := do
    let ty := (typeOfExpr decl.type).getD .i64
    let rhsInstrs ← match decl.value with
      | .value l => pure (lowerLit l)
      | .fvar id _ =>
        let (idx, _) ← getFVar id
        pure [.localGet idx]
      | .erased => pure [match ty with | .i32 => .i32Const 0 | .i64 => .i64Const 0]
      | .const name _ args =>
        if let some prim ← lowerPrimConst name ty args then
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
    paramTypes := paramTypes.toArray
    paramMap := pMap
    funcTable := funcTable
    loopDepth := 0
  }
  let (instrs, finalSt) ← (lowerCode decl.value).run initSt
  let finalBody :=
    if finalSt.hasTailLoop then
      [.loop (.val retType) (instrs ++ [.unreachable])]
    else
      instrs ++ [.unreachable]
  return {
    name := decl.name.toString
    sig := { params := paramTypes, results := [retType] }
    locals := finalSt.locals.toList
    body := finalBody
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

/-- Compile an ordered list of Lean definitions (dependencies before callers) into `FuncDef`s,
    automatically registering each compiled function in `funcTable` starting at `baseFuncIdx`. -/
def compileModuleDefs (env : Environment) (names : List Name) (baseFuncIdx : Nat) :
    IO (Except String (List FuncDef × Std.HashMap Name Nat)) := do
  let mut funcTable : Std.HashMap Name Nat := {}
  let mut funcs : List FuncDef := []
  let mut nextIdx := baseFuncIdx
  for name in names do
    match ← compileNamedDef env name funcTable with
    | .ok fn =>
      funcs := funcs ++ [fn]
      funcTable := funcTable.insert name nextIdx
      nextIdx := nextIdx + 1
    | .error e =>
      return .error s!"while compiling {name}: {e}"
  return .ok (funcs, funcTable)

end Helium.Lower
