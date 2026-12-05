namespace Helium.Stylus.Intrinsics

/-! Lean 4 `@[noinline]` host-hook intrinsics for Arbitrum Stylus.
    At compile time `Helium.Lower.LcnfToWasm` lowers each intrinsic directly
    to `vm_hooks` calls in WASM. -/

@[noinline] def sload (slot : UInt64) : UInt64 :=
  let _ := slot; 0

@[noinline] def sstore (slot val : UInt64) : UInt64 :=
  let _ := (slot, val); 0

@[noinline] def sflush (_ : UInt64 := 0) : UInt64 := 0

@[noinline] def blockTimestamp (_ : UInt64 := 0) : UInt64 := 0

@[noinline] def isAdminOrInit (allowInit : UInt64) : UInt64 :=
  let _ := allowInit; 0

@[noinline] def isNonceUsed (_ : UInt64 := 0) : UInt64 := 0

@[noinline] def markNonceUsed (_ : UInt64 := 0) : UInt64 := 0

@[noinline] def writeReturnU64 (val : UInt64) : UInt64 :=
  let _ := val; 0

end Helium.Stylus.Intrinsics
