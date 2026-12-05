import Helium.Stylus.Abi

namespace Examples.QuickstartVerifier

open Helium.Stylus

/-- Example: Verified deposit cap guardrail returning `1` iff `amount <= cap && paused == 0`. -/
def boundedDeposit (amount cap paused : UInt64) : UInt64 :=
  if paused != 0 then 0
  else if cap < amount then 0
  else 1

theorem boundedDeposit_paused_zero (amt cap p : UInt64) (hp : p != 0) :
    boundedDeposit amt cap p = 0 := by
  simp [boundedDeposit, hp]

theorem boundedDeposit_cap_zero (amt cap p : UInt64) (hcap : cap < amt) :
    boundedDeposit amt cap p = 0 := by
  simp [boundedDeposit, hcap]

def abiMethods : List AbiMethod := [
  { name := "boundedDeposit", selector := 0xe0000001,
    params := [("amount", .uint256), ("cap", .uint256), ("paused", .uint256)],
    returns := [.uint256], isView := true }
]

end Examples.QuickstartVerifier
