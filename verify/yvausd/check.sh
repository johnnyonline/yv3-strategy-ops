#!/usr/bin/env bash
# Check a verification that `submit.sh` sent. The GUID is the "result" it printed.
# Usage: ETHERSCAN_API_KEY=... ./check.sh <chain id> <guid>
set -euo pipefail

curl -s "https://api.etherscan.io/v2/api?chainid=$1" \
  -d "apikey=$ETHERSCAN_API_KEY" \
  -d "module=contract" \
  -d "action=checkverifystatus" \
  -d "guid=$2"
echo
