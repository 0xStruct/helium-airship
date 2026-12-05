# Helium Airship — Live Testnet Deployments

All binaries below were compiled directly from Lean 4 by **Helium Airship** (zero LLVM, zero `sorry`, 92 audited theorems) and verified on public testnets.

---

## 1. NEAR Testnet (`near_circuit_breaker.wasm` — 2,635 B)

| Field | Value |
| :--- | :--- |
| **Account / Contract** | `helium-airship-01.testnet` |
| **Code Hash** | `137nz1uAEXjKa73MM9ub2qxasYDAgAiBVCDoJbTLL2Cu` |
| **Deploy TX** | [`BtMtP2BjLeSkH48cB6VKoa6yftvYUeKg5zMfV2QYi97g`](https://explorer.testnet.near.org/transactions/BtMtP2BjLeSkH48cB6VKoa6yftvYUeKg5zMfV2QYi97g) (`0.774 Tgas` / `0.0000774 NEAR`) |
| **Live Read Test** | `global_supply()` → `0` |
| **Live Stateful TX (`set_limits`)** | [`2zVgFvLmC3LEum1ekZPWiGApTmikEycyPCgUZgVnHyvT`](https://explorer.testnet.near.org/transactions/2zVgFvLmC3LEum1ekZPWiGApTmikEycyPCgUZgVnHyvT) (`1.9 Tgas` / `0.0001815 NEAR`) |

### 1b. NEAR Testnet — NEAR Intents Policy (`near_intent_policy.wasm` — 1,770 B)

| Field | Value |
| :--- | :--- |
| **Account / Contract** | `intent.helium-airship-01.testnet` |
| **Code Hash** | `GFipLbKtMt3qQePYeG7m9SWSHdMvA9jGo5vY86SB9KFN` |
| **Deploy TX** | [`D7c791K9Z7p5E6mXNRFD7A9zAD7YFcyQA3H1uA2e7U83`](https://explorer.testnet.near.org/transactions/D7c791K9Z7p5E6mXNRFD7A9zAD7YFcyQA3H1uA2e7U83) (`0.713 Tgas` / `0.0000712 NEAR`) |
| **Live Read Tests** | `verify_swap_intent(valid) → 1`, `verify_swap_intent(slip) → 0`, `can_sign_mpc_tx(valid) → 1`, `can_sign_mpc_tx(paused) → 0`, `solver_fee_amount(100000, 30) → 300`, `solver_net_payout(100000, 30) → 99700` |

### 1c. NEAR Testnet — Stateful Chain Signatures `v1.signer` MPC Guard (`near_mpc_guard.wasm` — 2,305 B)

| Field | Value |
| :--- | :--- |
| **Account / Contract** | `mpc.helium-airship-01.testnet` |
| **Code Hash (v2: 24h auto-roll + replay guard)** | `2TUqadYQzuiRAtgXqE7Kc6taN79e6hRE8cKrfCLTsEvd` |
| **Deploy TX (v2)** | [`6T4oedVZ32BUUVrSJEcnHzy8ZSzxR6PRXUYgrk2bBtd8`](https://explorer.testnet.near.org/transactions/6T4oedVZ32BUUVrSJEcnHzy8ZSzxR6PRXUYgrk2bBtd8) (`0.751 Tgas` / `0.0000750 NEAR`) |
| **Live `configure_policy` TX** | [`FSeT9z75j2uq5SpnrdsFpTpmecweto2CS2PzsF7Mebz4`](https://explorer.testnet.near.org/transactions/FSeT9z75j2uq5SpnrdsFpTpmecweto2CS2PzsF7Mebz4) (`1.9 Tgas`, `allowedChainId=42161`, `maxTx=1000`, `dailyLimit=5000`, `signer=v1.signer-prod.testnet`) |
| **Live `v1.signer-prod.testnet` MPC Threshold Signature TX** | [`Ax2Y2k1gJ23Y2DiyK2oru3Ggat5Gucri3QpUL83jt2uM`](https://explorer.testnet.near.org/transactions/Ax2Y2k1gJ23Y2DiyK2oru3Ggat5Gucri3QpUL83jt2uM) (`11.4 Tgas` / `0.00109 NEAR`) |
| **Derived Arbitrum EVM Address (`path="arb-vault"`)** | `0x05b9e8cf899375a3091d217414dfeb776fb78e9a` (ECDSA equation `s^-1*(z*G + r*Q).x == r` verified `True`) |

---

## 2. Stellar Soroban Testnet (`soroban_circuit_breaker.wasm` — 1,960 B)

| Field | Value |
| :--- | :--- |
| **Contract ID** | [`CCCZTSFRBWTYKUHGLGH2V4FC5PCUPMZTCF6IAQ6R4OWHPXRS6QRYYWE5`](https://lab.stellar.org/r/testnet/contract/CCCZTSFRBWTYKUHGLGH2V4FC5PCUPMZTCF6IAQ6R4OWHPXRS6QRYYWE5) |
| **WASM Hash** | `2ac4f8ec486712b783409de0fc364bd310b791770b14ce30bf419ff526d09b46` |
| **Deploy TX** | [`acf61ca2be32dd4bbcc3b44b7167002c0cfd5c070076f099244bfab6feda6bd1`](https://stellar.expert/explorer/testnet/tx/acf61ca2be32dd4bbcc3b44b7167002c0cfd5c070076f099244bfab6feda6bd1) |
| **Live Read Test** | `global_supply()` → `0` |
| **XDR Custom Sections** | `contractenvmetav0` (Protocol 21) + `contractspecv0` (8 typed functions) |

### 2b. Stellar Soroban Testnet (`soroban_math.wasm` — 3,493 B)

| Field | Value |
| :--- | :--- |
| **Contract ID** | [`CDI7CY6JTFXW7YQTQR6W2KDMNTLNZH45NCSFRKNBWE27US7W4NLBK73S`](https://lab.stellar.org/r/testnet/contract/CDI7CY6JTFXW7YQTQR6W2KDMNTLNZH45NCSFRKNBWE27US7W4NLBK73S) |
| **WASM Hash** | `ef6b98d7d10de950a660a539099a6f749ea4b5ed128ba19948f697329649e401` |
| **Deploy TX** | [`fa79569fd77443d1f87f0e0c9656f7f22ba0efb2353ead771bad4fe888bba560`](https://stellar.expert/explorer/testnet/tx/fa79569fd77443d1f87f0e0c9656f7f22ba0efb2353ead771bad4fe888bba560) |
| **Live Read Test** | `get_amount_out(1000, 100000, 100000, 30)` → `987` |
| **XDR Custom Sections** | `contractenvmetav0` (Protocol 21) + `contractspecv0` (`convert_to_shares`, `get_amount_out`) |

---

## 3. Arbitrum Sepolia (Stylus `0xEFF00000` + Brotli)

Deployer: [`0x2d92b09531335cf41a0139f6ab529762932de7fb`](https://sepolia.arbiscan.io/address/0x2d92b09531335cf41a0139f6ab529762932de7fb)

> **Note on Stylus Activation:** As of deployment, the Arbitrum Security Council has temporarily paused new `ArbWasm` activations on Arbitrum Sepolia (`activation gas charge = UINT64_MAX`). All 5 Stylus `0xEFF00000` + Brotli contracts are deployed on-chain, 100% bit-for-bit verified via `eth_getCode` + `helium_verify --onchain-hex`, and ready for one-command `cargo stylus activate --address <addr>` once activations resume.

| Contract | On-Chain Size (`0xEFF00000` + Brotli) | Deploy Gas (Cost) | Contract Address | Deploy TX |
| :--- | :---: | :---: | :--- | :--- |
| **`amm_math`** | 1,621 B | 403,605 (`0.000040 ETH`) | [`0x36a8aaa0672c3b81824f9e356d1d49e580c19a37`](https://sepolia.arbiscan.io/address/0x36a8aaa0672c3b81824f9e356d1d49e580c19a37) | [`0xe6ec0e...87d352`](https://sepolia.arbiscan.io/tx/0xe6ec0e8a613282607f73955b253ab99103b32d4ffcba49b511ea6c2e2c87d352) |
| **`vault_math`** | 1,010 B | 271,496 (`0.000027 ETH`) | [`0xf3e717668f2fb470e2c06f040958b7a50211b8a3`](https://sepolia.arbiscan.io/address/0xf3e717668f2fb470e2c06f040958b7a50211b8a3) | [`0xa8af0a...0a2c5e`](https://sepolia.arbiscan.io/tx/0xa8af0a431bea1bdacd1c2f3e227b4b8721457c86c792234157e3da9b180a2c5e) |
| **`circuit_breaker`** | 925 B | 253,161 (`0.000025 ETH`) | [`0xcad1778576c60972f051e10d79e16111d7a0c4d5`](https://sepolia.arbiscan.io/address/0xcad1778576c60972f051e10d79e16111d7a0c4d5) | [`0xd1ad7d...b2c177`](https://sepolia.arbiscan.io/tx/0xd1ad7d2bb82a5c729553d78b8f80b9b61432976d244b6c81ec4aea7681b2c177) |
| **`poseidon`** | 1,098 B | 290,516 (`0.000029 ETH`) | [`0xd63f393c9853af4679ff4c99339a0d614e50ae04`](https://sepolia.arbiscan.io/address/0xd63f393c9853af4679ff4c99339a0d614e50ae04) | [`0x349387...6e0395`](https://sepolia.arbiscan.io/tx/0x34938774e5e9bda6181be19d3b9475874af1b4026d93fb2475785957736e0395) |
| **`field25519`** | 699 B | 204,276 (`0.000020 ETH`) | [`0xbd450cd08429eaa96ea5c09e75c2557077db631b`](https://sepolia.arbiscan.io/address/0xbd450cd08429eaa96ea5c09e75c2557077db631b) | [`0x4f7950...8dfdfa`](https://sepolia.arbiscan.io/tx/0x4f795053c0b4b64054c32d4457bb3373881f42693dbfe305a6a44af06a8dfdfa) |
| **`ed25519_precompile` (Kit 1 v1 eq)** | 1,546 B | 387,386 (`0.000039 ETH`) | [`0xe0c0489dcaa0a8fb368e5a9cdadeb8862e24c489`](https://sepolia.arbiscan.io/address/0xe0c0489dcaa0a8fb368e5a9cdadeb8862e24c489) | [`0xd4000a...124899`](https://sepolia.arbiscan.io/tx/0xd4000aeac0fb9a3e086be98babeef1b299571a3485c42668f31ce1ad6d124899) |
| **`ed25519_precompile` (Kit 1 RFC 8032)** | 3,386 B | 785,289 (`0.000079 ETH`) | [`0x1662c3563c74f435cf5053f63c2d1ad4237207bb`](https://sepolia.arbiscan.io/address/0x1662c3563c74f435cf5053f63c2d1ad4237207bb) | [`0x647f56...214494`](https://sepolia.arbiscan.io/tx/0x647f566f8dcc04bea97db13f874c1f2627c8fcb210bb55ae90fdc87576214494) |
| **`p256_passkey` (Kit 1 RIP-7212)** | 2,127 B | 513,042 (`0.000051 ETH`) | [`0xff112480b7b82c4e38c8ce7c60d2e59d70739006`](https://sepolia.arbiscan.io/address/0xff112480b7b82c4e38c8ce7c60d2e59d70739006) | [`0x9e545b...7fdcc8`](https://sepolia.arbiscan.io/tx/0x9e545b6349ff9ba0346f4599246ead05b026fb1cd5a5d9301559e0ed4b7fdcc8) |
| **`perps_risk_engine` (Kit 2)** | 1,367 B | 348,735 (`0.000035 ETH`) | [`0x8dabde41bae145ff0793e0c06d8daafa6230eefb`](https://sepolia.arbiscan.io/address/0x8dabde41bae145ff0793e0c06d8daafa6230eefb) | [`0x6b4962...59154`](https://sepolia.arbiscan.io/tx/0x6b496259edd9cc968d303aa5d6c2ef6ce75707b9058a5484251256a5e8f59154) |
| **`stylus_cpi_router`** | 298 B | 117,574 (`0.000012 ETH`) | [`0x0036a5ffc933b6cb5c420d430596d33fc0ad3174`](https://sepolia.arbiscan.io/address/0x0036a5ffc933b6cb5c420d430596d33fc0ad3174) | [`0x49ff88...0d34a4`](https://sepolia.arbiscan.io/tx/0x49ff88c6b1d9e7812210ea197bf9fafb486d744f949377c0214698da5c0d34a4) |
| **`stylus_intent_policy` (Airship 4)** | 1,160 B | 303,912 (`0.000030 ETH`) | [`0x552a265a8dfe0de01ad5ca4cbb52c96ea330611f`](https://sepolia.arbiscan.io/address/0x552a265a8dfe0de01ad5ca4cbb52c96ea330611f) | [`0xb6827a...1e14c6`](https://sepolia.arbiscan.io/tx/0xb6827ac8745f3f121d023eeb7e8ab884ebcb8a6ac4233940d4baa05ffc1e14c6) |
| **`robinhood_stock_guard` (Airship 1)** | 1,180 B | 308,258 (`0.000031 ETH`) | [`0x4ae65dc9818907136c585d6b508ed9614e7d0312`](https://sepolia.arbiscan.io/address/0x4ae65dc9818907136c585d6b508ed9614e7d0312) | [`0x460071...8f994e`](https://sepolia.arbiscan.io/tx/0x4600710522778a2fe4db762e11bc9b23f5ae76de6e4b49aff7422da1208f994e) |

**Total Arbitrum Sepolia deployment cost (all 12 contracts):** `0.000418 ETH` (~`0.04458 ETH` remaining on Arbitrum Sepolia).
