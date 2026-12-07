#!/usr/bin/env bash
# Idempotent: network + named volumes declared in core.yml (compose labels), no containers. Existing objects untouched.
set -euo pipefail
. "$(dirname "$0")/lib.sh"; cd "$BDL_ROOT"
scripts/ensure-network.sh
# lines look like `  <key>: { name: bdl_x, ... }`; the compose volume label must be the KEY (elasticsearch-data differs from its name)
grep -E '^  [a-z0-9_-]+: *\{ *name: *bdl_' infrastructure/compose/core.yml | sed -E 's/^  ([a-z0-9_-]+): *\{ *name: *(bdl_[a-z0-9_-]+).*/\1 \2/' | while read -r key v; do
  if docker volume inspect "$v" >/dev/null 2>&1; then ok "volume $v exists"; else
    labels=(--label com.docker.compose.project=bdl --label "com.docker.compose.volume=$key")
    [ "$key" = elasticsearch-data ] || labels+=(--label lab=bindplane-demo-lab)
    docker volume create "${labels[@]}" "$v" >/dev/null && ok "volume $v created"; fi
done
