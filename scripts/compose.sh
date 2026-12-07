#!/usr/bin/env bash
# Single entry point for docker compose. Assembles -f from infrastructure/compose/*.yml (core.yml first)
# plus optional .build/compose.scenario.yml; profiles from PROFILES env (space separated).
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cd "$BDL_ROOT"
[ "$(docker context show 2>/dev/null)" = "$DOCKER_CONTEXT" ] || true  # DOCKER_CONTEXT env overrides
args=(--project-name bdl --project-directory "$BDL_ROOT")
[ -f .env ] && args+=(--env-file .env) || args+=(--env-file .env.example)
args+=(-f infrastructure/compose/core.yml)
for f in infrastructure/compose/*.yml; do [ "$(basename "$f")" = core.yml ] || args+=(-f "$f"); done
[ -f .build/compose.scenario.yml ] && args+=(-f .build/compose.scenario.yml)
for p in ${PROFILES:-}; do args+=(--profile "$p"); done
# Mutating subcommands: ensure shared network exists and serialize (see scripts/lock.sh). Read-only ones run unlocked.
sub=""; for a in "$@"; do case "$a" in -*) ;; *) sub="$a"; break;; esac; done
case "$sub" in
  up|run|create|start|restart|down|rm|stop|kill|pull|build)
    if [ "${BDL_LOCK_HELD:-}" != 1 ]; then exec scripts/lock.sh "$0" "$@"; fi
    case "$sub" in up|run|create|start|restart) scripts/ensure-network.sh >/dev/null ;; esac ;;
esac
exec docker compose "${args[@]}" "$@"
