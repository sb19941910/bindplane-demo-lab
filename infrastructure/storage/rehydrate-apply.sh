#!/usr/bin/env bash
# Render + apply ONLY config bdl-rehydrate for a window.
# usage: rehydrate-apply.sh <start YYYY-MM-DDTHH:MM UTC> <end> [dest=bdl-dest-elasticsearch] [--dry-run]
. "$(dirname "$0")/s3-lib.sh"
RH_START="${1:?start}"; RH_END="${2:?end}"; RH_DEST="${3:-bdl-dest-elasticsearch}"; export RH_START RH_END RH_DEST
case "$RH_DEST" in bdl-dest-elasticsearch|bdl-dest-splunk|bdl-dest-dynatrace) ;; *) echo "RH_DEST must be a bdl-dest-* destination"; exit 2;; esac
out=.build/rehydration/bdl-rehydrate.yaml
render configurations/rehydration/bdl-rehydrate.yaml "$out" S3_REGION S3_BUCKET S3_ARCHIVE_PREFIX RH_START RH_END RH_DEST
if [ "${4:-}" = --dry-run ]; then echo "rendered $out (dry-run)"; exit 0; fi
bindplane apply -f "$out"
