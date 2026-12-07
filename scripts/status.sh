#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"; cd "$BDL_ROOT"
echo "== colima"; colima list 2>&1
if docker info >/dev/null 2>&1; then
  echo "== project bdl containers (context $DOCKER_CONTEXT)"
  docker ps -a --filter label=com.docker.compose.project=bdl --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
  echo "== project bdl volumes/network"
  docker volume ls --filter label=com.docker.compose.project=bdl --format '{{.Name}}'
  docker network ls --filter name=bdl-net --format '{{.Name}} {{.Driver}}'
  echo "== VM"; docker info --format '{{.NCPU}} cpu, {{.MemTotal}} B mem, {{.Architecture}}'
else echo "docker daemon for $DOCKER_CONTEXT not reachable (make colima-up)"; fi
