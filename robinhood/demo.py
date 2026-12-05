#!/usr/bin/env python3
"""Comprehensive Robinhood Chain (Arbitrum Orbit) Ecosystem Demo Runner."""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(cmd, cwd=ROOT):
    print(f"\n$ {' '.join(cmd)}")
    res = subprocess.run(cmd, cwd=cwd, text=True)
    if res.returncode != 0:
        sys.exit(res.returncode)


def main():
    print("=== Helium Airship × Robinhood Chain Ecosystem Demo ===")
    print("1. Auditing Lean 4 theorems (0 sorry, 0 custom axioms)...")
    run(["lake", "env", "lean", "--run", "scripts/check_axioms.lean"])

    print("\n2. Verifying Robinhood StockGuard Stylus WASM (< 24 KB Brotli)...")
    out = subprocess.check_output(
        [
            "cargo", "run", "--quiet", "--bin", "helium_verify", "--",
            "--wasm", "../build/robinhood_stock_guard.wasm",
            "--name", "RobinhoodStockGuard",
        ],
        cwd=ROOT / "runner",
        text=True,
    )
    print(out.strip())
    att = json.loads(out)
    assert att["wasm_valid"] and att["within_24kb_limit"]

    print("\n3. Executing end-to-end Wasmtime scenarios (Custody Cap, LULD Oracle, LTV, Dividends, Splits)...")
    run(["cargo", "test", "--test", "robinhood_airship"], cwd=ROOT / "runner")

    print("\n4. Executing Kit 1 Passkey P-256 & Cross-Chain Intent Policy parity tests...")
    run(["cargo", "test", "--test", "kit1_crypto", "--test", "near_intents_airship"], cwd=ROOT / "runner")

    print("\n✅ All Robinhood Chain ecosystem checks passed!")


if __name__ == "__main__":
    main()
