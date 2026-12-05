#!/usr/bin/env python3
"""
Helium Airship Unified CLI (`scripts/helium.py`)
Single entrypoint for building, auditing, verifying, testing, and deploying
formally verified Lean 4 -> Multi-WASM contracts across Arbitrum Stylus, NEAR, and Stellar Soroban.
"""
import argparse
import json
import os
import subprocess
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LAKE = Path.home() / ".elan/toolchains/leanprover--lean4---v4.14.0/bin/lake"
CARGO = Path.home() / ".cargo/bin/cargo"
NEAR_BIN = Path.home() / ".cargo/bin/near"
STELLAR_BIN = Path("/opt/homebrew/bin/stellar")
VERIFY_BIN = ROOT / "runner/target/debug/helium_verify"


def run(cmd, cwd=ROOT, check=True):
    print(f"$ {' '.join(str(c) for c in cmd)}")
    res = subprocess.run([str(c) for c in cmd], cwd=str(cwd))
    if check and res.returncode != 0:
        sys.exit(res.returncode)
    return res.returncode


def cmd_build(_args):
    run([LAKE, "build", "Helium", "Contracts"])
    run([LAKE, "env", "lean", "--run", "Main.lean", "build"])


def cmd_audit(_args):
    run([LAKE, "env", "lean", "--run", "scripts/check_axioms.lean"])


def cmd_test(_args):
    run([CARGO, "test"], cwd=ROOT / "runner")


def cmd_verify(args):
    wasm = Path(args.wasm)
    if not wasm.is_absolute():
        wasm = ROOT / wasm
    cmd = [VERIFY_BIN, "--wasm", wasm, "--name", args.name or wasm.stem]
    if args.onchain_hex:
        cmd += ["--onchain-hex", args.onchain_hex]
    run(cmd)


def cmd_check_activation(args):
    rpc = args.rpc or "https://sepolia-rollup.arbitrum.io/rpc"
    # ArbWasm precompile (0x71) -> stylusVersion() selector 0x73322452 or check via RPC
    body = json.dumps({
        "jsonrpc": "2.0", "id": 1, "method": "eth_call",
        "params": [{"to": "0x0000000000000000000000000000000000000071", "data": "0x73322452"}, "latest"]
    }).encode()
    req = urllib.request.Request(rpc, data=body, headers={"Content-Type": "application/json", "User-Agent": "helium-airship/0.1"})
    with urllib.request.urlopen(req, timeout=15) as r:
        res = json.loads(r.read().decode())
    print(f"ArbWasm stylusVersion() on {rpc}: {res}")


def cmd_deploy(args):
    wasm = Path(args.wasm)
    if not wasm.is_absolute():
        wasm = ROOT / wasm
    if args.chain == "near":
        if not args.account:
            sys.exit("--account <id.testnet> is required for NEAR deploy")
        run([
            NEAR_BIN, "contract", "deploy", args.account,
            "use-file", wasm, "without-init-call",
            "network-config", args.network,
            "sign-with-legacy-keychain", "send"
        ])
    elif args.chain == "soroban":
        source = args.account or "helium-testnet"
        run([
            STELLAR_BIN, "contract", "deploy",
            "--wasm", wasm, "--source", source, "--network", args.network
        ])
    elif args.chain == "stylus":
        print("Use `cargo stylus deploy --wasm-file <wasm>` when ArbWasm activation is unpaused,")
        print("or `helium_verify --wasm <wasm> --emit-stylus-hex` for raw 0xEFF00000 CREATE deployment.")
    else:
        sys.exit(f"Unsupported chain: {args.chain}")


def main():
    p = argparse.ArgumentParser(prog="helium", description="Helium Airship Multi-WASM CLI")
    sub = p.add_subparsers(dest="cmd", required=True)

    sub.add_parser("build", help="Compile Lean 4 proofs & emit all Multi-WASM artifacts")
    sub.add_parser("audit", help="Run zero-sorry & standard-axiom audit across all theorems")
    sub.add_parser("test", help="Run Rust/Wasmtime differential & cross-chain test suites")

    pv = sub.add_parser("verify", help="Validate WASM & compute Stylus 0xEFF00000 Brotli attestation")
    pv.add_argument("--wasm", required=True)
    pv.add_argument("--name", default=None)
    pv.add_argument("--onchain-hex", default=None)

    pa = sub.add_parser("check-activation", help="Query ArbWasm precompile status on Arbitrum RPC")
    pa.add_argument("--rpc", default=None)

    pd = sub.add_parser("deploy", help="Deploy a compiled WASM binary to NEAR, Soroban, or Stylus")
    pd.add_argument("--chain", choices=["stylus", "near", "soroban"], required=True)
    pd.add_argument("--wasm", required=True)
    pd.add_argument("--account", default=None)
    pd.add_argument("--network", default="testnet")

    args = p.parse_args()
    {
        "build": cmd_build,
        "audit": cmd_audit,
        "test": cmd_test,
        "verify": cmd_verify,
        "check-activation": cmd_check_activation,
        "deploy": cmd_deploy,
    }[args.cmd](args)


if __name__ == "__main__":
    main()
