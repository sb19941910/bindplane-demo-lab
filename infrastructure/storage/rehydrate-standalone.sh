#!/usr/bin/env bash
# TESTED path: native awss3rehydration receiver (bindplane-agent build) WITHOUT OpAMP, against local S3.
# STANDALONE (this script, no Bindplane): reads objects from s3://$S3_BUCKET/$RH_PREFIX and prints them via the debug exporter.
# MANAGED (needs OpAMP key): `make rehydrate-apply` + `make rehydrate-up` (config bdl-rehydrate, same prefix variable).
#
# usage: rehydrate-standalone.sh <start> <end>        (UTC, YYYY-MM-DDTHH:MM; end minute inclusive, start >= 1 minute before end)
# env:   RH_PREFIX         object prefix to read; default = S3_ARCHIVE_PREFIX (default "archive"), the one bdl-dest-s3 writes
#        FORCE=1 | RESET_CHECKPOINT=1   delete the checkpoint volume first = replay the window on purpose
#        RH_TIMEOUT        seconds to wait for the receiver to finish (default 120)
#        RH_VERBOSITY      debug exporter verbosity: basic (default) | detailed (prints every record)
# Checkpoint: config spike/read-ckpt.yaml (file_storage) in named volume bdl-rehydrate-ckpt, so a 2nd run over the same window processes 0 objects.
# The receiver never exits by itself after "Finished rehydrating objects": this script stops and removes the container, always.
. "$(dirname "$0")/s3-lib.sh"
RH_START="${1:?start}"; RH_END="${2:?end}"
RH_PREFIX="${RH_PREFIX:-$S3_ARCHIVE_PREFIX}"; RH_TIMEOUT="${RH_TIMEOUT:-120}"; RH_VERBOSITY="${RH_VERBOSITY:-basic}"
CKPT=bdl-rehydrate-ckpt; NAME=bdl-rehydrate-standalone
if [ "${FORCE:-}" = 1 ] || [ "${RESET_CHECKPOINT:-}" = 1 ]; then
  docker volume rm "$CKPT" >/dev/null 2>&1 && echo "checkpoint reset ($CKPT removed): window will be replayed" >&2
fi
docker volume inspect "$CKPT" >/dev/null 2>&1 || docker volume create --label lab=bindplane-demo-lab "$CKPT" >/dev/null
docker rm -f "$NAME" >/dev/null 2>&1
cleanup() { docker stop -t 3 "$NAME" >/dev/null 2>&1; docker rm -f "$NAME" >/dev/null 2>&1; }
trap cleanup EXIT INT TERM
docker run -d --name "$NAME" --network bdl-net --label lab=bindplane-demo-lab --user 0 \
  -e S3_REGION -e S3_BUCKET -e AWS_REGION="$S3_REGION" -e RH_PREFIX="$RH_PREFIX" -e RH_VERBOSITY="$RH_VERBOSITY" \
  -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" \
  -e AWS_ENDPOINT_URL_S3=http://s3:8333 -e RH_START="$RH_START" -e RH_END="$RH_END" \
  -v "$BDL_ROOT/infrastructure/storage/spike:/spike:ro" -v "$CKPT:/ckpt" --entrypoint /collector/observiq-otel-collector \
  "${COLLECTOR_IMAGE:-observiq/bindplane-agent}:${COLLECTOR_VERSION:-1.113.1}" --config /spike/read-ckpt.yaml >/dev/null || exit 1
echo "rehydrating s3://$S3_BUCKET/$RH_PREFIX window $RH_START .. $RH_END (checkpoint volume $CKPT)" >&2
rc=0; waited=0
while :; do
  logs=$(docker logs "$NAME" 2>&1)
  case "$logs" in *"Finished rehydrating objects"*) break;; esac
  if [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" != true ]; then rc=1; break; fi   # crashed / invalid window
  [ "$waited" -ge "$RH_TIMEOUT" ] && { echo "timeout after ${RH_TIMEOUT}s" >&2; rc=2; break; }
  sleep 1; waited=$((waited+1))
done
sleep 1; docker logs "$NAME" 2>&1
n=$(docker logs "$NAME" 2>&1 | grep -oE '"number of objects processed":[0-9]+' | head -1 | cut -d: -f2)
[ "$rc" = 0 ] && echo "objects processed: ${n:-0}" >&2
exit "$rc"
