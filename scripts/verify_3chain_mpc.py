#!/usr/bin/env python3
"""Live 3-Chain NEAR MPC Proof-of-Execution Verifier (Arbitrum Sepolia + Stellar Testnet + Solana Devnet)."""
import json
import sys
import urllib.request

ARB_TX = "0x26b77c8d71955a8878bd7c6111899346aa7a7d53e790ab58db9f27c00adc89b6"
ARB_FROM = "0xa9761734c0437bc2161ecfe518d99fd2feb19c62"
STELLAR_TX = "164b0f30790e28cfb768dccf840f5215d25d21570f7ff9b9dcfa0390dfad9457"
STELLAR_SRC = "GB5USH6BON2A5HOTKRMHZS35DC5MZUA3XXD5XTODHXXCNO4VKYCHFEA5"
SOLANA_TX = "5RHT7sQ8yZhyFppY2rsvwnceqrGAu8kSwg7KRpanU4ZhH5H9Tqku3D8LzzB9ReMn68hUotseo9BJoHZedDxkJ5tx"
SOLANA_SIGNER = "9JFpT6NNFdHDSaXXw9tghrgpPPZi2dnpeWEvizfS92Jd"


def rpc_json(url, method, params):
    req = urllib.request.Request(
        url,
        data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
        headers={"Content-Type": "application/json", "User-Agent": "curl/8.7.1"},
    )
    return json.loads(urllib.request.urlopen(req, timeout=20).read())


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "curl/8.7.1"})
    return json.loads(urllib.request.urlopen(req, timeout=20).read())


def main():
    print("=== Helium Airship — Live 3-Chain NEAR MPC Proof-of-Execution ===")

    # 1. Arbitrum Sepolia (ECDSA domain_id=0)
    arb = rpc_json("https://sepolia-rollup.arbitrum.io/rpc", "eth_getTransactionReceipt", [ARB_TX])["result"]
    assert arb and arb["status"] == "0x1" and arb["from"].lower() == ARB_FROM.lower()
    print(f"[1/3] Arbitrum Sepolia (ECDSA):  OK | tx={ARB_TX} | from={arb['from']} | gasUsed={int(arb['gasUsed'], 16)}")

    # 2. Stellar Testnet (EdDSA domain_id=1)
    st = get_json(f"https://horizon-testnet.stellar.org/transactions/{STELLAR_TX}")
    assert st["successful"] is True and st["source_account"] == STELLAR_SRC
    print(f"[2/3] Stellar Testnet  (EdDSA):  OK | tx={STELLAR_TX} | ledger={st['ledger']} | src={st['source_account']}")

    # 3. Solana Devnet (EdDSA domain_id=1)
    sol = rpc_json(
        "https://api.devnet.solana.com",
        "getTransaction",
        [SOLANA_TX, {"encoding": "json", "maxSupportedTransactionVersion": 0}],
    )["result"]
    assert sol and sol["meta"]["err"] is None
    keys = sol["transaction"]["message"]["accountKeys"]
    assert SOLANA_SIGNER in keys
    print(f"[3/3] Solana Devnet    (EdDSA):  OK | tx={SOLANA_TX} | slot={sol['slot']} | signer={SOLANA_SIGNER}")

    print("\n✅ All 3 live cross-chain transactions signed by mpc.helium-airship-01.testnet verified on-chain!")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(f"❌ Verification failed: {e}", file=sys.stderr)
        sys.exit(1)
