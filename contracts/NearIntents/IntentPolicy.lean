import Helium.Math.MulDiv
import Helium.Stylus.Abi

namespace Contracts.NearIntents.IntentPolicy

open Helium.Math
open Helium.Stylus

/-! ### NEAR Intents & Chain Signatures Airship — Formally Verified MPC & Intent Policy

Compiled from ONE Lean 4 specification to BOTH:
- `near_intent_policy.wasm` (NEAR Protocol — gates `v1.signer` MPC Chain Signatures & Intents settlement)
- `stylus_intent_policy.wasm` (Arbitrum / Robinhood Chain — verifies identical intent bounds on destination)
-/

/-- Verify a cross-chain swap intent:
    returns `1` iff `nowTs <= deadline`, `actualOut >= minOut`, and `feeBps <= maxFeeBps <= 10000`. -/
def verifySwapIntent (minOut actualOut deadline nowTs feeBps maxFeeBps : UInt64) : UInt64 :=
  if deadline < nowTs then 0
  else if actualOut < minOut then 0
  else if maxFeeBps < feeBps then 0
  else if 10000 < maxFeeBps then 0
  else 1

/-- Formally verified NEAR Chain Signatures (`v1.signer`) MPC signing policy guardrail.
    Gates whether a NEAR contract is permitted to request an MPC signature for `dstChainId`:
    checks kill-switch (`paused == 0`), chain-domain isolation (`dstChainId == allowedChainId`),
    per-tx cap (`amount <= maxTxAmount`), overflow-safe daily cap (`dailyUsed + amount <= dailyLimit`). -/
def canSignMpcTx (dstChainId allowedChainId amount maxTxAmount dailyUsed dailyLimit paused : UInt64) : UInt64 :=
  if paused != 0 then 0
  else if dstChainId != allowedChainId then 0
  else if maxTxAmount < amount then 0
  else
    let newDaily := dailyUsed + amount
    if newDaily < dailyUsed then 0
    else if newDaily <= dailyLimit then 1
    else 0

/-- Multi-domain MPC signing policy guardrail for BOTH ECDSA (`domainId = 0`, Arbitrum/EVM/BTC)
    and EdDSA (`domainId = 1`, Solana/Stellar). Enforces `allowedDomainMask` bitmask and
    per-domain chain isolation (`allowedEcdsaChain` vs `allowedEddsaChain`). -/
def canSignMpcDomainTx
    (dstChainId allowedEcdsaChain allowedEddsaChain domainId allowedDomainMask amount maxTxAmount dailyUsed dailyLimit paused : UInt64) : UInt64 :=
  if paused != 0 then 0
  else if 1 < domainId then 0
  else if (allowedDomainMask &&& (1 <<< domainId)) == 0 then 0
  else
    let expectedChain := if domainId == 0 then allowedEcdsaChain else allowedEddsaChain
    if dstChainId != expectedChain then 0
    else if maxTxAmount < amount then 0
    else
      let newDaily := dailyUsed + amount
      if newDaily < dailyUsed then 0
      else if newDaily <= dailyLimit then 1
      else 0

/-- Solver fee amount `floor(actualOut * feeBps / 10000)` (clamped if `feeBps > 10000`). -/
def solverFeeAmount (actualOut feeBps : UInt64) : UInt64 :=
  if 10000 < feeBps then actualOut
  else mulDivDown actualOut feeBps 10000

/-- Net user payout `actualOut - solverFeeAmount(actualOut, feeBps)`. -/
def solverNetPayout (actualOut feeBps : UInt64) : UInt64 :=
  let fee := solverFeeAmount actualOut feeBps
  if fee <= actualOut then actualOut - fee else 0

/-- Auto-rolling window helper: returns `0` if `nowSec >= windowStart + windowSec` (overflow-safe),
    otherwise returns current `dailyUsed`. Used by `near_mpc_guard.wasm` for 24h (`86400s`) rolling caps. -/
def effectiveDailyUsed (dailyUsed windowStart nowSec windowSec : UInt64) : UInt64 :=
  let windowEnd := windowStart + windowSec
  if windowEnd < windowStart then dailyUsed
  else if windowEnd <= nowSec then 0
  else dailyUsed

/-! ### Formal NEAR Intents & MPC Policy Proofs (Zero `sorry`) -/

theorem verifySwapIntent_expired_zero (minOut actualOut deadline nowTs feeBps maxFeeBps : UInt64)
    (hExp : deadline < nowTs) :
    verifySwapIntent minOut actualOut deadline nowTs feeBps maxFeeBps = 0 := by
  simp [verifySwapIntent, hExp]

theorem verifySwapIntent_slippage_zero (minOut actualOut deadline nowTs feeBps maxFeeBps : UInt64)
    (hSlip : actualOut < minOut) :
    verifySwapIntent minOut actualOut deadline nowTs feeBps maxFeeBps = 0 := by
  simp [verifySwapIntent, hSlip]

theorem verifySwapIntent_fee_exceeded_zero (minOut actualOut deadline nowTs feeBps maxFeeBps : UInt64)
    (hFee : maxFeeBps < feeBps) :
    verifySwapIntent minOut actualOut deadline nowTs feeBps maxFeeBps = 0 := by
  simp [verifySwapIntent, hFee]

theorem canSignMpcTx_paused_zero (d a amt maxA du dl p : UInt64) (hp : p != 0) :
    canSignMpcTx d a amt maxA du dl p = 0 := by
  simp [canSignMpcTx, hp]

theorem canSignMpcTx_wrong_chain_zero (d a amt maxA du dl p : UInt64) (hne : d != a) :
    canSignMpcTx d a amt maxA du dl p = 0 := by
  simp [canSignMpcTx, hne]

theorem canSignMpcTx_exceeds_tx_cap_zero (d a amt maxA du dl p : UInt64) (hcap : maxA < amt) :
    canSignMpcTx d a amt maxA du dl p = 0 := by
  simp [canSignMpcTx, hcap]

theorem effectiveDailyUsed_expired_zero (du ws now w : UInt64)
    (hNoWrap : ¬ (ws + w < ws)) (hExp : ws + w <= now) :
    effectiveDailyUsed du ws now w = 0 := by
  simp [effectiveDailyUsed, hNoWrap, hExp]

theorem effectiveDailyUsed_active_eq (du ws now w : UInt64)
    (hNoWrap : ¬ (ws + w < ws)) (hActive : ¬ (ws + w <= now)) :
    effectiveDailyUsed du ws now w = du := by
  simp [effectiveDailyUsed, hNoWrap, hActive]

theorem canSignMpcDomainTx_invalid_domain_zero
    (d ec ed dom mask amt maxA du dl p : UInt64) (hDom : 1 < dom) :
    canSignMpcDomainTx d ec ed dom mask amt maxA du dl p = 0 := by
  simp [canSignMpcDomainTx, hDom]

theorem canSignMpcDomainTx_domain_disabled_zero
    (d ec ed dom mask amt maxA du dl p : UInt64) (hOff : (mask &&& (1 <<< dom)) == 0) :
    canSignMpcDomainTx d ec ed dom mask amt maxA du dl p = 0 := by
  simp [canSignMpcDomainTx, hOff]

def abiMethods : List AbiMethod := [
  { name := "verifySwapIntent", selector := 0x1e410001,
    params := [("minOut", .uint256), ("actualOut", .uint256), ("deadline", .uint256),
               ("nowTs", .uint256), ("feeBps", .uint256), ("maxFeeBps", .uint256)],
    returns := [.uint256], isView := true },
  { name := "canSignMpcTx", selector := 0x1e410002,
    params := [("dstChainId", .uint256), ("allowedChainId", .uint256), ("amount", .uint256),
               ("maxTxAmount", .uint256), ("dailyUsed", .uint256), ("dailyLimit", .uint256),
               ("paused", .uint256)],
    returns := [.uint256], isView := true },
  { name := "solverFeeAmount", selector := 0x1e410003,
    params := [("actualOut", .uint256), ("feeBps", .uint256)],
    returns := [.uint256], isView := true },
  { name := "solverNetPayout", selector := 0x1e410004,
    params := [("actualOut", .uint256), ("feeBps", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.NearIntents.IntentPolicy
