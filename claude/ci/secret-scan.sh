#!/usr/bin/env bash
# Grep-based secret scan over tracked-style files (skips .git, .env, .build, .secrets). Prints file:line and rule, never the secret.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT" || exit 1
rc=0
files=$(find . \( -path ./.git -o -path ./.build -o -path ./.secrets -o -path ./node_modules -o -path ./.venv \) -prune -o -type f \
  ! -name '.env' ! -name '*.pyc' ! -name '*.gz' ! -name '*.png' -print)
# rules: label|regex
rules=(
 'private-key|-----BEGIN [A-Z ]*PRIVATE KEY-----'
 'aws-access-key|AKIA[0-9A-Z]{16}'
 'dynatrace-token|dt0c01\.[A-Z0-9]{24}\.[A-Z0-9]{64}'
 'github-token|gh[pousr]_[A-Za-z0-9]{36,}'
 'slack-token|xox[baprs]-[A-Za-z0-9-]{10,}'
 'bindplane-uuid-secret|(OPAMP_SECRET_KEY|BINDPLANE_SECRET_KEY|BINDPLANE_API_KEY)[:=][[:space:]]*"?[A-Za-z0-9]{20,}'
 'generic-secret-assign|(PASSWORD|SECRET|TOKEN|API_KEY|ACCESS_KEY)[A-Z_]*[[:space:]]*[:=][[:space:]]*"?[A-Za-z0-9+/_-]{16,}"?[[:space:]]*$'
)
for r in "${rules[@]}"; do
  label="${r%%|*}"; re="${r#*|}"
  # xargs -0 handles odd names; filter out references like ${VAR}, $VAR, env: and docs example words
  hits=$(echo "$files" | tr '\n' '\0' | xargs -0 grep -nIE "$re" 2>/dev/null | grep -vE '\$\{|\$[A-Z_]+|env:|example|dummy|changeme|CHANGEME' | cut -d: -f1,2 || true)
  if [ -n "$hits" ]; then echo "FAIL $label:"; echo "$hits" | sed 's/^/     /'; rc=1; fi
done
# .env must not be tracked (best effort when git is present)
if [ -d .git ] && git ls-files --error-unmatch .env >/dev/null 2>&1; then echo "FAIL .env is tracked"; rc=1; fi
[ $rc -eq 0 ] && echo "OK   secret scan: no findings"
exit $rc
