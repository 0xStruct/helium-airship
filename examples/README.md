# Helium Airship SDK — External Project Quickstart

Import **Helium** as a Lean 4 `lake` dependency to write formally verified protocol logic once and compile it directly to **Arbitrum Stylus** and **NEAR Protocol** WASM binaries in under 30 lines.

## 1. Add `helium` to Your `lakefile.toml`

```toml
[[require]]
name = "helium"
git = "https://github.com/0xStruct/helium-airship"
rev = "v0.3.0"
```

## 2. Write & Prove Your Contract ([QuickstartVerifier.lean](QuickstartVerifier.lean))

See [QuickstartVerifier.lean](QuickstartVerifier.lean) for a complete minimal example (`boundedDeposit` + zero-`sorry` `boundedDeposit_cap_zero` theorem + `abiMethods`).
