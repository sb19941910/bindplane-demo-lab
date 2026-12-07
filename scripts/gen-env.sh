#!/usr/bin/env bash
# Create .env from .env.example with random local passwords for empty secret vars. Never prints values.
# Idempotent: existing non-empty values in .env are kept. Usage: gen-env.sh [--force-regenerate-secrets]
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cd "$BDL_ROOT"
[ -f .env ] || { cp .env.example .env; ok "created .env from .env.example"; }
chmod 600 .env
rand() { openssl rand -base64 48 | tr -dc "A-Za-z0-9" | cut -c1-"${1:-24}"; }
# Splunk requires a complex password: add fixed classes
for k in ELASTIC_PASSWORD KIBANA_ENCRYPTION_KEY S3_ACCESS_KEY S3_SECRET_KEY SPLUNK_PASSWORD SPLUNK_HEC_TOKEN; do
  cur="$(grep -E "^$k=" .env | head -1 | cut -d= -f2- || true)"
  if [ -z "$cur" ] || [ "${1:-}" = "--force-regenerate-secrets" ]; then
    case $k in
      SPLUNK_PASSWORD) v="Bdl-$(rand 20)-9a" ;;
      SPLUNK_HEC_TOKEN) v="$(rand 8)-$(rand 4)-$(rand 4)-$(rand 4)-$(rand 12)" ;;
      S3_ACCESS_KEY) v="bdl$(rand 12)" ;;
      KIBANA_ENCRYPTION_KEY) v="$(rand 48)" ;;
      *) v="$(rand 28)" ;;
    esac
    if grep -qE "^$k=" .env; then sed -i '' -E "s|^$k=.*|$k=$v|" .env; else echo "$k=$v" >> .env; fi
    ok "generated $k"
  else ok "$k already set (kept)"; fi
done
# Append any key from .env.example that .env lacks (keeps existing values; copies the placeholder default)
while IFS= read -r line; do
  k="${line%%=*}"
  grep -qE "^$k=" .env || { echo "$line" | sed -E 's/[[:space:]]+#.*$//' >> .env; ok "added missing $k (default from .env.example)"; }
done < <(grep -E '^[A-Z][A-Z0-9_]*=' .env.example)
warn "BINDPLANE_OPAMP_ENDPOINT / BINDPLANE_SECRET_KEY / DT_* must be set by hand (never generated)."
