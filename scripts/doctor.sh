#!/usr/bin/env bash
# Preflight. Exit 1 on any FAIL. Never prints .env values.
. "$(dirname "$0")/lib.sh"
cd "$BDL_ROOT"; rc=0
chk() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else fail "$1"; rc=1; fi; }
echo "== tools (PATH includes ~/.local/bin)"
for t in colima docker docker-compose make git; do
  p="$(command -v $t || true)"; [ -n "$p" ] && ok "$t -> $p" || { fail "$t missing"; rc=1; }
done
for t in jq yq; do p="$(command -v $t || true)"; [ -n "$p" ] && ok "$t -> $p" || warn "$t missing (optional)"; done
if command -v bindplane >/dev/null; then ok "bindplane CLI: $(bindplane version 2>/dev/null | head -1)"; else fail "bindplane CLI missing (/usr/local/bin/bindplane)"; rc=1; fi
echo "== host"
mem_gb=$(( $(sysctl -n hw.memsize) / 1073741824 )); ok "host RAM ${mem_gb} GB"
pg=$(vm_stat | awk '/page size/{gsub("[^0-9]","",$8);print $8}'); [ -z "$pg" ] && pg=16384
avail=$(vm_stat | awk -v pg="$pg" '/Pages free|Pages inactive|Pages speculative/{gsub("\\.","",$NF);s+=$NF} END{printf "%.1f", s*pg/1073741824}')
ok "host reclaimable memory ~${avail} GB (free+inactive+speculative)"
echo "== colima profile $BDL_PROFILE"
if colima list 2>/dev/null | awk -v p="$BDL_PROFILE" '$1==p && $2=="Running"{f=1} END{exit !f}'; then
  ok "profile running: $(colima list | awk -v p=$BDL_PROFILE '$1==p{print $4" cpu, "$5" mem, "$6" disk"}')"
else fail "profile $BDL_PROFILE not running (make colima-up)"; rc=1; fi
echo "== docker context $DOCKER_CONTEXT"
docker context inspect "$DOCKER_CONTEXT" >/dev/null 2>&1 && ok "context exists" || { fail "context missing"; rc=1; }
if docker info >/dev/null 2>&1; then
  ok "daemon reachable: $(docker info --format '{{.NCPU}} cpu, {{.MemTotal}} B, {{.Architecture}}')"
else fail "daemon unreachable via $DOCKER_CONTEXT"; rc=1; fi
echo "== repo"
[ -f .env ] && ok ".env present (mode $(stat -f %Lp .env))" || warn ".env missing (make setup)"
[ -f .env ] && [ "$(stat -f %Lp .env)" != 600 ] && { fail ".env mode not 600"; rc=1; }
if [ -f .env ]; then
  miss=$(grep -vE '^\s*(#|$)' .env.example | cut -d= -f1 | while read -r k; do grep -qE "^$k=" .env || echo "$k"; done | tr '\n' ' ')
  [ -z "$miss" ] && ok ".env has all .env.example keys" || warn ".env lacks keys: $miss"
  for k in ELASTIC_PASSWORD KIBANA_ENCRYPTION_KEY S3_ACCESS_KEY S3_SECRET_KEY; do grep -qE "^$k=.+" .env && ok "$k set" || warn "$k empty (make setup)"; done
  hint="Bindplane UI -> Collectors -> Add collector (Linux), copy --endpoint and --secret-key from the install command into .env"
  for k in BINDPLANE_OPAMP_ENDPOINT BINDPLANE_SECRET_KEY; do
    grep -qE "^$k=.+" .env && ok "$k set" || warn "$k EMPTY: fleet/gateway collectors cannot connect. $hint"
  done
  for k in GEN_PROFILE EPS_APP EPS_INFRA EPS_SECURITY EPS_NETWORK BDL_DESTINATIONS FLEET_LOG_INTERVAL SPLUNK_PLATFORM; do
    grep -qE "^$k=.+" .env && ok "$k set" || warn "$k empty/missing (make env adds defaults)"
  done
fi
if docker info >/dev/null 2>&1; then
  docker network inspect bdl-net >/dev/null 2>&1 && ok "network bdl-net exists" || warn "network bdl-net missing (make ensure-network; created automatically by make up / compose.sh up)"
fi
[ -f infrastructure/compose/core.yml ] && ok "core.yml present" || { fail "core.yml missing"; rc=1; }
if docker info >/dev/null 2>&1 && [ -f infrastructure/compose/core.yml ]; then
  cerr=$(scripts/compose.sh config -q 2>&1 >/dev/null); if [ -z "$cerr" ] || scripts/compose.sh config -q >/dev/null 2>&1; then ok "compose config valid"; else
    fail "compose config invalid: $(echo "$cerr" | grep -v '^time=' | head -1 | cut -c1-200) (placeholder or incomplete .env? run: make env)"; rc=1; fi
fi
echo "== gateway + edge fleets (model files)"
[ -f infrastructure/collectors/gateway-lb/nginx.conf ] && ok "gateway load balancer config present" || { fail "gateway-lb/nginx.conf missing"; rc=1; }
gs=$(scripts/compose.sh config --services 2>/dev/null | grep -cE '^(gateway|gateway-1|gateway-2)$'); [ "$gs" = 3 ] && ok "gateway = load balancer + 2 collectors (compose)" || { fail "gateway services found: $gs of 3"; rc=1; }
[ -f configurations/fleet/gateway/bdl-gateway.gateway.yaml ] && [ "$(ls configurations/fleet/fleets/*.fleet.yaml 2>/dev/null | wc -l | tr -d " ")" = 5 ] && ok "Gateway resource + 5 Edge Fleet resources present (make pipeline-apply, make fleet-apply)" || { fail "Gateway/Fleet YAML missing"; rc=1; }
echo; [ $rc -eq 0 ] && ok "doctor: all required checks passed" || fail "doctor: failures above"
exit $rc
