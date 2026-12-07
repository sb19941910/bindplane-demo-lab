#!/usr/bin/env bash
# Verify Splunk HEC health + ingestion via REST. Usage: splunk-verify.sh [--min N] [--send-test]
set -euo pipefail
cd "$(dirname "$0")/../../.."; set -a; . ./.env; set +a
min=1; send=0
while [ $# -gt 0 ]; do case "$1" in --min) min=$2; shift 2;; --send-test) send=1; shift;; *) exit 2;; esac; done
echo "== HEC health"; curl -sk https://127.0.0.1:8088/services/collector/health; echo
if [ $send = 1 ]; then
  echo "== direct HEC test event (bypasses Bindplane)"
  curl -sk https://127.0.0.1:8088/services/collector/event -H "Authorization: Splunk $SPLUNK_HEC_TOKEN" \
    -d "{\"index\":\"bdl_test\",\"sourcetype\":\"bdl:verify\",\"event\":\"bdl verify $(date -u +%FT%TZ)\"}"; echo; sleep 5
fi
echo "== search: index=bdl_test | stats count"
n=$(curl -sk -u "admin:$SPLUNK_PASSWORD" https://127.0.0.1:8089/services/search/jobs/export \
  -d search='search index=bdl_test | stats count' -d output_mode=json -d earliest_time=-24h \
  | python3 -c 'import sys,json
for l in sys.stdin:
    try: r=json.loads(l)
    except Exception: continue
    if "result" in r: print(r["result"]["count"]); break
else: print(0)')
echo "count=$n"
[ "$n" -ge "$min" ] && echo "PASS ($n >= $min)" || { echo "FAIL ($n < $min)"; exit 1; }
