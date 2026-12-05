# Orbit Airship — Zero-Fork Verified Precompile Pack for Arbitrum Orbit

Deploy formally verified crypto, RWA, and risk precompiles onto any **Arbitrum Orbit L2/L3** without forking Nitro/Geth.

## Why Orbit Airship?
- **Zero Nitro Fork:** Standard Stylus `0xEFF00000` + Brotli contracts (`294 B – 3,382 B`, all < 14% of the 24 KB limit).
- **DoS-Resistant by Construction:** Zero heap allocation, zero LLVM runtime bloat, statically bounded loops (`Helium/Analysis/InkBounds.lean`).
- **Cryptographic Attestation:** Every precompile ships with its deterministic Keccak-256 WASM hash & `0xEFF00000` payload hash in `orbit_genesis_pack.json`.

## Generate Your Orbit Genesis Pack

```bash
python3 scripts/helium.py build
python3 scripts/helium.py orbit-pack
```

This emits [`orbit_genesis_pack.json`](orbit_genesis_pack.json) containing all 6 verified system precompiles:
1. **`p256_passkey.wasm`** (2,123 B Brotli) — Drop-in RIP-7212 WebAuthn Passkey verifier
2. **`ed25519_precompile.wasm`** (3,382 B Brotli) — Full RFC 8032 Ed25519 (SHA-512 + point decompression)
3. **`perps_risk_engine.wasm`** (1,363 B Brotli) — Perps margin, liquidation solvency & CLOB fill matching
4. **`robinhood_stock_guard.wasm`** (1,176 B Brotli) — 1:1 RWA custody, Chainlink LULD oracle & dividend math
5. **`poseidon.wasm`** (1,094 B Brotli) — Goldilocks ZK hash
6. **`stylus_cpi_router.wasm`** (294 B Brotli) — Minimal `call_contract` + `read_return_data` CPI proxy
