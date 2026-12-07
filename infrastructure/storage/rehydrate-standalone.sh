#!/usr/bin/env bash
# TESTED path: native awss3rehydration receiver (bindplane-agent build) without OpAMP, against local S3.
# usage: rehydrate-standalone.sh <start> <end> [debug|elastic]   Output: collector log (debug exporter).
. "$(dirname "$0")/s3-lib.sh"
RH_START="${1:?start}"; RH_END="${2:?end}"
exec docker run --rm --name bdl-rehydrate-standalone --network bdl-net --label lab=bindplane-demo-lab \
  -e S3_REGION -e S3_BUCKET -e AWS_REGION="$S3_REGION" \
  -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" \
  -e AWS_ENDPOINT_URL_S3=http://s3:8333 -e RH_START="$RH_START" -e RH_END="$RH_END" \
  -v "$BDL_ROOT/infrastructure/storage/spike:/spike:ro" --entrypoint /collector/observiq-otel-collector \
  "${COLLECTOR_IMAGE:-observiq/bindplane-agent}:${COLLECTOR_VERSION:-1.113.1}" --config /spike/read.yaml
