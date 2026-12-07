#!/usr/bin/env bash
# DESTINATIONS: Elasticsearch/Kibana (start via make elastic-up if absent), Splunk (must be up; started via make splunk-up only with START_SPLUNK=1),
# Bindplane destination resources (read-only), dry-run rendering. Dynatrace NOT-TESTED when DT_* empty.
AREA=destinations; . "$(dirname "$0")/lib/common.sh"; need_env
set -a; . ./.env; set +a
running bdl-elasticsearch-1 || { echo "starting elastic via make elastic-up"; make elastic-up >/dev/null 2>&1; }
if running bdl-elasticsearch-1 && running bdl-kibana-1; then
  pass dest.elastic-up "elasticsearch + kibana running ($(docker inspect -f '{{.State.Health.Status}}' bdl-elasticsearch-1)/$(docker inspect -f '{{.State.Health.Status}}' bdl-kibana-1))"
  out=$(make elastic-verify ARGS="--min 0" 2>&1) && echo "$out" | grep -q 'bdl-logs template + ILM present' && pass dest.elastic-verify "elastic-verify: health ok, template+ILM present ($(echo "$out" | grep -o 'count=[0-9]*'))" || fail dest.elastic-verify "elastic-verify --min 0 failed"
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5601/api/status -u "elastic:$ELASTIC_PASSWORD")" = 200 ] && pass dest.kibana "Kibana /api/status 200" || fail dest.kibana "Kibana not reachable"
  dv=$(curl -s -u "elastic:$ELASTIC_PASSWORD" http://127.0.0.1:5601/api/data_views | python3 -c 'import sys,json;print(" ".join(d["title"] for d in json.load(sys.stdin)["data_view"]))' 2>/dev/null)
  echo " $dv " | grep -qF ' logs-bdl* ' && echo " $dv " | grep -qF ' logs-* ' && pass dest.data-views "data views present: $dv" || fail dest.data-views "missing data views (got: $dv)"
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9200/)" = 401 ] && pass dest.es-auth "anonymous access to Elasticsearch rejected (401)" || fail dest.es-auth "ES reachable without credentials"
  [ "$(curl -s -o /dev/null -w '%{http_code}' -u elastic:changeme http://127.0.0.1:9200/)" = 401 ] && pass dest.es-no-default-pw "default password changeme rejected" || fail dest.es-no-default-pw "default password accepted"
  # strict ingest verification requires data written by the gateway
  n=$(curl -s -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/logs-bdl*/_count' | python3 -c 'import sys,json;print(json.load(sys.stdin)["count"])' 2>/dev/null || echo 0)
  [ "${n:-0}" -gt 0 ] && skip dest.es-ingest "docs present ($n) but provenance unknown (no time window in elastic-verify); gateway->ES path NOT-TESTED" || skip dest.es-ingest "NOT-TESTED: no docs and no gateway"
else fail dest.elastic-up "elastic did not start"; fi
if running bdl-splunk-1; then
  out=$(make splunk-verify 2>&1) && echo "$out" | grep -q 'HEC is healthy' && pass dest.splunk-verify "splunk-verify: HEC healthy, index bdl_test searchable ($(echo "$out" | grep -o 'count=[0-9]*'))" || fail dest.splunk-verify "splunk-verify failed"
  [ "$(curl -sk -o /dev/null -w '%{http_code}' -u admin:changeme https://127.0.0.1:8089/services/server/info)" = 401 ] && pass dest.splunk-no-default-pw "default admin:changeme rejected" || fail dest.splunk-no-default-pw "default pw accepted"
  curl -sk https://127.0.0.1:8088/services/collector/health | grep -q 'HEC is healthy' && pass dest.splunk-hec "HEC health over https (self-signed, curl -k)" || fail dest.splunk-hec "HEC unhealthy"
else skip dest.splunk-verify "splunk not running (make splunk-up; amd64 emulation, 4 GB)"; fi
# Bindplane resources (read-only) + dry-run render
if bindplane get destinations >/tmp/bdl-dst.$$ 2>&1; then
  for d in bdl-dest-elasticsearch bdl-dest-splunk; do grep -q "^$d" /tmp/bdl-dst.$$ && pass "dest.bp[$d]" "destination exists in Bindplane" || fail "dest.bp[$d]" "missing in Bindplane"; done
  for d in bdl-dest-s3 bdl-dest-dynatrace; do grep -q "^$d" /tmp/bdl-dst.$$ && pass "dest.bp[$d]" "destination exists" || skip "dest.bp[$d]" "NOT-TESTED: not applied to Bindplane yet"; done
  bindplane get destination bdl-dest-elasticsearch -o yaml 2>/dev/null | grep -qE "$ELASTIC_PASSWORD" && fail dest.bp-secret "Elasticsearch password readable from Bindplane" || pass dest.bp-secret "Bindplane returns the password masked/not at all"
else skip dest.bp "bindplane CLI unavailable"; fi
rm -f /tmp/bdl-dst.$$
make dest-render >/dev/null 2>&1 && pass dest.render "make dest-render (dry-run) ok; dynatrace skipped when DT_* empty" || fail dest.render "dest-render failed"
if envset DT_ENV_ID && envset DT_API_TOKEN; then skip dest.dynatrace "DT_* set but live verify not automated here (make dt-verify after a gateway run)"; else skip dest.dynatrace "NOT-TESTED: DT_ENV_ID/DT_API_TOKEN empty (dt-apply, dt-verify, OTLP ingest untested)"; fi
skip dest.gateway-to-dest "NOT-TESTED: delivery bdl-gateway -> Elasticsearch/Splunk/Dynatrace needs BINDPLANE_OPAMP_ENDPOINT/BINDPLANE_SECRET_KEY"
finish
