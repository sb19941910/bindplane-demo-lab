#!/usr/bin/env bash
# Run a command while holding the lab-wide compose lock (mkdir-based, portable on macOS).
# Re-entrant (BDL_LOCK_HELD=1), stale locks (dead pid) are taken over. Usage: lock.sh <cmd...>
# Env: BDL_LOCK_TIMEOUT seconds (default 600).
set -uo pipefail
. "$(dirname "$0")/lib.sh"
if [ "${BDL_LOCK_HELD:-}" = 1 ]; then exec "$@"; fi
mkdir -p "$BDL_ROOT/.build"
timeout="${BDL_LOCK_TIMEOUT:-600}"; waited=0; announced=0
until mkdir "$BDL_LOCK_DIR" 2>/dev/null; do
  holder="$(cat "$BDL_LOCK_DIR/pid" 2>/dev/null || true)"
  if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
    rm -rf "$BDL_LOCK_DIR"; continue   # stale
  fi
  [ $announced = 0 ] && { warn "waiting for compose lock held by pid ${holder:-?} ($(cat "$BDL_LOCK_DIR/cmd" 2>/dev/null || echo ?))" >&2; announced=1; }
  [ "$waited" -ge "$timeout" ] && { fail "lock timeout after ${timeout}s ($BDL_LOCK_DIR)"; exit 75; }
  sleep 1; waited=$((waited+1))
done
echo $$ > "$BDL_LOCK_DIR/pid"; echo "$*" | cut -c1-120 > "$BDL_LOCK_DIR/cmd"
trap 'rm -rf "$BDL_LOCK_DIR"' EXIT INT TERM HUP
BDL_LOCK_HELD=1 "$@"
