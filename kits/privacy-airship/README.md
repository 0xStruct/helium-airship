# Airship 5: ZK / Privacy Airship

> **Formally verified Goldilocks Poseidon Merkle inclusion & domain-separated nullifier replay guard (`contracts/Privacy/NullifierVerifier.lean`) compiled from Lean 4 to Arbitrum Stylus (`build/privacy_nullifier.wasm`).**

---

## Why Privacy Airship?
Compliant privacy pools, shielded vaults, and ZK rollup bridges need two guarantees that are notoriously easy to misimplement in Solidity/Rust:
1. **Domain-Separated Nullifier Derivation:** `H(secret, H(leafIndex, domainTag))` prevents cross-pool or cross-chain nullifier collisions.
2. **Double-Spend & Merkle Root Isolation:** `canSpendNullifier` is **mathematically proved** (0 `sorry`, 0 custom axioms) to return `0` whenever `alreadySpent != 0`, the nullifier mismatches, or the 2-level Poseidon Merkle root mismatches.

## Verified Entrypoints (`IPrivacyNullifier.sol`)
- `computeNullifier(secret, leafIndex, domainTag)` (`0x7a010001`)
- `verifyMerklePath2(leaf, sib0, dir0, sib1, dir1, expectedRoot)` (`0x7a010002`)
- `canSpendNullifier(secret, leafIndex, domainTag, expectedNullifier, alreadySpent, sib0, dir0, sib1, dir1, expectedRoot)` (`0x7a010003`)

## Run & Verify
```bash
lake build Privacy.NullifierVerifier Contracts
lake env lean --run scripts/check_axioms.lean
cd runner && cargo test --test privacy_airship
```
