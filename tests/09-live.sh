#!/usr/bin/env bash
# LIVE (pass 2): real Bindplane SaaS + managed gateway. Read-only and non-destructive; skipped when the OpAMP key or the gateway is missing.
# Dynatrace is verified by DQL through the MCP tool / dtctl (the lab token has no logs.read), not here.
AREA=live; . "$(dirname "$0")/lib/common.sh"; need_env
set -a; . ./.env; set +a
if ! envset BINDPLANE_OPAMP_ENDPOINT || ! envset BINDPLANE_SECRET_KEY; then skip live.all "NOT-TESTED: OpAMP key empty"; finish; exit $?; fi
gwc=$(bindplane get collectors -l gateway=bdl-gateway --limit 50 2>/dev/null | grep -E '\sbdl-gateway-[12]\s' || true)
if [ -z "$gwc" ]; then skip live.gateway "NOT-TESTED: no collector with label gateway=bdl-gateway (make pipeline-apply; make up)"; finish; exit $?; fi
if ! echo "$gwc" | grep -q Connected; then skip live.gateway "NOT-TESTED: gateway collectors registered but stack is down (make up)"; finish; exit $?; fi
[ "$(echo "$gwc" | grep -c Connected)" -ge 2 ] && pass live.gateway-members "Gateway bdl-gateway has 2 Connected collectors" || fail live.gateway-members "fewer than 2 gateway collectors Connected"
echo "$gwc" | grep -qE 'bdl-gateway:[0-9]+' && pass live.gateway-config "config bdl-gateway runs on members (assigned by the Gateway resource)" || fail live.gateway-config "no config attached"
bindplane get gateways 2>/dev/null | grep -q '^bdl-gateway' && pass live.gateway-resource "bindplane get gateways lists bdl-gateway" || fail live.gateway-resource "Gateway resource missing"
fm=$(bindplane get collectors -l lab=bindplane-demo-lab --limit 100 2>/dev/null | grep -cE 'bdl-fleet-[a-z]+-[0-9]+\s+\S+\s+Connected\s+bdl-fleet-' || true)
[ "${fm:-0}" -ge 1 ] && pass live.fleet-members "$fm Connected collectors carry a FLEET column (edge fleets)" || skip live.fleet-members "NOT-TESTED: no edge fleet collector running (make fleet-up N=5)"
bindplane get rollouts 2>/dev/null | grep -E '^bdl-gateway:' | head -1 | grep -q Stable && pass live.gateway-rollout "latest bdl-gateway rollout Stable" || warn live.gateway-rollout "rollout not Stable"
bindplane get configuration bdl-gateway -o yaml 2>/dev/null | grep -q 'bdl-dest-dynatrace' && pass live.route-dt "gateway routes to bdl-dest-dynatrace" || fail live.route-dt "no dynatrace route"
n=$(curl -s -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/logs-bdl*/_count' -H 'content-type: application/json' -d '{"query":{"range":{"@timestamp":{"gte":"now-1h"}}}}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["count"])' 2>/dev/null || echo 0)
[ "${n:-0}" -gt 0 ] && pass live.es-ingest "$n docs in Elasticsearch, last hour" || skip live.es-ingest "NOT-TESTED: no docs in last hour (make gen-up first)"
running bdl-splunk-1 && { out=$(make splunk-verify 2>&1); echo "$out" | grep -q '^PASS' && pass live.splunk-ingest "splunk-verify: $(echo "$out" | grep -o 'count=[0-9]*')" || fail live.splunk-ingest "splunk-verify failed"; } || skip live.splunk-ingest "splunk not running"
make s3-inspect PREFIX=archive/ 2>&1 | grep -q 'valid OTLP JSON' && pass live.s3-archive "gateway-written archive object is valid OTLP JSON" || skip live.s3-archive "NOT-TESTED: no archive objects"
finish
