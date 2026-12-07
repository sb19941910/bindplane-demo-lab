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
# Exclusions are narrow: references (${VAR}, env:) never count; placeholder words are only tolerated for the low-specificity
# generic rule. High-specificity rules (keys, tokens) have NO word-based exclusion, so an "example" line cannot hide a real key.
excl() { case "$1" in generic-secret-assign|bindplane-uuid-secret) echo '\$\{|\$[A-Z_]+|env:|example|dummy|changeme|CHANGEME';; *) echo '\$\{[A-Z_]+\}$|env:[A-Za-z_]+\}$';; esac; }
for r in "${rules[@]}"; do
  label="${r%%|*}"; re="${r#*|}"
  # xargs -0 handles odd names; filter out references like ${VAR}, $VAR, env: and docs example words
  hits=$(echo "$files" | tr '\n' '\0' | xargs -0 grep -nIE "$re" 2>/dev/null | grep -vE "$(excl "$label")" | cut -d: -f1,2 || true)
  if [ -n "$hits" ]; then echo "FAIL $label:"; echo "$hits" | sed 's/^/     /'; rc=1; fi
done
# git history pass: every commit on every ref (CI checks out fetch-depth: 0). Prints commit short id + path + rule only, never content.
if [ -d .git ] && git rev-parse --verify -q HEAD >/dev/null 2>&1; then
  revs=$(git rev-list --all)
  nrev=$(echo "$revs" | wc -l | tr -d ' ')
  hist_rc=0
  for r in "${rules[@]}"; do
    label="${r%%|*}"; re="${r#*|}"
    # shellcheck disable=SC2086
    hh=$(git grep -nIE "$re" $revs -- . ':(exclude).env' 2>/dev/null | grep -vE "$(excl "$label")" | awk -F: '{print substr($1,1,8) " " $2 ":" $3}' | sort -u || true)
    if [ -n "$hh" ]; then echo "FAIL history $label:"; echo "$hh" | sed 's/^/     /'; hist_rc=1; fi
  done
  # a tracked .env in any commit
  if git log --all --name-only --pretty=format: | grep -qx '.env'; then echo "FAIL .env present in git history"; hist_rc=1; fi
  [ $hist_rc -eq 0 ] && echo "OK   history scan: $nrev commit(s), no findings" || rc=1
elif [ -d .git ]; then echo "OK   history scan: no commits yet"; else echo "WARN no .git: history scan skipped"; fi
# .env must not be tracked (best effort when git is present)
if [ -d .git ] && git ls-files --error-unmatch .env >/dev/null 2>&1; then echo "FAIL .env is tracked"; rc=1; fi
[ $rc -eq 0 ] && echo "OK   secret scan: no findings"
exit $rc
