#!/usr/bin/env bash
# Verify Elasticsearch health + ingestion. Usage: elastic-verify.sh [--min N] [--index PATTERN]
set -euo pipefail
cd "$(dirname "$0")/../../.."; set -a; . ./.env; set +a
min=1; idx='logs-bdl*'
while [ $# -gt 0 ]; do case "$1" in --min) min=$2; shift 2;; --index) idx=$2; shift 2;; *) exit 2;; esac; done
ES=http://127.0.0.1:9200; cu() { curl -sf -u "elastic:$ELASTIC_PASSWORD" "$@"; }
echo "== cluster health";  cu $ES/_cluster/health | python3 -c 'import sys,json;h=json.load(sys.stdin);print(h["status"],"nodes",h["number_of_nodes"])'
echo "== templates/ILM";   cu "$ES/_index_template/bdl-logs" >/dev/null && cu "$ES/_ilm/policy/bdl-logs" >/dev/null && echo "bdl-logs template + ILM present"
echo "== _count $idx"
n=$(cu "$ES/$idx/_count" | python3 -c 'import sys,json;print(json.load(sys.stdin)["count"])' 2>/dev/null || echo 0); echo "count=$n"
if [ "$n" -gt 0 ]; then echo "== latest doc"; cu "$ES/$idx/_search?size=1&sort=@timestamp:desc&_source_includes=@timestamp,message,body,service.name,host.name,attributes.*,resource.*" | python3 -m json.tool | head -30; fi
[ "$n" -ge "$min" ] && echo "PASS ($n >= $min)" || { echo "FAIL ($n < $min)"; exit 1; }
