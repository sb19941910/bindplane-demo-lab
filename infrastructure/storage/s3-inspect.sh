#!/usr/bin/env bash
# s3-inspect.sh [prefix] : list objects + sizes, per-minute counts, and validate the newest object as OTLP JSON.
. "$(dirname "$0")/s3-lib.sh"
P="${1:-}"
echo "== objects in s3://$S3_BUCKET/$P"
s3aws $AWSCLI s3 ls "s3://$S3_BUCKET/$P" --recursive --summarize | tail -n 25
newest=$(s3aws $AWSCLI s3 ls "s3://$S3_BUCKET/$P" --recursive | sort | tail -1 | awk '{print $4}')
[ -n "$newest" ] || { echo "(bucket empty)"; exit 0; }
echo "== newest object: $newest (OTLP JSON check)"
s3aws $AWSCLI s3 cp "s3://$S3_BUCKET/$newest" - | python3 -I -c '
import sys,gzip,json
b=sys.stdin.buffer.read()
try: b=gzip.decompress(b)
except OSError: pass
d=json.loads(b); k=[x for x in d if x.startswith("resource")]
n=sum(len(s.get("logRecords",s.get("metrics",s.get("spans",[])))) for r in d[k[0]] for s in r.get("scopeLogs",r.get("scopeMetrics",r.get("scopeSpans",[]))))
print("valid OTLP JSON:", k[0], "records/points/spans:", n)'
