import Helium.IR.WasmIR

namespace Helium.Target.CosmWasm

open Helium.IR

/-- CosmWasm 1.x/2.x static bump allocator (`allocate(size: i32) -> i32` returning
    a fixed linear-memory region descriptor at `0x4000`) and `deallocate(ptr: i32)`. -/
def makeAllocateFn : FuncDef :=
  { name := "allocate"
    sig := { params := [.i32], results := [.i32] }
    locals := []
    body := [
      -- CosmWasm Region header at 0x4000: { offset: 0x4010, capacity: size, length: 0 }
      .i32Const 0x4000, .i32Const 0x4010, .i32Store 2 0,
      .i32Const 0x4000, .localGet 0,      .i32Store 2 4,
      .i32Const 0x4000, .i32Const 0,      .i32Store 2 8,
      .i32Const 0x4000
    ] }

def makeDeallocateFn : FuncDef :=
  { name := "deallocate"
    sig := { params := [.i32], results := [] }
    locals := []
    body := [] }

def makeInterfaceVersionFn : FuncDef :=
  { name := "interface_version_8"
    sig := { params := [], results := [] }
    locals := []
    body := [] }

end Helium.Target.CosmWasm
