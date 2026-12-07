#!/usr/bin/env bash
# Idempotent: network + named volumes declared in core.yml (compose labels), no containers. Existing objects untouched.
set -euo pipefail
. "$(dirname "$0")/lib.sh"; cd "$BDL_ROOT"
scripts/ensure-network.sh
for v in $(grep -oE '^  (bdl_[a-z0-9_-]+):' infrastructure/compose/core.yml | tr -d ' :'); do
  if docker volume inspect "$v" >/dev/null 2>&1; then ok "volume $v exists"; else
    docker volume create --label com.docker.compose.project=bdl --label "com.docker.compose.volume=$v" --label lab=bindplane-demo-lab "$v" >/dev/null && ok "volume $v created"; fi
done
