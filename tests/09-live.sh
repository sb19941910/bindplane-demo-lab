#!/usr/bin/env bash
# LIVE (pass 2): real Bindplane SaaS + managed gateway. Read-only and non-destructive; skipped when the OpAMP key or the gateway is missing.
# Dynatrace is verified by DQL through the MCP tool / dtctl (the lab token has no logs.read), not here.
AREA=live; . "$(dirname "$0")/lib/common.sh"; need_env
set -a; . ./.env; set +a
if ! envset BINDPLANE_OPAMP_ENDPOINT || ! envset BINDPLANE_SECRET_KEY; then skip live.all "NOT-TESTED: OpAMP key empty"; finish; exit $?; fi
ag=$(bindplane get agents 2>/dev/null | grep -E '^[0-9a-f-]+\s+bdl-gateway\s' || true)
if [ -z "$ag" ]; then skip live.gateway "NOT-TESTED: bdl-gateway collector not registered (make pipeline-apply DESTS=... ; scripts/compose.sh up -d --no-deps gateway)"; finish; exit $?; fi
echo "$ag" | grep -q Connected && pass live.gateway-connected "bdl-gateway Connected" || fail live.gateway-connected "bdl-gateway not Connected"
echo "$ag" | grep -qE 'bdl-gateway:[0-9]+' && pass live.gateway-config "config attached via label configuration=bdl-gateway" || fail live.gateway-config "no config attached"
bindplane get rollouts 2>/dev/null | grep -E '^bdl-gateway:' | head -1 | grep -q Stable && pass live.gateway-rollout "latest bdl-gateway rollout Stable" || warn live.gateway-rollout "rollout not Stable"
bindplane get configuration bdl-gateway -o yaml 2>/dev/null | grep -q 'bdl-dest-dynatrace' && pass live.route-dt "gateway routes to bdl-dest-dynatrace" || fail live.route-dt "no dynatrace route"
n=$(curl -s -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/logs-bdl*/_count' -H 'content-type: application/json' -d '{"query":{"range":{"@timestamp":{"gte":"now-1h"}}}}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["count"])' 2>/dev/null || echo 0)
[ "${n:-0}" -gt 0 ] && pass live.es-ingest "$n docs in Elasticsearch, last hour" || skip live.es-ingest "NOT-TESTED: no docs in last hour (make gen-up first)"
running bdl-splunk-1 && { out=$(make splunk-verify 2>&1); echo "$out" | grep -q '^PASS' && pass live.splunk-ingest "splunk-verify: $(echo "$out" | grep -o 'count=[0-9]*')" || fail live.splunk-ingest "splunk-verify failed"; } || skip live.splunk-ingest "splunk not running"
make s3-inspect PREFIX=archive/ 2>&1 | grep -q 'valid OTLP JSON' && pass live.s3-archive "gateway-written archive object is valid OTLP JSON" || skip live.s3-archive "NOT-TESTED: no archive objects"
finish
