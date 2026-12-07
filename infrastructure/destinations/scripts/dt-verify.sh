#!/usr/bin/env bash
# Verify logs arrive in Dynatrace (classic Logs API v2; token scope logs.read). Usage: dt-verify.sh [--query 'bdl'] [--min N]
set -euo pipefail
cd "$(dirname "$0")/../../.."; set -a; . ./.env; set +a
: "${DT_ENV_ID:?DT_ENV_ID unset}" "${DT_API_TOKEN:?DT_API_TOKEN unset}"
q='"bdl"'; min=1
while [ $# -gt 0 ]; do case "$1" in --query) q=$2; shift 2;; --min) min=$2; shift 2;; *) exit 2;; esac; done
n=$(curl -sf -G "https://${DT_ENV_ID}.live.dynatrace.com/api/v2/logs/search" -H "Authorization: Api-Token $DT_API_TOKEN" \
  --data-urlencode "query=$q" --data-urlencode "from=now-1h" --data-urlencode limit=100 \
  | python3 -c 'import sys,json;print(len(json.load(sys.stdin).get("results",[])))')
echo "dt logs matching $q (last 1h, max 100): $n"
[ "$n" -ge "$min" ] && echo PASS || { echo FAIL; exit 1; }
