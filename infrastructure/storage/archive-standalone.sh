#!/usr/bin/env bash
# STANDALONE archive writer (no OpAMP/Bindplane): upstream awss3 exporter writes N sample OTLP-JSON log records to
# s3://$S3_BUCKET/$S3_ARCHIVE_PREFIX/... with the SAME prefix/partition/marshaler/compression as bdl-dest-s3.
# The managed path (gateway -> bdl-dest-s3) writes the identical layout but needs the OpAMP key.
# usage: archive-standalone.sh [count=3]      then: make rehydrate-standalone START= END= (reads the same prefix)
. "$(dirname "$0")/s3-lib.sh"
N="${1:-3}"; NAME=bdl-archive-writer-standalone
docker rm -f "$NAME" >/dev/null 2>&1; trap 'docker rm -f "$NAME" >/dev/null 2>&1' EXIT
docker run -d --name "$NAME" --network bdl-net --label lab=bindplane-demo-lab -e S3_REGION -e S3_BUCKET -e RH_PREFIX="$S3_ARCHIVE_PREFIX" \
  -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" -e AWS_REGION="$S3_REGION" \
  -v "$BDL_ROOT/infrastructure/storage/spike:/spike:ro" --entrypoint /collector/observiq-otel-collector \
  "${COLLECTOR_IMAGE:-observiq/bindplane-agent}:${COLLECTOR_VERSION:-1.113.1}" --config /spike/write.yaml >/dev/null || exit 1
for i in $(seq 1 30); do docker logs "$NAME" 2>&1 | grep -q 'Everything is ready\|Starting HTTP server' && break; sleep 1; done
sleep 2
for i in $(seq 1 "$N"); do
  ts=$(date +%s)000000000
  docker run --rm --network bdl-net --label lab=bindplane-demo-lab --entrypoint curl curlimages/curl:8.11.1 -fsS -o /dev/null \
    -H 'Content-Type: application/json' -d "{\"resourceLogs\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"bdl-standalone-archive\"}}]},\"scopeLogs\":[{\"scope\":{},\"logRecords\":[{\"timeUnixNano\":\"$ts\",\"severityText\":\"INFO\",\"body\":{\"stringValue\":\"standalone archive record $i\"}}]}]}]}" \
    http://$NAME:4318/v1/logs || { echo "send $i failed" >&2; exit 1; }
done
sleep 3; docker stop -t 15 "$NAME" >/dev/null   # graceful stop flushes the exporter
echo "wrote $N records under s3://$S3_BUCKET/$S3_ARCHIVE_PREFIX/ (UTC minute $(date -u +%Y-%m-%dT%H:%M)); inspect: make s3-inspect PREFIX=$S3_ARCHIVE_PREFIX/"
