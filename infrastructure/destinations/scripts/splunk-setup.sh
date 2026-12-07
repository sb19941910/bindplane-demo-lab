#!/usr/bin/env bash
# Idempotent: create index bdl_test via Splunk management REST (8089).
set -euo pipefail
cd "$(dirname "$0")/../../.."; set -a; . ./.env; set +a
code=$(curl -sk -o /dev/null -w '%{http_code}' -u "admin:$SPLUNK_PASSWORD" https://127.0.0.1:8089/services/data/indexes -d name=bdl_test -d maxTotalDataSizeMB=2048)
case "$code" in 201) echo "index bdl_test created";; 409) echo "index bdl_test exists";; *) echo "index create failed: HTTP $code"; exit 1;; esac
