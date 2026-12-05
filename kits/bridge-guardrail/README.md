# Helium Airship — Kit 3: Multi-WASM Twin Guardrail Bridge Kit

One formally verified Lean 4 `CircuitBreaker` state machine + `BridgePacket` codec compiled to **Arbitrum Stylus (925 B Brotli)**, **NEAR Protocol (2,635 B)**, and **Stellar Soroban (1,960 B)** — plus a **528 B Stylus CPI Router**.

## Proven Invariants (0 `sorry`)
- `step_preserves_inv`: Global supply never exceeds `supplyCap`, rolling window outflow never exceeds `windowLimit`.
- `replay_always_rejected`: Duplicate bridge nonces are unconditionally rejected.
- `pause_blocks_mint_and_outflow` & `unauthorized_cannot_unpause`: Admin-gated emergency pause.
- `decode_encode_packet`: Exact round-trip packet serialization across all 3 chains.

## Live Testnet Deployments
- **NEAR Testnet:** `helium-airship-01.testnet`
- **Stellar Testnet:** `CCCZTSFRBWTYKUHGLGH2V4FC5PCUPMZTCF6IAQ6R4OWHPXRS6QRYYWE5`
- **Arbitrum Sepolia:** `0xcad1778576c60972f051e10d79e16111d7a0c4d5`

## Quickstart

```bash
python3 scripts/helium.py build
cd runner && cargo test --test cross_chain_bridge_demo --test phase9_near_bridge --test phase10_soroban_full
```
