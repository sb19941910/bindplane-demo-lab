#!/usr/bin/env bash
# INFRA: doctor, colima, container health, bdl-net, loopback-only ports, no stray exposure, persistence across single-service restart.
AREA=infra; . "$(dirname "$0")/lib/common.sh"; need_env
# --- 1 doctor
if make doctor >/tmp/bdl-doctor.$$ 2>&1; then pass infra.doctor "make doctor exit 0"; else fail infra.doctor "make doctor failed (see make doctor)"; fi
rm -f /tmp/bdl-doctor.$$
# --- 2 colima profile
colima list 2>/dev/null | awk '$1=="bdl-lab" && $2=="Running"{f=1} END{exit !f}' && pass infra.colima "profile bdl-lab Running" || fail infra.colima "profile bdl-lab not Running"
daemon_ok && pass infra.context "docker context colima-bdl-lab -> daemon colima-bdl-lab" || { fail infra.context "daemon is not colima-bdl-lab"; finish; exit $?; }
# --- 3 container health (bdl-* only)
bad=""; n=0
for c in $(docker ps -a --format '{{.Names}}' | grep '^bdl-' | grep -v -- '-run-'); do
  n=$((n+1)); st=$(docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}nohc{{end}}|{{.RestartCount}}' "$c")
  case "$st" in running\|healthy\|*|running\|nohc\|*) ;; *) case "$c" in bdl-*-setup-*) ;; *) bad="$bad $c($st)";; esac;; esac
done
[ -z "$bad" ] && pass infra.health "$n bdl-* containers running and healthy/no-healthcheck" || fail infra.health "unhealthy:$bad"
# --- 4 network
docker network inspect bdl-net -f '{{.Driver}}' 2>/dev/null | grep -qx bridge && pass infra.network "bdl-net exists (bridge)" || fail infra.network "bdl-net missing"
miss=""; for c in $(docker ps --format '{{.Names}}' | grep '^bdl-'); do docker inspect -f '{{json .NetworkSettings.Networks}}' "$c" | grep -q '"bdl-net"' || miss="$miss $c"; done
[ -z "$miss" ] && pass infra.network-members "all running bdl-* containers attached to bdl-net" || fail infra.network-members "not on bdl-net:$miss"
foreign=$(docker network inspect bdl-net -f '{{range .Containers}}{{.Name}} {{end}}' | tr ' ' '\n' | grep -v '^bdl-' | grep -v '^$' | tr '\n' ' ')
[ -z "$foreign" ] && pass infra.network-foreign "no non-bdl-* containers on bdl-net" || fail infra.network-foreign "foreign containers on bdl-net: $foreign(stray spike run? remove with docker rm -f)"
# --- 5 ports: loopback only (runtime and compose files)
pub=$(docker ps --format '{{.Names}} {{.Ports}}' | grep -E '^bdl-' | tr ',' '\n' | grep -E -- '->' | grep -vE '127\.0\.0\.1:' || true)
[ -z "$pub" ] && pass infra.ports-loopback "every published port of running bdl-* containers is bound to 127.0.0.1" || fail infra.ports-loopback "non-loopback binding: $pub"
bad=$(grep -hE '^\s*-?\s*ports:|^\s+- *"[0-9]' infrastructure/compose/*.yml | grep -E '"[0-9]+:[0-9]+' | grep -vE '"127\.0\.0\.1:' || true)
bad2=$(grep -hE 'ports: *\[' infrastructure/compose/*.yml | grep -oE '"[^"]+"' | grep -vE '^"127\.0\.0\.1:' || true)
[ -z "$bad$bad2" ] && pass infra.ports-compose "all compose port mappings start with 127.0.0.1" || fail infra.ports-compose "$bad $bad2"
allow=' 9200 5601 8333 9333 8000 8088 8089 4317 4318 5514 5515 8081 '
extra=""; for p in $(docker ps --format '{{.Ports}}' | tr ',' '\n' | grep -oE '127\.0\.0\.1:[0-9]+' | cut -d: -f2 | sort -u); do case "$allow" in *" $p "*) ;; *) extra="$extra $p";; esac; done
[ -z "$extra" ] && pass infra.ports-allowlist "published host ports within documented set" || fail infra.ports-allowlist "unexpected published ports:$extra"
# 8089 (Splunk mgmt) and 9333 (SeaweedFS master) are admin ports
# --- lifecycle hygiene (static)
vbad=""; for pr in "" ; do :; done
if docker volume inspect bdl_elasticsearch-data >/dev/null 2>&1; then
  scripts/compose.sh -f infrastructure/compose/elastic.yml --dry-run up -d --no-recreate elasticsearch </dev/null 2>&1 | grep -q 'Recreate' && vbad=" bdl_elasticsearch-data"
fi
for v in $(docker volume ls -q | grep '^bdl_' | grep -v '^bdl_elasticsearch-data$'); do l=$(docker volume inspect "$v" -f '{{index .Labels "com.docker.compose.volume"}}'); [ "$l" = "$v" ] || vbad="$vbad $v(label=$l)"; done
[ -z "$vbad" ] && pass infra.volume-labels "bdl_* volume labels match compose definitions" || fail infra.volume-labels "volume/compose label mismatch (compose run prompts 'Recreate (data will be lost)?'):$vbad"
dl=$(for t in down ps logs; do make -n $t 2>/dev/null | grep -o 'PROFILES="[^"]*"'; done | tr '\n' ' '); for pr in fleet rehydrate scenario; do case "$dl" in *"$pr"*) ;; *) dmiss="$dmiss $pr";; esac; done
[ -z "${dmiss:-}" ] && pass infra.down-profiles "make down covers all compose profiles" || fail infra.down-profiles "make down ($dl) omits profiles:$dmiss -> fleet-*/rehydrator/scenario containers survive 'make down' (also hidden from make ps/logs)"
# --- 6 persistence (Elastic marker, S3 marker); only runs for services that are up
set -a; . ./.env; set +a
marker="bdl-validation-$(date +%s)-$$"
if running bdl-elasticsearch-1; then
  ES=http://127.0.0.1:9200
  curl -sf -u "elastic:$ELASTIC_PASSWORD" -XPUT "$ES/bdl-validation-marker/_doc/m1?refresh=true" -H 'Content-Type: application/json' -d "{\"marker\":\"$marker\"}" >/dev/null && pass infra.es-write "marker written" || fail infra.es-write "could not write marker"
  PROFILES="" scripts/compose.sh -f infrastructure/compose/elastic.yml restart elasticsearch >/dev/null 2>&1
  up=0; for i in $(seq 1 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' bdl-elasticsearch-1 2>/dev/null)" = healthy ] && { up=1; break; }; sleep 3; done
  got=$(curl -sf -u "elastic:$ELASTIC_PASSWORD" "$ES/bdl-validation-marker/_doc/m1" | python3 -c 'import sys,json;print(json.load(sys.stdin)["_source"]["marker"])' 2>/dev/null)
  [ "$up" = 1 ] && [ "$got" = "$marker" ] && pass infra.es-persistence "marker survived restart of elasticsearch only" || fail infra.es-persistence "up=$up marker mismatch"
  curl -sf -u "elastic:$ELASTIC_PASSWORD" -XDELETE "$ES/bdl-validation-marker" >/dev/null
else skip infra.es-persistence "elasticsearch not running (make elastic-up)"; fi
if running bdl-s3-1; then
  key="_validation/$marker.txt"
  s3aws() { docker run --rm --network bdl-net -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" -e AWS_DEFAULT_REGION="${S3_REGION:-us-east-1}" -e AWS_ENDPOINT_URL_S3=http://s3:8333 amazon/aws-cli:2.22.35 "$@"; }
  echo "$marker" | docker run --rm -i --network bdl-net -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" -e AWS_DEFAULT_REGION="${S3_REGION:-us-east-1}" -e AWS_ENDPOINT_URL_S3=http://s3:8333 amazon/aws-cli:2.22.35 s3 cp - "s3://${S3_BUCKET:-bdl-archive}/$key" >/dev/null 2>&1 && pass infra.s3-write "marker object written" || fail infra.s3-write "put failed"
  PROFILES=storage scripts/compose.sh restart s3 >/dev/null 2>&1
  up=0; for i in $(seq 1 40); do [ "$(docker inspect -f '{{.State.Health.Status}}' bdl-s3-1 2>/dev/null)" = healthy ] && { up=1; break; }; sleep 3; done
  got=$(s3aws s3 cp "s3://${S3_BUCKET:-bdl-archive}/$key" - 2>/dev/null | tr -d '\r\n')
  [ "$up" = 1 ] && [ "$got" = "$marker" ] && pass infra.s3-persistence "object survived restart of s3 only" || fail infra.s3-persistence "up=$up got='${got:0:40}'"
  s3aws s3 rm "s3://${S3_BUCKET:-bdl-archive}/$key" >/dev/null 2>&1
else skip infra.s3-persistence "s3 not running (make s3-up)"; fi
finish
