#!/usr/bin/env bash
# Idempotently create the shared network (default bdl-net) with compose-compatible labels,
# so `docker compose` (modules declare it external) and a compose-created network are indistinguishable.
# Existing network is never modified. Usage: ensure-network.sh [name]   (BDL_NET_NAME also honoured; used for tests)
set -euo pipefail
. "$(dirname "$0")/lib.sh"
net="${1:-${BDL_NET_NAME:-bdl-net}}"
if docker network inspect "$net" >/dev/null 2>&1; then ok "network $net exists"; exit 0; fi
docker network create --driver bridge \
  --label "com.docker.compose.project=$COMPOSE_PROJECT_NAME" \
  --label "com.docker.compose.network=$net" \
  --label "lab=bindplane-demo-lab" "$net" >/dev/null 2>&1 \
  || docker network inspect "$net" >/dev/null 2>&1   # lost a race: fine
ok "network $net created"
