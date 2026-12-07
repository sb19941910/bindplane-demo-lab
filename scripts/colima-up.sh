#!/usr/bin/env bash
# Create/start Colima profile bdl-lab. Never touches other profiles.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cfgdir="$HOME/.colima/$BDL_PROFILE"
if colima list 2>/dev/null | awk -v p="$BDL_PROFILE" '$1==p && $2=="Running"{f=1} END{exit !f}'; then
  ok "colima profile $BDL_PROFILE already running"; exit 0
fi
if [ ! -f "$cfgdir/colima.yaml" ]; then
  mkdir -p "$cfgdir"; cp "$BDL_ROOT/infrastructure/colima/bdl-lab.yaml" "$cfgdir/colima.yaml"
  ok "installed template into $cfgdir/colima.yaml"
fi
colima start --profile "$BDL_PROFILE" --activate=false
docker --context "$DOCKER_CONTEXT" info --format '{{.Name}} {{.NCPU}}cpu {{.MemTotal}}B {{.Architecture}}'
