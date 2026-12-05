import Helium.IR.WasmIR

namespace Helium.Target.Near

open Helium.IR

/-- Standard NEAR Protocol `"env"` register-based host imports. -/
def nearImports : List ImportFunc := [
  { modName := "env", fieldName := "input",
    sig := { params := [.i64], results := [] } },           -- 0
  { modName := "env", fieldName := "read_register",
    sig := { params := [.i64, .i64], results := [] } },     -- 1
  { modName := "env", fieldName := "value_return",
    sig := { params := [.i64, .i64], results := [] } }      -- 2
]

/-- Wrap a compiled Lean `UInt64^n -> UInt64` function with NEAR's register + Borsh LE ABI:
    reads `numParams * 8` little-endian bytes from register 0 -> `0x0000`, calls `innerIdx`,
    stores the 8-byte LE `u64` result at `0x1000`, and calls `env.value_return(8, 0x1000)`. -/
def wrapNearBorshFn (exportName : String) (numParams : Nat) (innerIdx : Nat) : FuncDef :=
  let loadArgs := (List.range numParams).flatMap fun i =>
    [.i32Const 0x0000, .i64Load 3 (i * 8)]
  let body := [
    .i64Const 0, .call 0,                   -- env.input(0)
    .i64Const 0, .i64Const 0x0000, .call 1  -- env.read_register(0, 0x0000)
  ] ++ [.i32Const 0x1000] ++ loadArgs ++ [
    .call innerIdx,
    .i64Store 3 0,                          -- mem[0x1000..0x1008] = result (LE u64)
    .i64Const 8, .i64Const 0x1000, .call 2  -- env.value_return(8, 0x1000)
  ]
  { name := exportName
    sig := { params := [], results := [] }
    locals := []
    body := body }

end Helium.Target.Near
