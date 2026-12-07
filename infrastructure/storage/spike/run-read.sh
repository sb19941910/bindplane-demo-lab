#!/usr/bin/env bash
# usage: [RH_CFG=read.yaml] [RH_NAME=bdl-spike-reader] run-read.sh <start> <end> [extra docker args]
set -a; . ./.env; set +a
exec docker run --rm --name "${RH_NAME:-bdl-spike-reader}" --network bdl-net --label lab=bindplane-demo-lab -e S3_REGION -e S3_BUCKET \
  -e AWS_ACCESS_KEY_ID=$S3_ACCESS_KEY -e AWS_SECRET_ACCESS_KEY=$S3_SECRET_KEY -e AWS_REGION=$S3_REGION \
  -e AWS_ENDPOINT_URL_S3=${RH_ENDPOINT:-http://s3:8333} -e RH_PREFIX="${RH_PREFIX:-spike}" -e RH_VERBOSITY="${RH_VERBOSITY:-basic}" -e RH_START="$1" -e RH_END="$2" "${@:3}" \
  -v $PWD/infrastructure/storage/spike:/spike:ro --entrypoint /collector/observiq-otel-collector \
  observiq/bindplane-agent:1.113.1 --config /spike/${RH_CFG:-read.yaml}
