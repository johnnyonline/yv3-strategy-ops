#!/usr/bin/env bash
# Verify the yvAUSD contracts on a Sourcify-style server, with the same standard JSONs as `submit.sh`.
# No API key. `vault.json` is Yearn's vault code (Vyper 0.3.7), which the Monad vault is a proxy of.
# Usage: ./sourcify.sh https://sourcify-api-monad.blockvision.org 143   (what MonadVision shows)
#        ./sourcify.sh https://sourcify.dev/server 143
#        ./sourcify.sh https://sourcify.dev/server 1
set -euo pipefail
cd "$(dirname "$0")"

SERVER=$1
CHAIN=$2
SOLC=0.8.23+commit.f704f362
LENDER=lib/tokenized-morpho-vaultv2-lender/src
OFT=lib/tokenized-cctp/src/oft

field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(eval(sys.argv[1], {"d": d}))' "$1" 2>/dev/null || true; }

verify() {
  local ADDR=$1 JSON=$2 VERSION=$3 NAME=$4 TX=${5:-}
  echo "== $NAME at $ADDR"
  local REPLY ID
  REPLY=$(python3 -c '
import json, sys
body = {"stdJsonInput": json.load(open(sys.argv[1])), "compilerVersion": sys.argv[2], "contractIdentifier": sys.argv[3]}
if sys.argv[4]:
    body["creationTransactionHash"] = sys.argv[4]
print(json.dumps(body))' "$JSON" "$VERSION" "$NAME" "$TX" |
    curl -s -X POST -H "content-type: application/json" --data-binary @- "$SERVER/v2/verify/$CHAIN/$ADDR")
  ID=$(echo "$REPLY" | field 'd["verificationId"]')
  if [ -z "$ID" ]; then
    echo "   $REPLY"
    return
  fi
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    sleep 5
    REPLY=$(curl -s "$SERVER/v2/verify/$ID")
    if [ "$(echo "$REPLY" | field 'd["isJobCompleted"]')" = True ]; then
      echo "   $(echo "$REPLY" | field 'd.get("error") or {k: d["contract"].get(k) for k in ("match", "creationMatch", "runtimeMatch")}')"
      return
    fi
  done
  echo "   still running: $SERVER/v2/verify/$ID"
}

if [ "$CHAIN" = 1 ]; then
  verify 0xa701624c045836480019eCc7D48CA81D206CEfC5 limits.json $SOLC "$LENDER/MorphoVaultV2Limits.sol:MorphoVaultV2Limits" 0x0dcf7fa76f16857faa3dfc756fa18ac57941b96df22f6c6d4517dba8b65e8092
  verify 0xe83D21ddcA5FE9fF9e2DB2B53E9243E7655135B8 lender.json $SOLC "$LENDER/Strategy.sol:MorphoVaultV2Lender" 0x412d248551b6ce4b899efcf7b71a604266a073920ee0c461048972862eecfe07
  verify 0x7FAE93860EdfdfD2E4c5eA216B93Be5430BdD192 origin.json $SOLC "$OFT/OFTStrategy.sol:OFTStrategy" 0xa32aa8230115cb232b3a3b2755b963b260b3ebc343795aae73d5385ba3a66e88
else
  verify 0x9c37336E870b18cA94bf866c8e62B39f6a5C036E limits.json $SOLC "$LENDER/MorphoVaultV2Limits.sol:MorphoVaultV2Limits" 0xe2e102794304913a0008e06276a2fd3b37d1ebd1c48187cbcd5a19835e9ffd2e
  verify 0x41Aadc8015095F025A487a8247d8e6F734E8B9D5 lender.json $SOLC "$LENDER/Strategy.sol:MorphoVaultV2Lender" 0xe316b1fac6f85212fc5267cf245cb4838bc8e29689fbcc6abca2e6b4c55268c2
  verify 0x6eD0Ff2766EfF1fb1E05Ce537F812F174c2b5AbD remote.json $SOLC "$OFT/OFTRemoteStrategy.sol:OFTRemoteStrategy" 0xd4ce6f8a26bbec80df487f32071e0a516247bb265a473d388e57d443aa171e41
  verify 0xd8063123BBA3B480569244AE66BFE72B6c84b00d vault.json 0.3.7+commit.6020b8bb "YearnV3Vault.vy:YearnV3Vault"
fi
