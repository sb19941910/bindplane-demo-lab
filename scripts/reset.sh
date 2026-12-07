#!/usr/bin/env bash
# Safe reset: removes ONLY compose project "bdl" (containers, network, volumes). Asks unless CONFIRM=yes.
set -euo pipefail
. "$(dirname "$0")/lib.sh"; cd "$BDL_ROOT"
echo "Will remove ALL containers, volumes (bdl_*) and network of compose project 'bdl' in context $DOCKER_CONTEXT."
if [ "${CONFIRM:-}" != yes ]; then read -r -p "Type 'bdl' to continue: " a; [ "$a" = bdl ] || { echo aborted; exit 1; }; fi
PROFILES="splunk storage fleet rehydrate scenario" scripts/compose.sh down -v --remove-orphans
# leftovers carrying the project label only
ids=$(docker ps -aq --filter label=com.docker.compose.project=bdl); [ -z "$ids" ] || docker rm -f $ids
vols=$(docker volume ls -q --filter label=com.docker.compose.project=bdl); [ -z "$vols" ] || docker volume rm $vols
ok "project bdl reset"
