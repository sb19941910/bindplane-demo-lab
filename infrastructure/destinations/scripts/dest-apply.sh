#!/usr/bin/env bash
# Render + apply bdl-dest-* destinations. Usage: dest-apply.sh [elasticsearch|splunk|dynatrace|all] [--dry-run]
# Only bdl-dest-* resources are touched. Secrets are expanded from .env into .build/destinations (600), never printed.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd "$(dirname "$0")/../../.."
which="${1:-all}"; dry="${2:-}"
[ -f .env ] || { echo "no .env"; exit 1; }
set -a; . ./.env; set +a
out=.build/destinations; mkdir -p "$out"; chmod 700 .build "$out"
# bash 3.2 compatible (macOS): no associative arrays
need() { case "$1" in elasticsearch) echo ELASTIC_PASSWORD;; splunk) echo SPLUNK_HEC_TOKEN;; dynatrace) echo "DT_ENV_ID DT_API_TOKEN";; *) echo "unknown destination $1" >&2; exit 2;; esac; }
subst() { case "$1" in elasticsearch) echo '${ELASTIC_PASSWORD}';; splunk) echo '${SPLUNK_HEC_TOKEN}';; dynatrace) echo '${DT_ENV_ID} ${DT_API_TOKEN}';; esac; }
if [ "$which" = all ]; then set -- elasticsearch splunk dynatrace; else set -- "$which"; fi
for d in "$@"; do
  for v in $(need $d); do [ -n "${!v:-}" ] || { echo "skip $d: $v unset"; continue 2; }; done
  f="$out/bdl-dest-$d.yaml"; umask 077
  if command -v envsubst >/dev/null; then envsubst "$(subst $d)" < "configurations/destinations/bdl-dest-$d.yaml" > "$f"
  else python3 -I - "$d" "$(subst $d)" <<'PY' > "$f"
import os,sys,re
d,vs=sys.argv[1],sys.argv[2]
t=open(f"configurations/destinations/bdl-dest-{d}.yaml").read()
for v in re.findall(r"\$\{(\w+)\}",vs): t=t.replace("${%s}"%v,os.environ[v])
print(t,end="")
PY
  fi
  chmod 600 "$f"
  if [ "$dry" = --dry-run ]; then echo "rendered $f (dry-run, not applied)"; else bindplane apply -f "$f"; fi
done
