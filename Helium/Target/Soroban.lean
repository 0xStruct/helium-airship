import Helium.IR.WasmIR

namespace Helium.Target.Soroban

open Helium.IR

/-- Stellar Soroban `Val` tag for `U64Small` (56-bit unsigned integer in bits `8..63`, tag `6` in bits `0..7`). -/
def TAG_U64_SMALL : UInt64 := 6

/-- Wrap an internal `i64 -> ... -> i64` Helium function with Stellar Soroban's
    64-bit tagged `U64Small` `Val` ABI: decodes each `Val` parameter (`v >>> 8`),
    calls `innerIdx`, and encodes the `i64` return value (`(res <<< 8) ||| 6`). -/
def wrapSorobanU64Small (exportName : String) (numParams : Nat) (innerIdx : Nat) : FuncDef :=
  let decodeArgs := (List.range numParams).flatMap fun i =>
    [.localGet i, .i64Const 8, .i64ShrU]
  let body := decodeArgs ++ [
    .call innerIdx,
    .i64Const 8, .i64Shl,
    .i64Const TAG_U64_SMALL, .i64Or
  ]
  { name := exportName
    sig := { params := List.replicate numParams .i64, results := [.i64] }
    locals := []
    body := body }

end Helium.Target.Soroban
