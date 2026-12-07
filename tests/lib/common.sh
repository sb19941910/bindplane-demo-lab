#!/usr/bin/env bash
# Shared test helpers. Never prints .env values. Results: one line per check "STATUS|area|id|detail" appended to $BDL_TEST_RESULTS.
export PATH="$HOME/.local/bin:$PATH" DOCKER_CONTEXT=colima-bdl-lab COMPOSE_PROJECT_NAME=bdl
ROOT="${BDL_TEST_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$ROOT" || exit 2
AREA="${AREA:-misc}"
RESULTS="${BDL_TEST_RESULTS:-$ROOT/.build/test-results.tsv}"; mkdir -p "$ROOT/.build"
FAILS=0
_rec() { printf '%s|%s|%s|%s\n' "$1" "$AREA" "$2" "$3" >> "$RESULTS"; printf '[%-10s] %s: %s\n' "$1" "$2" "$3"; }
pass() { _rec PASS "$1" "${2:-}"; }
fail() { _rec FAIL "$1" "${2:-}"; FAILS=$((FAILS+1)); }
warn() { _rec WARN "$1" "${2:-}"; }
skip() { _rec NOT-TESTED "$1" "${2:-}"; }
# check <id> <description> <cmd...> : PASS if cmd exits 0 (output discarded)
check() { local id="$1" d="$2"; shift 2; if "$@" >/dev/null 2>&1; then pass "$id" "$d"; else fail "$id" "$d"; fi; }
envset()   { grep -qE "^$1=.+" "$ROOT/.env" 2>/dev/null; }   # emptiness check only, value never read out
need_env() { [ -f "$ROOT/.env" ] || { echo "no .env: tests need a configured lab (make env)"; exit 2; }; }
daemon_ok() { [ "$(docker info --format '{{.Name}}' 2>/dev/null)" = colima-bdl-lab ]; }
running()  { docker ps --format '{{.Names}}' | grep -qx "$1"; }
finish() { echo "== $AREA: $FAILS failure(s)"; [ "$FAILS" -eq 0 ]; }
