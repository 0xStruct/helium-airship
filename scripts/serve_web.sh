#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo "Serving Helium Web Showcase at http://127.0.0.1:8080/web/"
python3 -m http.server 8080
