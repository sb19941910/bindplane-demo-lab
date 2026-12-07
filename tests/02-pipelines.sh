#!/usr/bin/env bash
# PIPELINES: offline build/check, generator image build, generators against a standalone stand-in sink (alias "gateway"), counters.
AREA=pipelines; . "$(dirname "$0")/lib/common.sh"; need_env
mode() { stat -f %Lp "$1"; }
# --- offline checks
make pipeline-check >/tmp/bdl-pc.$$ 2>&1 && grep -q '^OK ' /tmp/bdl-pc.$$ && pass pipelines.check "make pipeline-check: $(grep '^OK ' /tmp/bdl-pc.$$ | sed 's#/[^ ]*/##' | cut -c1-90)" || fail pipelines.check "pipeline-check failed"
rm -f /tmp/bdl-pc.$$
make pipeline-build DESTS=elasticsearch,s3,splunk,dynatrace >/dev/null 2>&1 && yq e '.' .build/pipelines/bdl-gateway.yaml >/dev/null 2>&1 && pass pipelines.build-all "build with all 4 destinations parses as YAML" || fail pipelines.build-all "build/parse failed"
[ "$(mode .build/pipelines/bdl-gateway.yaml)" = 600 ] && pass pipelines.build-mode "built YAML mode 600" || fail pipelines.build-mode "mode != 600"
n=$(yq e '.spec.sources | length' .build/pipelines/bdl-gateway.yaml 2>/dev/null); [ "${n:-0}" -ge 4 ] && pass pipelines.sources "$n sources (otlp, syslog udp/tcp, http)" || fail pipelines.sources "sources=$n"
make pipeline-build >/dev/null 2>&1 && pass pipelines.build-default "default build (restores .build file to default destinations)" || fail pipelines.build-default "default build failed"
# --- generators
make gen-build >/dev/null 2>&1 && docker image inspect bdl-gen:1 >/dev/null 2>&1 && pass pipelines.gen-build "make gen-build -> image bdl-gen:1" || fail pipelines.gen-build "gen-build failed"
if envset BINDPLANE_OPAMP_ENDPOINT && envset BINDPLANE_SECRET_KEY; then
  skip pipelines.gateway-live "OpAMP vars are set but this script does not drive the managed gateway (run make up-gateway manually)"
else
  skip pipelines.gateway-live "NOT-TESTED: BINDPLANE_OPAMP_ENDPOINT/BINDPLANE_SECRET_KEY empty -> managed gateway (service gateway) cannot connect; ingest/redaction/parse/reduction on the real gateway untested"
fi
if running bdl-gateway-1 || docker ps --format '{{.Names}}' | grep -q '^bdl-gen-'; then
  skip pipelines.gen-run "gateway or generators already running; not touching them"
else
  docker rm -f bdl-test-sink >/dev/null 2>&1
  docker run -d --rm --name bdl-test-sink --network bdl-net --network-alias gateway --label lab=bindplane-demo-lab-test -v "$ROOT/tests/lib/sink.py:/sink.py:ro" python:3.12-alpine python -u /sink.py >/dev/null
  sleep 3
  make gen-up >/dev/null 2>&1; sleep 25
  stats() { docker exec "$1" python -c "import urllib.request;print(urllib.request.urlopen('http://127.0.0.1:$2/').read().decode())"; }
  tot=0; err=0; allup=1
  for s in app infra security network; do
    j=$(stats bdl-gen-$s-1 9100 2>/dev/null) || { allup=0; continue; }
    e=$(echo "$j" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["events"],d["post_errors"])'); tot=$((tot+${e% *})); err=$((err+${e#* }))
  done
  sink=$(stats bdl-test-sink 9200 2>/dev/null)
  rcv=$(echo "$sink" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["http_4318_logs"]+d["http_4318_spans"]+d["http_4318_metrics"]+d["udp_5514"]+d["tcp_5515_lines"])')
  [ "$allup" = 1 ] && pass pipelines.gen-up "4 generators running, counters reachable" || fail pipelines.gen-up "generator missing"
  [ "$tot" -gt 500 ] && pass pipelines.gen-counters "generated=$tot events in ~28s (sum of 4 generators)" || fail pipelines.gen-counters "generated=$tot (<500)"
  [ "$err" -eq 0 ] && pass pipelines.gen-errors "post_errors=0" || fail pipelines.gen-errors "post_errors=$err"
  # sink counts all signals; allow 10 percent skew (in-flight + UDP + sampling instant)
  python3 - "$tot" "$rcv" <<'PY' && pass pipelines.gen-vs-sink "generated=$tot received_by_standin=$rcv (within 10 percent)" || fail pipelines.gen-vs-sink "generated=$tot received=$rcv"
import sys; g,r=int(sys.argv[1]),int(sys.argv[2]); sys.exit(0 if g and abs(g-r)/g<=0.10 else 1)
PY
  # live profile switch raises throughput
  make gen-profile P=high >/dev/null; before=$(stats bdl-gen-security-1 9100 | python3 -c 'import sys,json;print(json.load(sys.stdin)["events"])'); sleep 10
  after=$(stats bdl-gen-security-1 9100 | python3 -c 'import sys,json;print(json.load(sys.stdin)["events"])'); rate=$(( (after-before)/10 ))
  [ "$rate" -ge 40 ] && pass pipelines.gen-profile "profile high: security ~${rate} eps (normal=20)" || fail pipelines.gen-profile "profile high rate=${rate} eps"
  make fault-off >/dev/null; grep -q '"normal"' .build/control/faults.json && pass pipelines.fault-off "fault-off restores profile normal" || fail pipelines.fault-off "faults.json not normal"
  make gen-down >/dev/null 2>&1; docker ps --format '{{.Names}}' | grep -q '^bdl-gen-' && fail pipelines.gen-down "generators still running" || pass pipelines.gen-down "gen-down removed only generators"
  docker rm -f bdl-test-sink >/dev/null 2>&1
fi
skip pipelines.measure "make pipeline-measure needs the managed gateway delivering to Elasticsearch (NOT-TESTED, no OpAMP key)"
skip pipelines.apply "pipeline-apply / live toggles change bdl-gateway in Bindplane SaaS; not exercised by this script (read-only policy)"
finish
