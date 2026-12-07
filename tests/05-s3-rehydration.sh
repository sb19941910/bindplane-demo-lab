#!/usr/bin/env bash
# S3 / REHYDRATION: s3-up idempotency, archive dry-run, s3-inspect OTLP validity, standalone rehydration: time window semantics,
# original timestamps, checkpoint (2nd run must process 0). Uses synthetic objects under archive/year=2026/month=01/day=01 (removed at end).
AREA=s3-rehydration; . "$(dirname "$0")/lib/common.sh"; need_env
set -a; . ./.env; set +a
B="${S3_BUCKET:-bdl-archive}"; mkdir -p .build; T=$(mktemp -d "$ROOT/.build/t05.XXXXXX"); trap 'rm -rf "$T"; docker rm -f bdl-rehydrate-standalone bdl-test-ckpt-run >/dev/null 2>&1; docker volume rm bdl-test-ckpt bdl-rehydrate-ckpt >/dev/null 2>&1' EXIT
awsc() { docker run --rm --network bdl-net -v "$T:/d" -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" -e AWS_DEFAULT_REGION="${S3_REGION:-us-east-1}" -e AWS_ENDPOINT_URL_S3=http://s3:8333 amazon/aws-cli:2.22.35 "$@"; }
# --- s3-up idempotent
for i in 1 2; do make s3-up >"$T/up$i" 2>&1 && grep -q "bucket $B ready" "$T/up$i" && r=ok || r=bad; [ $r = ok ] && pass "s3.up-run$i" "make s3-up rc=0, bucket ready" || fail "s3.up-run$i" "make s3-up failed"; done
[ "$(docker ps -q -f name=bdl-s3-1 | wc -l | tr -d ' ')" = 1 ] && pass s3.single "exactly one s3 container after repeated s3-up" || fail s3.single "container count != 1"
[ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8333/$B)" = 403 ] && pass s3.auth "anonymous S3 access rejected (403)" || fail s3.auth "bucket reachable anonymously"
# --- demo-archive: standalone part = dry-run render
make archive-apply ARGS=--dry-run >/dev/null 2>&1 && [ "$(stat -f %Lp .build/archiving/bdl-dest-s3.yaml)" = 600 ] && pass s3.archive-render "archive-apply --dry-run renders bdl-dest-s3.yaml (mode 600)" || fail s3.archive-render "render failed or mode != 600"
grep -qE 'name: marshaler|logs_marshaler, value: otlp_json' configurations/archiving/bdl-dest-s3.yaml && pass s3.archive-otlp "archive destination uses otlp_json (rehydratable)" || fail s3.archive-otlp "marshaler not otlp_json"
skip s3.archive-live "NOT-TESTED: bdl-dest-s3 attached to bdl-gateway writing real archive/ objects needs the managed gateway (OpAMP key); make demo-archive also applies to Bindplane SaaS (not run)"
# --- synthetic archive objects (stand-in for what the awss3 exporter writes: OTLP JSON, gzip, minute partitions)
python3 -I - "$T" <<'PY'
import gzip,json,sys,os
t=sys.argv[1]
for m,ts,body in ((0,1577836800,"val-rec-0 stamped 2020-01-01"),(1,1577840400,"val-rec-1 stamped 2020-01-01T01"),(2,1577844000,"val-rec-2 stamped 2020-01-01T02")):
    d={"resourceLogs":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"bdl-validation"}}]},"scopeLogs":[{"scope":{},"logRecords":[{"timeUnixNano":str(ts)+"000000000","severityText":"INFO","body":{"stringValue":body}}]}]}]}
    open(os.path.join(t,f"o{m}.gz"),"wb").write(gzip.compress(json.dumps(d).encode()))
PY
for m in 0 1 2; do awsc s3 cp /d/o$m.gz "s3://$B/archive/year=2026/month=01/day=01/hour=00/minute=0$m/logs_validation$m.json.gz" >/dev/null 2>&1 || fail s3.seed "upload minute $m failed"; done
out=$(make s3-inspect PREFIX=archive/year=2026/month=01/ 2>&1); echo "$out" | grep -q 'Total Objects: 3' && echo "$out" | grep -q 'valid OTLP JSON: resourceLogs' && pass s3.inspect "s3-inspect lists 3 objects and newest decodes as valid OTLP JSON" || fail s3.inspect "s3-inspect output unexpected"
# --- rehydration runner: start, wait for 'Finished rehydrating objects' (receiver does not exit by itself), stop, parse
IMG="${COLLECTOR_IMAGE:-observiq/bindplane-agent}:${COLLECTOR_VERSION:-1.113.1}"
rh() { # rh <make|ckpt> <start> <end> -> prints "objects processed records" ; log in $T/rh.log
  local mode="$1" a="$2" b="$3"; : > "$T/rh.log"
  if [ "$mode" = make ]; then RH_VERBOSITY=detailed FORCE=1 make rehydrate-standalone START="$a" END="$b" >"$T/rh.log" 2>&1 &
  elif [ "$mode" = makeckpt ]; then make rehydrate-standalone START="$a" END="$b" >"$T/rh.log" 2>&1 &
  else RH_PREFIX=archive RH_CFG=read-ckpt.yaml RH_NAME=bdl-test-ckpt-run infrastructure/storage/spike/run-read.sh "$a" "$b" -v bdl-test-ckpt:/ckpt --user 0 >"$T/rh.log" 2>&1 & fi
  local pid=$!; for i in $(seq 1 45); do grep -q 'Finished rehydrating objects\|"level":"fatal"' "$T/rh.log" && break; sleep 1; done
  docker stop bdl-rehydrate-standalone bdl-test-ckpt-run >/dev/null 2>&1; wait $pid 2>/dev/null
  local p; p=$(grep -oE '"number of objects processed":[0-9]+' "$T/rh.log" | head -1 | cut -d: -f2); echo "${p:--1} $(grep -oE 'LogRecord #[0-9]+' "$T/rh.log" | wc -l | tr -d ' ')"
}
# time-range semantics (partition minute, end inclusive)
r=$(rh make 2026-01-01T00:00 2026-01-01T00:02); [ "${r% *}" = 3 ] && pass s3.window-all "window 00:00-00:02 -> 3 objects (end minute inclusive)" || fail s3.window-all "got '$r'"
r=$(rh make 2026-01-01T00:00 2026-01-01T00:01); [ "${r% *}" = 2 ] && [ "${r#* }" = 2 ] && pass s3.window-partial "window 00:00-00:01 -> 2 objects / 2 records (minute 02 excluded)" || fail s3.window-partial "got '$r'"
r=$(rh make 2026-01-01T05:00 2026-01-01T05:05); [ "${r% *}" = 0 ] && pass s3.window-empty "window with no objects -> 0 processed" || fail s3.window-empty "got '$r'"
make rehydrate-standalone START=2026-01-01T00:00 END=2026-01-01T00:00 >"$T/bad.log" 2>&1 && fail s3.window-invalid "start==end accepted" || { grep -q 'at least one minute' "$T/bad.log" && pass s3.window-invalid "start==end rejected by receiver (min 1 minute)" || fail s3.window-invalid "rejected for another reason"; }
# original timestamps preserved
rh make 2026-01-01T00:00 2026-01-01T00:02 >/dev/null
grep -q 'Timestamp: 2020-01-01 00:00:00 +0000 UTC' "$T/rh.log" && grep -q 'Timestamp: 2020-01-01 01:00:00 +0000 UTC' "$T/rh.log" && pass s3.orig-timestamp "records keep original Timestamp (2020-01-01), not the archive partition time (2026-01-01)" || fail s3.orig-timestamp "timestamps rewritten"
# checkpoint: make target (read.yaml) vs checkpointed config (read-ckpt.yaml)
a=$(rh make 2026-01-01T00:00 2026-01-01T00:02); b=$(rh makeckpt 2026-01-01T00:00 2026-01-01T00:02)
[ "${a% *}" = 3 ] && [ "${b% *}" = 0 ] && pass s3.make-checkpoint "make rehydrate-standalone: FORCE=1 run processed 3, plain re-run processed 0" || fail s3.make-checkpoint "make rehydrate-standalone: run1 processed ${a% *}, run2 processed ${b% *} (expected 3 then 0)"
b=$(rh make 2026-01-01T00:00 2026-01-01T00:02); [ "${b% *}" = 3 ] && pass s3.force-replay "FORCE=1 replays the window on purpose (3 objects)" || fail s3.force-replay "got '$b'"
[ -z "$(docker ps -a --format '{{.Names}}' | grep -E '^bdl-rehydrate-standalone$')" ] && pass s3.no-linger "standalone rehydrate container does not linger" || fail s3.no-linger "container bdl-rehydrate-standalone still exists"
docker volume rm bdl-test-ckpt >/dev/null 2>&1
a=$(rh ckpt 2026-01-01T00:00 2026-01-01T00:02); b=$(rh ckpt 2026-01-01T00:00 2026-01-01T00:02)
[ "${a% *}" = 3 ] && [ "${b% *}" = 0 ] && pass s3.ckpt-config "read-ckpt.yaml (file_storage): run1 processed 3, run2 processed 0" || fail s3.ckpt-config "run1 '${a}', run2 '${b}'"
# prefix coupling
grep -q 'S3_ARCHIVE_PREFIX' configurations/archiving/bdl-dest-s3.yaml && grep -q 'S3_ARCHIVE_PREFIX' configurations/rehydration/bdl-rehydrate.yaml && grep -q 'RH_PREFIX:-\$S3_ARCHIVE_PREFIX' infrastructure/storage/rehydrate-standalone.sh && grep -q 'RH_PREFIX' infrastructure/storage/spike/read-ckpt.yaml && ! grep -qE 's3_prefix: [a-z]' infrastructure/storage/spike/read-ckpt.yaml && pass s3.prefix-coupling "archive destination, managed rehydrate and standalone rehydrate share S3_ARCHIVE_PREFIX (default archive)" || fail s3.prefix-coupling "prefix is not derived from one variable"
skip s3.managed-rehydrate "NOT-TESTED: Bindplane-managed bdl-rehydrate config/rehydrator service need BINDPLANE_OPAMP_ENDPOINT/BINDPLANE_SECRET_KEY and apply to SaaS"
# cleanup synthetic objects
awsc s3 rm "s3://$B/archive/year=2026/month=01/" --recursive >/dev/null 2>&1 && pass s3.cleanup "synthetic objects removed" || fail s3.cleanup "could not remove synthetic objects"
finish
