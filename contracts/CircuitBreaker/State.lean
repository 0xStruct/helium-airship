import Helium.Stylus.Abi

namespace Contracts.CircuitBreaker

open Helium.Stylus

/-- Pure mathematical state of the Bridge / Treasury Circuit Breaker. -/
structure BreakerState where
  admin : Nat
  paused : Bool
  globalSupply : Nat
  supplyCap : Nat
  windowDuration : Nat
  windowLimit : Nat
  windowStart : Nat
  windowOutflow : Nat
  usedNonces : List Nat
  deriving Repr, DecidableEq

inductive RevertReason where
  | paused
  | unauthorized
  | replayNonce
  | supplyCapExceeded
  | windowLimitExceeded
  | underflow
  | invalidConfig
  deriving Repr, DecidableEq

inductive Action where
  | mint (nonce : Nat) (amount : Nat)
  | outflow (nonce : Nat) (amount : Nat) (now : Nat)
  | emergencyPause (sender : Nat)
  | unpause (sender : Nat)
  | setLimits (sender : Nat) (supplyCap windowLimit windowDuration : Nat)
  deriving Repr, DecidableEq

/-- Pure verified transition function for `CircuitBreaker`. -/
def step (s : BreakerState) (act : Action) : Except RevertReason BreakerState :=
  match act with
  | .mint nonce amount =>
    if s.paused then .error .paused
    else if nonce ∈ s.usedNonces then .error .replayNonce
    else if s.globalSupply + amount > s.supplyCap then .error .supplyCapExceeded
    else .ok { s with
      globalSupply := s.globalSupply + amount
      usedNonces := nonce :: s.usedNonces }
  | .outflow nonce amount now =>
    if s.paused then .error .paused
    else if nonce ∈ s.usedNonces then .error .replayNonce
    else if amount > s.globalSupply then .error .underflow
    else
      let (wStart, wOut) :=
        if now >= s.windowStart + s.windowDuration then (now, 0)
        else (s.windowStart, s.windowOutflow)
      if wOut + amount > s.windowLimit then .error .windowLimitExceeded
      else .ok { s with
        globalSupply := s.globalSupply - amount
        windowStart := wStart
        windowOutflow := wOut + amount
        usedNonces := nonce :: s.usedNonces }
  | .emergencyPause sender =>
    if sender != s.admin then .error .unauthorized
    else .ok { s with paused := true }
  | .unpause sender =>
    if sender != s.admin then .error .unauthorized
    else .ok { s with paused := false }
  | .setLimits sender newCap newLimit newDur =>
    if sender != s.admin then .error .unauthorized
    else if newCap < s.globalSupply || newLimit < s.windowOutflow || newDur == 0 then .error .invalidConfig
    else .ok { s with
      supplyCap := newCap
      windowLimit := newLimit
      windowDuration := newDur }

/-! ### Inductive Security Invariants (Zero `sorry`) -/

def Inv (s : BreakerState) : Prop :=
  s.globalSupply ≤ s.supplyCap ∧
  s.windowOutflow ≤ s.windowLimit ∧
  0 < s.windowDuration

/-- Every valid transition preserves `Inv s`. -/
theorem step_preserves_inv {s s' : BreakerState} {act : Action}
    (hInv : Inv s) (hStep : step s act = .ok s') : Inv s' := by
  rcases hInv with ⟨hCap, hWin, hDur⟩
  cases act with
  | mint nonce amount =>
    simp only [step] at hStep
    split at hStep; · cases hStep
    split at hStep; · cases hStep
    split at hStep; · cases hStep
    rename_i hNotPaused hNoReplay hWithinCap
    cases hStep
    exact ⟨Nat.le_of_not_lt hWithinCap, hWin, hDur⟩
  | outflow nonce amount now =>
    simp only [step] at hStep
    split at hStep; · cases hStep
    split at hStep; · cases hStep
    split at hStep; · cases hStep
    split at hStep
    · split at hStep <;> cases hStep
      rename_i hWithinWin
      exact ⟨Nat.le_trans (Nat.sub_le _ _) hCap, Nat.le_of_not_lt hWithinWin, hDur⟩
    · split at hStep <;> cases hStep
      rename_i hWithinWin
      exact ⟨Nat.le_trans (Nat.sub_le _ _) hCap, Nat.le_of_not_lt hWithinWin, hDur⟩
  | emergencyPause sender =>
    simp only [step] at hStep
    split at hStep; · cases hStep
    cases hStep
    exact ⟨hCap, hWin, hDur⟩
  | unpause sender =>
    simp only [step] at hStep
    split at hStep; · cases hStep
    cases hStep
    exact ⟨hCap, hWin, hDur⟩
  | setLimits sender newCap newLimit newDur =>
    simp only [step] at hStep
    split at hStep; · cases hStep
    split at hStep; · cases hStep
    rename_i hCfg
    cases hStep
    simp only [Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq, not_or] at hCfg
    exact ⟨Nat.le_of_not_lt hCfg.1.1, Nat.le_of_not_lt hCfg.1.2, Nat.pos_of_ne_zero hCfg.2⟩

theorem pause_blocks_mint_and_outflow {s : BreakerState} (hPaused : s.paused = true) :
    (∀ n a, step s (.mint n a) = .error .paused) ∧
    (∀ n a t, step s (.outflow n a t) = .error .paused) := by
  constructor <;> intros <;> simp [step, hPaused]

theorem replay_always_rejected {s : BreakerState} {n : Nat} (hUsed : n ∈ s.usedNonces)
    (hNotPaused : s.paused = false) :
    (∀ a, step s (.mint n a) = .error .replayNonce) ∧
    (∀ a t, step s (.outflow n a t) = .error .replayNonce) := by
  constructor <;> intros <;> simp [step, hNotPaused, hUsed]

theorem unauthorized_cannot_unpause {s : BreakerState} {sender : Nat} (hNe : sender ≠ s.admin) :
    step s (.unpause sender) = .error .unauthorized := by
  simp [step, hNe]

def abiMethods : List AbiMethod := [
  { name := "checkAndRecordMint", selector := 0x1a2b3c4d,
    params := [("nonce", .bytes32), ("amount", .uint256)], returns := [] },
  { name := "checkAndRecordOutflow", selector := 0x2b3c4d5e,
    params := [("nonce", .bytes32), ("amount", .uint256)], returns := [] },
  { name := "emergencyPause", selector := 0x3c4d5e6f,
    params := [], returns := [] },
  { name := "unpause", selector := 0x3f4ba83a,
    params := [], returns := [] },
  { name := "setLimits", selector := 0x4d5e6f70,
    params := [("supplyCap", .uint256), ("windowLimit", .uint256), ("windowDuration", .uint64)],
    returns := [] },
  { name := "globalSupply", selector := 0x5e6f7081,
    params := [], returns := [.uint256], isView := true },
  { name := "isPaused", selector := 0xb187bd26,
    params := [], returns := [.bool], isView := true },
  { name := "remainingWindowCapacity", selector := 0x6f708192,
    params := [], returns := [.uint256], isView := true }
]

end Contracts.CircuitBreaker
