#!/usr/bin/env bash
# SECURITY: secret scan (worktree + full git history, exact .env values compared in-process, only paths printed), .env mode/ignore,
# compose hygiene, default passwords, destination secret refs, TLS-skip-verify documented.
AREA=security; . "$(dirname "$0")/lib/common.sh"; need_env
out=$(python3 -I tests/lib/secret_scan.py "$ROOT" 2>&1); rc=$?
echo "$out" | sed 's/^/    /'
[ $rc -eq 0 ] && pass sec.scan "no secrets in worktree, .build perms ok, git history clean" || fail sec.scan "findings above (paths only)"
echo "$out" | grep -q 'HISTORY' && pass sec.history "git history scanned: $(echo "$out" | grep -o 'HISTORY: [0-9]* commit(s), [0-9]* added/removed lines')" || fail sec.history "history scan did not run"
[ "$(stat -f %Lp .env)" = 600 ] && pass sec.env-mode ".env mode 600" || fail sec.env-mode ".env mode $(stat -f %Lp .env)"
git check-ignore -q .env && ! git ls-files --error-unmatch .env >/dev/null 2>&1 && pass sec.env-ignored ".env ignored and untracked" || fail sec.env-ignored ".env tracked or not ignored"
git check-ignore -q .build/x && pass sec.build-ignored ".build/ ignored" || fail sec.build-ignored ".build/ not ignored"
[ "$(stat -f %Lp .build)" = 700 ] && pass sec.build-mode ".build mode 700" || fail sec.build-mode ".build mode $(stat -f %Lp .build)"
bad=$(find .build -type f \( -path '.build/destinations/*' -o -path '.build/archiving/*' -o -path '.build/pipelines/*' \) -perm +077 2>/dev/null | head)
[ -z "$bad" ] && pass sec.rendered-mode "rendered destination/archive/pipeline files are mode 600" || fail sec.rendered-mode "group/world readable: $bad"
# compose: literal credentials
lit=$(grep -nE '(PASSWORD|SECRET|TOKEN|KEY)[A-Z_]*: *["'\'']?[^$"'\'' ][^ ]*' infrastructure/compose/*.yml | grep -vE '\$\{|ENCRYPTIONKEY: *\$|_FILE' | grep -vE '^\S+:[0-9]+:\s*#' || true)
[ -z "$lit" ] && pass sec.compose-literals "no literal credentials in compose files (all via \${VAR})" || fail sec.compose-literals "$lit"
grep -nE 'ELASTIC_PASSWORD|SPLUNK_PASSWORD|SPLUNK_HEC_TOKEN|S3_SECRET_KEY|KIBANA_ENCRYPTION_KEY' infrastructure/compose/*.yml | grep -vE '\$\{|\$\$' | grep -vE '^\S+:[0-9]+:\s*#' >/dev/null && fail sec.compose-vars "secret var referenced without \${} expansion" || pass sec.compose-vars "secret vars only via \${VAR}"
grep -nE 'ELASTIC_PASSWORD:\s*\$\{ELASTIC_PASSWORD:\?|SPLUNK_PASSWORD: \$\{SPLUNK_PASSWORD:\?|S3_SECRET_KEY:\?' infrastructure/compose/*.yml >/dev/null && pass sec.required-vars "secrets use required-variable syntax (\${VAR:?}) so empty values abort" || fail sec.required-vars "missing :? guards"
# default passwords
grep -rniE 'changeme|password123|admin:admin|passw0rd|elastic:elastic' infrastructure scripts configurations scenarios Makefile make docs README.md --exclude-dir=validation 2>/dev/null >/dev/null && fail sec.default-pw "default password string present in repo" || pass sec.default-pw "no default-password strings in repo"
# destinations use placeholders / sensitive flags
bad=""; for f in configurations/destinations/*.yaml configurations/archiving/*.yaml; do grep -nE 'name: (password|token|api_token|secret_key|access_key|secret)' "$f" | grep -vE '\$\{' >/dev/null && bad="$bad $f"; done
[ -z "$bad" ] && pass sec.dest-placeholders "destination files hold \${VAR} placeholders only" || fail sec.dest-placeholders "literal secret in:$bad"
for f in configurations/destinations/*.yaml configurations/archiving/*.yaml; do grep -qE 'sensitive: true' "$f" || echo "$f"; done | grep . >/tmp/bdl-sens.$$ && fail sec.dest-sensitive "no sensitive:true in: $(tr '\n' ' ' </tmp/bdl-sens.$$)" || pass sec.dest-sensitive "all destination files mark secrets sensitive:true"
rm -f /tmp/bdl-sens.$$
set -a; . ./.env; set +a
bindplane get destination bdl-dest-splunk -o yaml 2>/dev/null | grep -qF -- "$SPLUNK_HEC_TOKEN" && fail sec.bp-masked "Splunk HEC token readable via bindplane get" || pass sec.bp-masked "Splunk HEC token not readable via bindplane get"
# TLS skip verify noted
grep -q 'insecure_skip_verify, value: true' configurations/destinations/bdl-dest-splunk.yaml && grep -rqiE 'insecure_skip_verify' docs/demos/multi-destination.md && pass sec.tls-skip "insecure_skip_verify on Splunk HEC is documented as lab-only" || fail sec.tls-skip "TLS skip verify undocumented"
grep -rqiE 'tls|insecure|skip.verify' docs/validation/known-limitations.md 2>/dev/null && pass sec.tls-noted-limitations "TLS skip-verify listed in known-limitations.md" || fail sec.tls-noted-limitations "not listed in docs/validation/known-limitations.md"
# data-plane containers: OpAMP secret only, no Bindplane API key
grep -rnE 'BINDPLANE_API_KEY|BINDPLANE_PASSWORD' infrastructure/compose/*.yml >/dev/null && fail sec.no-api-key-in-containers "API key referenced in compose" || pass sec.no-api-key-in-containers "compose files reference only OpAMP vars, no Bindplane API key"
# CI scan limits
grep -q 'git log' claude/ci/secret-scan.sh && pass sec.ci-history "CI secret scan covers git history" || fail sec.ci-history "claude/ci/secret-scan.sh scans files only, not git history (workflow checks out fetch-depth 0 but never uses it)"
finish
