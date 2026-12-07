#!/usr/bin/env bash
# Render + apply ONLY bdl-dest-s3 (mode 600 in .build/archiving). Usage: archive-apply.sh [--dry-run]
. "$(dirname "$0")/s3-lib.sh"
S3_ENDPOINT="${S3_ENDPOINT:-http://s3:8333}"; export S3_ENDPOINT
out=.build/archiving/bdl-dest-s3.yaml
render configurations/archiving/bdl-dest-s3.yaml "$out" S3_REGION S3_BUCKET S3_ENDPOINT S3_ACCESS_KEY S3_SECRET_KEY S3_ARCHIVE_PREFIX
if [ "${1:-}" = --dry-run ]; then echo "rendered $out (dry-run, not applied)"; exit 0; fi
bindplane apply -f "$out"
