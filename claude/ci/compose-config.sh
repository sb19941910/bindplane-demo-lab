#!/usr/bin/env bash
# Validate every compose module and every profile with a dummy env (no real .env, no daemon needed).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT" || exit 1
export PATH="$HOME/.local/bin:$PATH"
if docker compose version >/dev/null 2>&1; then DC=(docker compose); elif command -v docker-compose >/dev/null 2>&1; then DC=(docker-compose); else echo "FAIL: no docker compose"; exit 1; fi
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
# dummy env: every key from .env.example, empty values replaced by "dummy"
grep -vE '^\s*(#|$)' .env.example | sed -E 's/[[:space:]]+#.*$//' | awk -F= '{k=$1; v=substr($0,length(k)+2); if (v=="") v="dummy"; print k"="v}' > "$tmp"
files=(-f infrastructure/compose/core.yml)
for f in infrastructure/compose/*.yml; do [ "$(basename "$f")" = core.yml ] || files+=(-f "$f"); done
[ -f .build/compose.scenario.yml ] && files+=(-f .build/compose.scenario.yml)
rc=0
run() { # label, profiles...
  local label="$1"; shift; local args=()
  for p in "$@"; do args+=(--profile "$p"); done
  if out=$("${DC[@]}" --project-name bdl --project-directory "$ROOT" --env-file "$tmp" "${files[@]}" ${args[@]+"${args[@]}"} config --services 2>&1); then
    echo "OK   $label: $(echo "$out" | wc -l | tr -d ' ') services"
  else echo "FAIL $label"; echo "$out" | sed 's/^/     /'; rc=1; fi
}
run "no profile"
for p in splunk storage fleet; do run "profile $p" "$p"; done
run "profiles storage+rehydrate" storage rehydrate
run "all profiles" splunk storage rehydrate fleet
# each module together with core alone
for f in infrastructure/compose/*.yml; do
  b="$(basename "$f")"; [ "$b" = core.yml ] && continue
  if "${DC[@]}" --project-name bdl --project-directory "$ROOT" --env-file "$tmp" -f infrastructure/compose/core.yml -f "$f" --profile splunk --profile storage --profile rehydrate --profile fleet config -q 2>/tmp/bdl-ci-err.$$; then echo "OK   core + $b"; else echo "WARN core + $b standalone (may need sibling module): $(head -1 /tmp/bdl-ci-err.$$)"; fi
done; rm -f /tmp/bdl-ci-err.$$
exit $rc
