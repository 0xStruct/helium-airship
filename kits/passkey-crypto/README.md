# Helium Airship — Kit 1: Verified Passkey & Bridge Crypto

Drop-in, formally verified 256-bit elliptic-curve precompiles compiled from Lean 4 → minimal Arbitrum Stylus WASM (zero LLVM, zero `sorry`).

## Included Precompiles

| Contract | Raw WASM | Brotli Size | Stylus Limit | Functions |
| :--- | :---: | :---: | :---: | :--- |
| **`build/ed25519_precompile.wasm`** | 4,661 B | **1,542 B** | 6.3% | `isOnEd25519`, `mulMod25519`, `verifyEd25519Eq` (`[s]B == R + [h]A`) |
| **`build/p256_passkey.wasm`** | 6,052 B | **1,879 B** | 7.6% | `isOnP256`, `mulModP256`, `verifyP256Eq`, `verifyP256` (RIP-7212) |
| **`build/poseidon.wasm`** | 2,101 B | **1,094 B** | 4.5% | `poseidonHash2` (Goldilocks ZK hash) |

## Quickstart

```bash
# Build & verify all Lean 4 proofs
python3 scripts/helium.py build
python3 scripts/helium.py audit

# Run real 256-bit Ed25519 & NIST P-256 vector tests
cd runner && cargo test --test kit1_crypto
```

## Solidity Interfaces
- `build/IVerifiedEd25519.sol`
- `build/IVerifiedP256Passkey.sol`
- `build/IVerifiedPoseidon.sol`
