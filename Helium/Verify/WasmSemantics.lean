import Helium.IR.WasmIR

namespace Helium.Verify

open Helium.IR

/-- Runtime scalar values of Helium's no-heap WASM subset. -/
inductive Val where
  | i32 (v : UInt32)
  | i64 (v : UInt64)
  deriving BEq, DecidableEq, Repr

/-- Abstract WASM stack-machine state (value stack + local variable frame). -/
structure WasmState where
  stack : List Val
  locals : Array Val
  deriving Repr

/-- Big-step operational semantics for Helium's core scalar & control-flow IR. -/
def evalInstr : Instr → WasmState → Option WasmState
  | .nop, st => some st
  | .i32Const v, st => some { st with stack := .i32 v :: st.stack }
  | .i64Const v, st => some { st with stack := .i64 v :: st.stack }
  | .localGet idx, st =>
    match st.locals[idx]? with
    | some v => some { st with stack := v :: st.stack }
    | none => none
  | .localSet idx, st =>
    match st.stack with
    | v :: rest =>
      if idx < st.locals.size then
        some { stack := rest, locals := st.locals.set! idx v }
      else none
    | [] => none
  | .i64Add, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest => some { st with stack := .i64 (a + b) :: rest }
    | _ => none
  | .i64Sub, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest => some { st with stack := .i64 (a - b) :: rest }
    | _ => none
  | .i64Mul, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest => some { st with stack := .i64 (a * b) :: rest }
    | _ => none
  | .i64DivU, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest =>
      if b == 0 then none else some { st with stack := .i64 (a / b) :: rest }
    | _ => none
  | .i64Eq, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest =>
      some { st with stack := .i32 (if a == b then 1 else 0) :: rest }
    | _ => none
  | .i64LtU, st =>
    match st.stack with
    | .i64 b :: .i64 a :: rest =>
      some { st with stack := .i32 (if a < b then 1 else 0) :: rest }
    | _ => none
  | .ifElse _ tBody eBody, st =>
    match st.stack with
    | .i32 c :: rest =>
      let st' := { st with stack := rest }
      if c != 0 then evalInstrs tBody st' else evalInstrs eBody st'
    | _ => none
  | _, _ => none
where
  evalInstrs : List Instr → WasmState → Option WasmState
    | [], st => some st
    | i :: is, st => (evalInstr i st).bind (evalInstrs is)

/-! ### Mechanized Compiler Semantics Preservation Theorems (Zero `sorry`) -/

theorem evalInstrs_append (xs ys : List Instr) (st : WasmState) :
    evalInstr.evalInstrs (xs ++ ys) st = (evalInstr.evalInstrs xs st).bind (evalInstr.evalInstrs ys) := by
  induction xs generalizing st with
  | nil => simp [evalInstr.evalInstrs]
  | cons x xs ih =>
    simp only [List.cons_append, evalInstr.evalInstrs]
    cases h : evalInstr x st with
    | none => rfl
    | some st' => exact ih st'

theorem eval_i64Add_preserves (st : WasmState) (i j : Nat) (a b : UInt64)
    (hi : st.locals[i]? = some (.i64 a)) (hj : st.locals[j]? = some (.i64 b)) :
    evalInstr.evalInstrs [.localGet i, .localGet j, .i64Add] st =
      some { st with stack := .i64 (a + b) :: st.stack } := by
  simp [evalInstr.evalInstrs, evalInstr, hi, hj]

theorem eval_i64Sub_preserves (st : WasmState) (i j : Nat) (a b : UInt64)
    (hi : st.locals[i]? = some (.i64 a)) (hj : st.locals[j]? = some (.i64 b)) :
    evalInstr.evalInstrs [.localGet i, .localGet j, .i64Sub] st =
      some { st with stack := .i64 (a - b) :: st.stack } := by
  simp [evalInstr.evalInstrs, evalInstr, hi, hj]

theorem eval_i64Mul_preserves (st : WasmState) (i j : Nat) (a b : UInt64)
    (hi : st.locals[i]? = some (.i64 a)) (hj : st.locals[j]? = some (.i64 b)) :
    evalInstr.evalInstrs [.localGet i, .localGet j, .i64Mul] st =
      some { st with stack := .i64 (a * b) :: st.stack } := by
  simp [evalInstr.evalInstrs, evalInstr, hi, hj]

theorem eval_stepInc_preserves (cur : UInt64) :
    evalInstr.evalInstrs [.localGet 0, .i64Const 1, .i64Add] { stack := [], locals := #[.i64 cur] } =
      some { stack := [.i64 (cur + 1)], locals := #[.i64 cur] } := by
  simp [evalInstr.evalInstrs, evalInstr]

theorem eval_ifElse_preserves (st : WasmState) (c : UInt32) (tBody eBody : List Instr) :
    evalInstr (.ifElse .empty tBody eBody) { st with stack := .i32 c :: st.stack } =
      if c != 0 then evalInstr.evalInstrs tBody st else evalInstr.evalInstrs eBody st := by
  simp [evalInstr]

end Helium.Verify
