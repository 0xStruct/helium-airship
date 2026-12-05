# Security Policy — Helium Airship

## Formal Verification & Audit Scope
All safety-critical math, elliptic-curve arithmetic, risk guardrails, and WASM execution-step invariants are formally proved in **Lean 4** and audited via `scripts/check_axioms.lean`:
- **94 kernel-checked theorems · 0 `sorry` · 0 custom axioms** (only Lean's standard `[propext, Quot.sound, Classical.choice]`).
- Heap-free static memory layout (`zero_heap: true`, `bounded_loops: true`) with static ink/gas bounds computed at compile time.

## Reporting a Vulnerability
Please do **not** open public GitHub issues for security vulnerabilities in the Lean 4 compiler lowering, WasmIR emitter, or smart contract templates. Instead, contact the maintainers privately via GitHub Security Advisories (`Security` tab → `Report a vulnerability`).
