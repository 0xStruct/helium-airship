import Helium.Stylus.Intrinsics

namespace Contracts.CircuitBreaker.Lcnf

open Helium.Stylus.Intrinsics

/-! End-to-end LCNF-compiled `CircuitBreaker` using `Helium.Stylus.Intrinsics`.
    Slot map:
    1 = paused, 2 = globalSupply, 3 = supplyCap,
    4 = windowDuration, 5 = windowLimit, 6 = windowStart, 7 = windowOutflow.
    Returns `0` on success, `1` on revert.
    All `sstore` / `markNonceUsed` calls return `0` and are summed into the
    final status so Lean's LCNF DCE preserves side-effect ordering. -/

def lcnfMint (amount : UInt64) : UInt64 :=
  if sload 1 != 0 then 1
  else if isNonceUsed 0 != 0 then 1
  else
    let supply := sload 2
    let cap := sload 3
    let next := supply + amount
    if (next < supply) || (next > cap) then 1
    else
      let e1 := sstore 2 next
      let e2 := markNonceUsed 0
      let e3 := sflush 0
      e1 + e2 + e3

def lcnfOutflow (amount : UInt64) : UInt64 :=
  if sload 1 != 0 then 1
  else if isNonceUsed 0 != 0 then 1
  else
    let supply := sload 2
    if amount > supply then 1
    else
      let wDur := sload 4
      let wLim := sload 5
      let wStart0 := sload 6
      let wOut0 := sload 7
      let now := blockTimestamp 0
      let rolled := now >= wStart0 + wDur
      let wStart := if rolled then now else wStart0
      let wOut := if rolled then 0 else wOut0
      let nextOut := wOut + amount
      if (nextOut < wOut) || (nextOut > wLim) then 1
      else
        let e1 := sstore 2 (supply - amount)
        let e2 := sstore 6 wStart
        let e3 := sstore 7 nextOut
        let e4 := markNonceUsed 0
        let e5 := sflush 0
        e1 + e2 + e3 + e4 + e5

def lcnfPause : UInt64 :=
  if isAdminOrInit 0 == 0 then 1
  else
    let e1 := sstore 1 1
    let e2 := sflush 0
    e1 + e2

def lcnfUnpause : UInt64 :=
  if isAdminOrInit 0 == 0 then 1
  else
    let e1 := sstore 1 0
    let e2 := sflush 0
    e1 + e2

def lcnfSetLimits (cap limit dur : UInt64) : UInt64 :=
  if isAdminOrInit 1 == 0 then 1
  else
    let supply := sload 2
    let wOut := sload 7
    if (cap < supply) || (limit < wOut) || (dur == 0) then 1
    else
      let e1 := sstore 3 cap
      let e2 := sstore 5 limit
      let e3 := sstore 4 dur
      let e4 := sflush 0
      e1 + e2 + e3 + e4

def lcnfGlobalSupply : UInt64 :=
  writeReturnU64 (sload 2)

def lcnfIsPaused : UInt64 :=
  writeReturnU64 (sload 1)

def lcnfRemainingCap : UInt64 :=
  let wDur := sload 4
  let wLim := sload 5
  let wStart := sload 6
  let wOut0 := sload 7
  let now := blockTimestamp 0
  let wOut := if now >= wStart + wDur then 0 else wOut0
  let rem := if wLim > wOut then wLim - wOut else 0
  writeReturnU64 rem

end Contracts.CircuitBreaker.Lcnf
