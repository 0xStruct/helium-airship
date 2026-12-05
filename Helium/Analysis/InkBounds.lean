import Helium.IR.WasmIR

namespace Helium.Analysis

open Helium.IR

structure FuncCostReport where
  name : String
  staticOps : Nat
  loops : Nat
  hostCalls : Nat
  worstCaseInk : Nat
  deriving Repr

/-- Approximate Stylus Ink weight per WASM instruction (conservative upper bound). -/
private partial def instrWeight (numImports : Nat) (loopBound : Nat) : Instr → (Nat × Nat × Nat × Nat)
  -- returns (staticOps, loops, hostCalls, worstCaseInk)
  | .block _ body =>
    body.foldl (fun (o, l, h, ink) i =>
      let (o', l', h', ink') := instrWeight numImports loopBound i
      (o + o', l + l', h + h', ink + ink')) (1, 0, 0, 1)
  | .loop _ body =>
    let (o, l, h, ink) := body.foldl (fun (o, l, h, ink) i =>
      let (o', l', h', ink') := instrWeight numImports loopBound i
      (o + o', l + l', h + h', ink + ink')) (0, 0, 0, 0)
    (o + 1, l + 1, h, ink * loopBound + 2)
  | .ifElse _ tBody eBody =>
    let (ot, lt, ht, inkt) := tBody.foldl (fun (o, l, h, ink) i =>
      let (o', l', h', ink') := instrWeight numImports loopBound i
      (o + o', l + l', h + h', ink + ink')) (0, 0, 0, 0)
    let (oe, le, he, inke) := eBody.foldl (fun (o, l, h, ink) i =>
      let (o', l', h', ink') := instrWeight numImports loopBound i
      (o + o', l + l', h + h', ink + ink')) (0, 0, 0, 0)
    (1 + ot + oe, lt + le, ht + he, 2 + max inkt inke)
  | .call idx =>
    if idx < numImports then (1, 0, 1, 100) else (1, 0, 0, 10)
  | .i32DivU | .i32RemU | .i64DivU | .i64RemU => (1, 0, 0, 8)
  | .i32Load _ _ | .i64Load _ _ | .i32Load8U _ _ | .i32Store _ _ | .i64Store _ _ | .i32Store8 _ _ => (1, 0, 0, 3)
  | _ => (1, 0, 0, 1)

/-- Compute static instruction & conservative worst-case Ink bound for a `FuncDef`. -/
def analyzeFunc (numImports : Nat) (f : FuncDef) (loopBound : Nat := 64) : FuncCostReport :=
  let (ops, loops, hosts, ink) := f.body.foldl (fun (o, l, h, ink) i =>
    let (o', l', h', ink') := instrWeight numImports loopBound i
    (o + o', l + l', h + h', ink + ink')) (0, 0, 0, 0)
  { name := f.name, staticOps := ops, loops := loops, hostCalls := hosts, worstCaseInk := ink }

/-- Summarize total static ops, loop count, and max per-function Ink bound for a `WasmModule`. -/
def summarizeModule (m : WasmModule) : String :=
  let reports := m.funcs.map (analyzeFunc m.imports.length)
  let totalOps := reports.foldl (fun acc r => acc + r.staticOps) 0
  let totalLoops := reports.foldl (fun acc r => acc + r.loops) 0
  let maxInk := reports.foldl (fun acc r => max acc r.worstCaseInk) 0
  s!"staticOps={totalOps}, boundedLoops={totalLoops}, maxFnInkBound<={maxInk}"

end Helium.Analysis
