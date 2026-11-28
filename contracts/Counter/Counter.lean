import Helium.Stylus.Abi

namespace Contracts.Counter

open Helium.Stylus

/-- Pure Lean 4 state transition for `increment()`. -/
def stepInc (cur : UInt64) : UInt64 :=
  cur + 1

/-- Pure Lean 4 state transition for `add(delta)`. -/
def stepAdd (cur delta : UInt64) : UInt64 :=
  cur + delta

theorem stepInc_spec (cur : UInt64) (h : cur.toNat + 1 < 2^64) :
    (stepInc cur).toNat = cur.toNat + 1 := by
  have hMod : (cur.toNat + 1) % 2^64 = cur.toNat + 1 := Nat.mod_eq_of_lt h
  simpa [stepInc, UInt64.toNat, BitVec.toNat_add] using hMod

theorem stepAdd_spec (cur delta : UInt64) (h : cur.toNat + delta.toNat < 2^64) :
    (stepAdd cur delta).toNat = cur.toNat + delta.toNat := by
  have hMod : (cur.toNat + delta.toNat) % 2^64 = cur.toNat + delta.toNat := Nat.mod_eq_of_lt h
  simpa [stepAdd, UInt64.toNat, BitVec.toNat_add] using hMod

def abiMethods : List AbiMethod := [
  { name := "get", selector := 0x6d4ce63c, params := [], returns := [.uint256], isView := true },
  { name := "increment", selector := 0xd09de08a, params := [], returns := [.uint256] },
  { name := "add", selector := 0x1003e2d2, params := [("delta", .uint256)], returns := [.uint256] }
]

end Contracts.Counter
