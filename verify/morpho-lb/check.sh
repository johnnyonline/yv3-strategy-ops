#!/usr/bin/env bash
# Check verification status of the submitted GUIDs.
# Usage: ETHERSCAN_API_KEY=... ./check.sh
set -euo pipefail

check() {
  echo "== $2"
  curl -s "https://api.etherscan.io/v2/api?chainid=1" \
    -d "apikey=$ETHERSCAN_API_KEY" \
    -d "module=contract" \
    -d "action=checkverifystatus" \
    -d "guid=$1"
  echo
}

check d1dcfimrrneiszzhmgmvnszurah6zx9whap6ccabrhlipc9m4w "wstETH 0xc7B499ce6b3ae65e5CBC077ab3f3CEE155CcC0F8"
check w9h2nudzrlapivshx2kyzcessuxrusmtqziegzrzhid5v8mjq8 "WETH   0x7079874f4659f8a093Daac6035b6c87383529B40"
