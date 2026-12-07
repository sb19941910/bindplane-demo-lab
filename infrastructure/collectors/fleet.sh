#!/usr/bin/env bash
# Fleet helper (owner: fleet-management-engineer). Called by make/fleet.mk.
# Safety: only touches compose services fleet-1..fleet-20 / fleet-loggen and Bindplane resources named bdl-fleet-* / bdl-dest-fleet-*.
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
  scale)  # C (stop surplus, keep containers/identity; start missing)
    n="${1:?COLLECTORS=<n> required}"; check_n "$n"; guard_docker; guard_opamp
    FLEET_SIZE="$n" "${COMPOSE[@]}" up -d $(svc_list "$n") fleet-loggen
    if [ "$n" -lt $MAXN ]; then
      surplus=(); for ((i = n + 1; i <= MAXN; i++)); do surplus+=("fleet-$i"); done
      "${COMPOSE[@]}" stop "${surplus[@]}" >/dev/null 2>&1 || true
    fi
    echo "running fleet size: $n"; "${COMPOSE[@]}" ps --status running fleet-loggen $(svc_list $MAXN) ;;
  down)  # stop+remove only fleet services; volumes (collector identity) kept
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
    echo "== containers (compose project bdl, fleet only)"; docker --context colima-bdl-lab ps -a --filter label=fleet.group --format 'table {{.Names}}\t{{.Status}}\t{{.Label "fleet.agent"}}' | sort
    echo; echo "== memory (limit 256m each)"; ids="$(docker --context colima-bdl-lab ps -q --filter label=fleet.group)"
    if [ -n "$ids" ]; then docker --context colima-bdl-lab stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}' $ids; else echo "(none running)"; fi
    echo; echo "== Bindplane collectors (bdl-fleet-*)"
    if bp get collectors --limit 100 --sort name 2>/dev/null | grep -E '^ID|bdl-fleet-'; then :; else echo "(no bdl-fleet collectors visible / CLI not authorised)"; fi
    echo; echo "== Bindplane rollouts (bdl-fleet-*)"; bp get rollouts 2>/dev/null | grep -E '^NAME|bdl-fleet-' || echo "(none)" ;;
  apply)  # create/update destination + all 5 configs (bdl-* only), then start first rollout
    bp apply -f "$CFGDIR/bdl-dest-fleet-otlp.yaml"
    for g in "${GROUPS_LIST[@]}"; do bp apply -f "$(cfg_file "$g")"; done
    for g in "${GROUPS_LIST[@]}"; do bp rollout start "bdl-fleet-$g" 2>&1 | tail -1 || true; done ;;
  rollout)  # <group> [variant] [-- rollout flags]
    g="${1:?GROUP required}"; v="${2:-}"; shift 2 || shift $#
    f="$(cfg_file "$g" "$v")"; [ -f "$f" ] || die "missing $f"
    bp apply -f "$f"; bp rollout start "bdl-fleet-$g" "$@"; echo; bp rollout status "bdl-fleet-$g" ;;
  rollback)  # <group>  (re-apply the committed base file = roll forward to known-good spec)
    g="${1:?GROUP required}"; f="$(cfg_file "$g")"
    echo "== version history (before)"; bp get rollouts "bdl-fleet-$g" --history || true
    bp apply -f "$f"; bp rollout start "bdl-fleet-$g"; echo; bp rollout status "bdl-fleet-$g"
    echo; echo "== version history (after)"; bp get rollouts "bdl-fleet-$g" --history || true ;;
  history) g="${1:?GROUP}"; valid_group "$g"; bp get rollouts "bdl-fleet-$g" --history ;;
  prune)  # delete DISCONNECTED collectors of our fleet configs only
    [ "${CONFIRM:-}" = yes ] || die "set CONFIRM=yes (deletes disconnected bdl-fleet collectors in Bindplane)"
    for g in "${GROUPS_LIST[@]}"; do bp delete collectors --selector "configuration=bdl-fleet-$g" --query "status:disconnected" || true; done ;;
  *) die "usage: fleet.sh up|scale|down|stop-svc|start-svc|status|apply|rollout|rollback|history|prune" ;;
esac
