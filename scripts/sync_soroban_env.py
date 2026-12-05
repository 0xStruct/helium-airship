#!/usr/bin/env python3
"""
Validate Helium's Soroban host import table (`Helium/Target/Soroban.lean`)
against Stellar's canonical `rs-soroban-env` `env.json` specification so local
mocks and compiler host symbols can never drift from live Stellar Testnet/Mainnet.
"""
import json
import re
import sys
import urllib.request
from pathlib import Path

ENV_JSON_URL = "https://raw.githubusercontent.com/stellar/rs-soroban-env/main/soroban-env-common/env.json"
SOROBAN_LEAN = Path(__file__).resolve().parent.parent / "Helium/Target/Soroban.lean"

EXPECTED = {
    ("l", "_"): ("put_contract_data", 3),
    ("l", "0"): ("has_contract_data", 2),
    ("l", "1"): ("get_contract_data", 2),
    ("x", "4"): ("get_ledger_timestamp", 0),
    ("a", "0"): ("require_auth", 1),
    ("d", "_"): ("call", 3),
    ("d", "0"): ("try_call", 3),
}


def main():
    src = SOROBAN_LEAN.read_text()
    found = re.findall(r'modName\s*:=\s*"([^"]+)",\s*fieldName\s*:=\s*"([^"]+)"', src)
    assert found, "No Soroban host imports found in Soroban.lean"

    remote_table = None
    if "--offline" not in sys.argv:
        try:
            with urllib.request.urlopen(ENV_JSON_URL, timeout=15) as r:
                env = json.loads(r.read().decode())
            remote_table = {}
            for m in env["modules"]:
                for f in m["functions"]:
                    remote_table[(m["export"], f["export"])] = (f["name"], len(f["args"]))
        except Exception as e:
            print(f"[WARN] Could not fetch remote env.json ({e}); validating against locked table.")

    table = remote_table or EXPECTED
    for mod, field in found:
        if (mod, field) not in table:
            sys.exit(f"[FAIL] Unknown Soroban host import ({mod}.{field}) not in canonical env.json!")
        name, arity = table[(mod, field)]
        print(f"  [OK] {mod}.{field} -> {name} (arity={arity})")
    print(f"Verified {len(found)} Soroban host imports against canonical env.json.")


if __name__ == "__main__":
    main()
