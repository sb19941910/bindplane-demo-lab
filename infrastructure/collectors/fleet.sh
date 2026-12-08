#!/usr/bin/env bash
# Fleet helper (owner: fleet-management-engineer). Called by make/fleet.mk.
# Model: 5 Bindplane Edge Fleets (kind Fleet, bdl-fleet-<group>); a collector joins by label fleet=bdl-fleet-<group>.
# Also drives the Gateway part (gateway-1/2 + load balancer `gateway`, Bindplane Gateway resource bdl-gateway).
# Safety: only touches compose services fleet-1..fleet-20 / fleet-loggen / gateway* and Bindplane resources named
# bdl-fleet-* / bdl-dest-fleet-* / bdl-gateway (never other SEs' fleets, gateways or collectors).
# Never prints .env values. Never uses a global compose down.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
export DOCKER_CONTEXT=colima-bdl-lab
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
GROUPS_LIST=(production development security infrastructure remote)
MAXN=20
CFGDIR=configurations/fleet
COMPOSE=(env PROFILES=fleet scripts/compose.sh)

envset() { [ -f .env ] && grep -Eq "^$1=.+" .env; }
bp() { local p="default"; [ -f .env ] && grep -Eq '^BINDPLANE_PROFILE=.+' .env && p="$(grep -E '^BINDPLANE_PROFILE=' .env | head -1 | cut -d= -f2-)"; bindplane --profile "$p" "$@"; }
die() { echo "FAIL: $*" >&2; exit 1; }

guard_docker() {
  [ "$(docker context show)" = "colima-bdl-lab" ] || true
  [ "$(docker --context colima-bdl-lab info --format '{{.Name}}' 2>/dev/null)" = "colima-bdl-lab" ] || die "daemon is not colima-bdl-lab (make colima-up)"
  docker --context colima-bdl-lab network inspect bdl-net >/dev/null 2>&1 || die "network bdl-net missing (run: make up   # core stack creates it)"
}
guard_opamp() {
  envset BINDPLANE_OPAMP_ENDPOINT && envset BINDPLANE_SECRET_KEY || die "BINDPLANE_OPAMP_ENDPOINT / BINDPLANE_SECRET_KEY empty in .env (copy from Bindplane UI -> Collectors -> Add collector -> Docker/Linux; do not paste into chat)"
}
valid_group() { local g; for g in "${GROUPS_LIST[@]}"; do [ "$g" = "$1" ] && return 0; done; die "unknown group '$1' (one of: ${GROUPS_LIST[*]})"; }
group_of() { echo "${GROUPS_LIST[$((($1 - 1) % 5))]}"; }
svc_list() { local i out=(); for ((i = 1; i <= $1; i++)); do out+=("fleet-$i"); done; echo "${out[@]}"; }
group_svcs() { local g="$1" n="$2" i out=(); for ((i = 1; i <= n; i++)); do [ "$(group_of "$i")" = "$g" ] && out+=("fleet-$i"); done; echo "${out[@]}"; }
check_n() { [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le $MAXN ] || die "N must be 1..$MAXN"; }
check_cfg() { case "$1" in bdl-fleet-*) ;; *) die "refusing config '$1' (must start with bdl-fleet-)";; esac; }
FLEETDIR=$CFGDIR/fleets
GWDIR=$CFGDIR/gateway
# collector name of compose service fleet-<n>: bdl-fleet-<group>-<k>
agent_of() { local n="$1"; echo "bdl-fleet-$(group_of "$n")-$(((n - 1) / 5 + 1))"; }
# Bindplane collector id for a bdl-fleet-* collector name (python parses the JSON; exits 1 if absent)
agent_id() {
  case "$1" in bdl-fleet-*|bdl-gateway-*) ;; *) die "refusing collector '$1' (only bdl-fleet-* / bdl-gateway-*)";; esac
  bp get collectors --limit 500 -o json | python3 -c 'import sys,json
n=sys.argv[1]; c=[a for a in json.load(sys.stdin) if a.get("name")==n]
c.sort(key=lambda a: a.get("connected", False), reverse=True)
sys.exit(1) if not c else print(c[0]["id"])' "$1"
}
resolve_target() { # fleet-<n> | bdl-fleet-<group>-<k> -> agent name
  case "$1" in fleet-[0-9]*) [[ "$1" =~ ^fleet-([0-9]+)$ ]] || die "bad target '$1'"; local n="${BASH_REMATCH[1]}"; check_n "$n"; agent_of "$n";; bdl-fleet-*) echo "$1";; *) die "unknown collector '$1' (fleet-<n> or bdl-fleet-<group>-<k>)";; esac
}
fleet_members() { # <group>: names of collectors that carry label fleet=bdl-fleet-<group>
  bp get collectors --limit 500 -l "fleet=bdl-fleet-$1" 2>/dev/null | awk 'NR>1{print $2" ("$4")"}' | paste -sd, - | sed 's/,/, /g'
}
cfg_file() { # <group> [variant]
  valid_group "$1"
  if [ -n "${2:-}" ]; then echo "$CFGDIR/variants/bdl-fleet-$1.$2.yaml"; else echo "$CFGDIR/bdl-fleet-$1.yaml"; fi
}

cmd="${1:-}"; shift || true
case "$cmd" in
  up)  # N
    n="${1:-${FLEET_SIZE:-10}}"; check_n "$n"; guard_docker; guard_opamp
    FLEET_SIZE="$n" "${COMPOSE[@]}" up -d $(svc_list "$n") fleet-loggen
    "${COMPOSE[@]}" ps fleet-loggen $(svc_list "$n") ;;
  scale)  # C (stop surplus, keep containers/identity; start missing). New collectors join their fleet purely by label.
    n="${1:?COLLECTORS=<n> required}"; check_n "$n"; guard_docker; guard_opamp
    FLEET_SIZE="$n" "${COMPOSE[@]}" up -d $(svc_list "$n") fleet-loggen
    if [ "$n" -lt $MAXN ]; then
      surplus=(); for ((i = n + 1; i <= MAXN; i++)); do surplus+=("fleet-$i"); done
      "${COMPOSE[@]}" stop "${surplus[@]}" >/dev/null 2>&1 || true
    fi
    echo "running fleet size: $n"; "${COMPOSE[@]}" ps --status running fleet-loggen $(svc_list $MAXN) ;;
  down)  # stop+remove only fleet services; volumes (collector identity) kept. Fleets/Gateway resources stay in Bindplane.
    guard_docker
    "${COMPOSE[@]}" rm -sf fleet-loggen $(svc_list $MAXN) ;;
  stop-svc|start-svc)  # <target: fleet-<n> | group name | comma list>
    guard_docker; t="${1:?TARGET required}"; sel=()
    IFS=',' read -ra parts <<<"$t"
    for p in "${parts[@]}"; do
      case "$p" in fleet-[0-9]*) [[ "$p" =~ ^fleet-([0-9]+)$ ]] && check_n "${BASH_REMATCH[1]}"; sel+=("$p");;
        *) valid_group "$p"; sel+=($(group_svcs "$p" "$MAXN"));; esac
    done
    if [ "$cmd" = stop-svc ]; then "${COMPOSE[@]}" stop "${sel[@]}"; else "${COMPOSE[@]}" start "${sel[@]}"; fi
    echo "$cmd: ${sel[*]}" ;;
  status)
    echo "== containers (compose project bdl, edge fleet collectors only)"; docker --context colima-bdl-lab ps -a --filter label=fleet.group --format '{{.Names}}\t{{.Status}}\t{{.Label "fleet.agent"}}' | sort | column -t -s$'\t'
    echo; echo "== memory (limit 256m each)"; ids="$(docker --context colima-bdl-lab ps -q --filter label=fleet.group)"
    if [ -n "$ids" ]; then docker --context colima-bdl-lab stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}' $ids; else echo "(none running)"; fi
    echo; echo "== Bindplane Edge Fleets (bdl-fleet-*)   [bindplane get fleets]"
    bp get fleets 2>/dev/null | grep -E '^NAME|bdl-fleet-' || echo "(no bdl-fleet fleets: run make fleet-apply)"
    echo; echo "== members per fleet   [bindplane get collectors -l fleet=<name>]"
    for g in "${GROUPS_LIST[@]}"; do printf '%-26s %s\n' "bdl-fleet-$g" "$(fleet_members "$g")"; done
    echo; echo "== Bindplane collectors (bdl-fleet-*): FLEET column = fleet, CONFIGURATION = config it runs"
    bp get collectors --limit 100 --sort name 2>/dev/null | awk -F'\t' 'NR==1||/bdl-fleet-/{print $1"\t"$2"\t"$4"\t"$5"\t"$6}' | column -t -s$'\t' | cut -c1-180 || echo "(CLI not authorised)"
    echo; echo "== Bindplane rollouts (bdl-fleet-*)"; bp get rollouts 2>/dev/null | grep -E '^NAME|bdl-fleet-' || echo "(none)" ;;
  gateway-status)
    echo "== gateway containers (load balancer + 2 collectors)"; docker --context colima-bdl-lab ps -a --filter label=lab=bindplane-demo-lab --filter name=gateway --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' | cut -c1-170
    echo; echo "== Bindplane Gateway resource   [bindplane get gateways]"; bp get gateways bdl-gateway 2>&1 | head -5 || true
    echo; echo "== gateway members   [bindplane get collectors -l gateway=bdl-gateway]"; bp get collectors -l gateway=bdl-gateway 2>/dev/null | awk -F'\t' '{print $1"\t"$2"\t"$4"\t"$5"\t"$6}' | column -t -s$'\t' | cut -c1-180
    echo; echo "== load balancer: last connections (which gateway collector took them)"; docker --context colima-bdl-lab logs --tail 8 "$(docker --context colima-bdl-lab ps -q --filter label=gateway.lb=bdl-gateway | head -1)" 2>&1 | cut -c1-170 ;;
  gateway-stop|gateway-start)  # <gateway-1|gateway-2> : kill/restore ONE gateway collector; the load balancer keeps serving via the other
    guard_docker; t="${1:-gateway-1}"; case "$t" in gateway-1|gateway-2) ;; *) die "TARGET must be gateway-1 or gateway-2";; esac
    "${COMPOSE[@]}" "${cmd#gateway-}" "$t"; echo "$cmd: $t" ;;
  apply)  # destination + 5 configs, roll them out, THEN the 5 Fleet resources (a fleet only serves a rolled-out config)
    bp apply -f "$CFGDIR/bdl-dest-fleet-otlp.yaml"
    for g in "${GROUPS_LIST[@]}"; do bp apply -f "$(cfg_file "$g")"; done
    for g in "${GROUPS_LIST[@]}"; do bp rollout start "bdl-fleet-$g" 2>&1 | tail -1 || true; done
    for g in "${GROUPS_LIST[@]}"; do bp apply -f "$FLEETDIR/bdl-fleet-$g.fleet.yaml"; done
    echo; bp get fleets 2>/dev/null | grep -E '^NAME|bdl-fleet-' ;;
  rollout)  # <group> [variant] [-- rollout flags]   (rolls out to every member of the fleet)
    g="${1:?GROUP required}"; v="${2:-}"; shift 2 || shift $#
    f="$(cfg_file "$g" "$v")"; [ -f "$f" ] || die "missing $f"
    echo "fleet bdl-fleet-$g members: $(fleet_members "$g")"
    bp apply -f "$f"; bp rollout start "bdl-fleet-$g" "$@"; echo; bp rollout status "bdl-fleet-$g" ;;
  rollback)  # <group>  (re-apply the committed base file = roll forward to known-good spec)
    g="${1:?GROUP required}"; f="$(cfg_file "$g")"
    echo "== version history (before)"; bp get rollouts "bdl-fleet-$g" --history || true
    bp apply -f "$f"; bp rollout start "bdl-fleet-$g"; echo; bp rollout status "bdl-fleet-$g"
    echo; echo "== version history (after)"; bp get rollouts "bdl-fleet-$g" --history || true ;;
  history) g="${1:?GROUP}"; valid_group "$g"; bp get rollouts "bdl-fleet-$g" --history ;;
  move)  # <fleet-n|bdl-fleet-group-k> <group> : move ONE collector to another Edge Fleet (label change, no restart)
    t="${1:?TARGET required (fleet-<n>)}"; g="${2:?GROUP required}"; valid_group "$g"
    a="$(resolve_target "$t")"; id="$(agent_id "$a")" || die "collector $a not registered in Bindplane"
    echo "moving $a ($id) -> fleet bdl-fleet-$g"
    bp label collector "$id" "fleet=bdl-fleet-$g" --overwrite
    sleep 2; bp get collectors -l "fleet=bdl-fleet-$g" 2>/dev/null | awk -F'\t' 'NR==1||/'"$a"'/{print $1"\t"$2"\t"$4"\t"$5"\t"$6}' | column -t -s$'\t' | cut -c1-180 ;;
  migrate)  # one-off for identity volumes created before the Fleet model: bdl-fleet-* collectors carry configuration=<cfg> in their stored
    # labels (OPAMP_LABELS only bootstraps a NEW collector). Server-side relabel: drop configuration=, set fleet=. Only bdl-fleet-* names.
    bp get collectors --limit 500 -o json | python3 -c 'import sys,json,re
for a in json.load(sys.stdin):
  m=re.match(r"bdl-fleet-([a-z]+)-\d+$", a.get("name",""))
  if m: print(a["id"], m.group(1))' | while read -r id g; do
      valid_group "$g"; bp label collector "$id" configuration- "fleet=bdl-fleet-$g" --overwrite; done ;;
  unfleet)  # <fleet-n|name> : remove a collector from its fleet (falls back to its own configuration label / empty config)
    t="${1:?TARGET required}"; a="$(resolve_target "$t")"; id="$(agent_id "$a")" || die "collector $a not registered"
    bp label collector "$id" fleet- --overwrite ;;
  prune)  # delete DISCONNECTED collectors of our fleets only (incl. legacy configuration=bdl-fleet-* labels)
    [ "${CONFIRM:-}" = yes ] || die "set CONFIRM=yes (deletes disconnected bdl-fleet collectors in Bindplane)"
    for g in "${GROUPS_LIST[@]}"; do
      bp delete collectors --selector "fleet=bdl-fleet-$g" --query "status:disconnected" || true
      bp delete collectors --selector "configuration=bdl-fleet-$g" --query "status:disconnected" || true
    done ;;
  unapply)  # delete the five EMPTY Fleet resources (fleet cannot be deleted while it has members)
    [ "${CONFIRM:-}" = yes ] || die "set CONFIRM=yes (deletes the bdl-fleet-* Fleet resources; they must be empty)"
    for g in "${GROUPS_LIST[@]}"; do bp delete fleet "bdl-fleet-$g" || true; done ;;
  *) die "usage: fleet.sh up|scale|down|stop-svc|start-svc|status|gateway-status|gateway-stop|gateway-start|apply|rollout|rollback|history|move|migrate|unfleet|prune|unapply" ;;
esac
