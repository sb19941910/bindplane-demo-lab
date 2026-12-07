# shared helpers (sourced). Never prints secret values.
export PATH="$HOME/.local/bin:$PATH" DOCKER_CONTEXT=colima-bdl-lab
BDL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; cd "$BDL_ROOT"
[ -f .env ] || { echo "no .env (make env)"; exit 1; }
set -a; . ./.env; set +a
# ONE prefix for everything: archive destination writes it, rehydrate (managed + standalone) reads it.
export S3_ARCHIVE_PREFIX="${S3_ARCHIVE_PREFIX:-archive}"
: "${S3_ACCESS_KEY:?S3_ACCESS_KEY unset}" "${S3_SECRET_KEY:?S3_SECRET_KEY unset}" "${S3_BUCKET:=bdl-archive}" "${S3_REGION:=us-east-1}"
[ "$(docker info --format '{{.Name}}' 2>/dev/null)" = colima-bdl-lab ] || { echo "FAIL: daemon is not colima-bdl-lab"; exit 1; }
# aws-cli against the in-network endpoint
s3aws() { docker run --rm --network bdl-net --label lab=bindplane-demo-lab \
  -e AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$S3_SECRET_KEY" -e AWS_DEFAULT_REGION="$S3_REGION" \
  -e AWS_ENDPOINT_URL_S3=http://s3:8333 "$@"; }
AWSCLI=amazon/aws-cli:2.22.35
render() { # render <template> <out> <VAR...>  (envsubst or python fallback; out mode 600)
  local t="$1" o="$2"; shift 2; mkdir -p "$(dirname "$o")"; chmod 700 .build 2>/dev/null || true; umask 077
  python3 -I - "$t" "$@" > "$o" <<'PY'
import os,sys
t=open(sys.argv[1]).read()
for v in sys.argv[2:]:
    val=os.environ.get(v)
    if val is None: sys.exit(f"{v} unset")
    t=t.replace("${%s}"%v,val)
print(t,end="")
PY
  chmod 600 "$o"
}
