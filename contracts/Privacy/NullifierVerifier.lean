import Crypto.Poseidon
import Helium.Stylus.Abi

namespace Contracts.Privacy.NullifierVerifier

open Contracts.Crypto.Poseidon
open Helium.Stylus

/-! ### Airship 5: ZK / Privacy Airship — Poseidon Merkle Inclusion & Nullifier Verifier

Formally verified Goldilocks Poseidon Merkle-tree inclusion & domain-separated nullifier
replay guard compiled from Lean 4 to Arbitrum Stylus (`privacy_nullifier.wasm`) and
Pure / Browser WASM.
-/

/-- Domain-separated nullifier `H(secret, H(leafIndex, domainTag))`. -/
def computeNullifier (secret leafIndex domainTag : UInt64) : UInt64 :=
  poseidonHash2 secret (poseidonHash2 leafIndex domainTag)

/-- Single Merkle step: hashes `(node, sibling)` if `dirBit == 0` or `(sibling, node)` if `dirBit != 0`. -/
def verifyMerkleStep (node sibling dirBit : UInt64) : UInt64 :=
  if dirBit == 0 then poseidonHash2 node sibling
  else poseidonHash2 sibling node

/-- 2-level Poseidon Merkle inclusion check returning `1` iff computed root equals `expectedRoot`. -/
def verifyMerklePath2 (leaf sib0 dir0 sib1 dir1 expectedRoot : UInt64) : UInt64 :=
  let n1 := verifyMerkleStep leaf sib0 dir0
  let n2 := verifyMerkleStep n1 sib1 dir1
  if n2 == expectedRoot then 1 else 0

/-- Complete private-spend / compliant-withdrawal guard:
    1. Rejects if `alreadySpent != 0` (nullifier replay guard),
    2. Checks `expectedNullifier == computeNullifier(secret, leafIndex, domainTag)`,
    3. Checks 2-level Poseidon Merkle inclusion against `expectedRoot`. -/
def canSpendNullifier
    (secret leafIndex domainTag expectedNullifier alreadySpent sib0 dir0 sib1 dir1 expectedRoot : UInt64) : UInt64 :=
  if alreadySpent != 0 then 0
  else if computeNullifier secret leafIndex domainTag != expectedNullifier then 0
  else
    let leaf := poseidonHash2 secret leafIndex
    verifyMerklePath2 leaf sib0 dir0 sib1 dir1 expectedRoot

/-! ### Formal Privacy & Nullifier Replay Proofs (Zero `sorry`) -/

theorem canSpendNullifier_spent_zero
    (sec idx dom expN spent s0 d0 s1 d1 root : UInt64) (hSpent : spent != 0) :
    canSpendNullifier sec idx dom expN spent s0 d0 s1 d1 root = 0 := by
  simp [canSpendNullifier, hSpent]

theorem canSpendNullifier_nullifier_mismatch_zero
    (sec idx dom expN spent s0 d0 s1 d1 root : UInt64)
    (hBad : computeNullifier sec idx dom != expN) :
    canSpendNullifier sec idx dom expN spent s0 d0 s1 d1 root = 0 := by
  simp [canSpendNullifier, hBad]

theorem verifyMerklePath2_mismatch_zero
    (leaf s0 d0 s1 d1 root : UInt64)
    (hNe : verifyMerkleStep (verifyMerkleStep leaf s0 d0) s1 d1 != root) :
    verifyMerklePath2 leaf s0 d0 s1 d1 root = 0 := by
  unfold verifyMerklePath2
  have hNe' : (verifyMerkleStep (verifyMerkleStep leaf s0 d0) s1 d1 == root) = false := by
    cases h : (verifyMerkleStep (verifyMerkleStep leaf s0 d0) s1 d1 == root) <;> simp_all
  simp [hNe']

theorem verifyMerkleStep_left_comm (node sibling : UInt64) :
    verifyMerkleStep node sibling 0 = poseidonHash2 node sibling := by
  simp [verifyMerkleStep]

def abiMethods : List AbiMethod := [
  { name := "computeNullifier", selector := 0x7a010001,
    params := [("secret", .uint256), ("leafIndex", .uint256), ("domainTag", .uint256)],
    returns := [.uint256], isView := true },
  { name := "verifyMerklePath2", selector := 0x7a010002,
    params := [("leaf", .uint256), ("sib0", .uint256), ("dir0", .uint256),
               ("sib1", .uint256), ("dir1", .uint256), ("expectedRoot", .uint256)],
    returns := [.uint256], isView := true },
  { name := "canSpendNullifier", selector := 0x7a010003,
    params := [("secret", .uint256), ("leafIndex", .uint256), ("domainTag", .uint256),
               ("expectedNullifier", .uint256), ("alreadySpent", .uint256),
               ("sib0", .uint256), ("dir0", .uint256), ("sib1", .uint256),
               ("dir1", .uint256), ("expectedRoot", .uint256)],
    returns := [.uint256], isView := true }
]

end Contracts.Privacy.NullifierVerifier
