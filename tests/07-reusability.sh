#!/usr/bin/env bash
# REUSABILITY: fresh git clone (what a colleague gets), CI scripts there, doctor with placeholder .env and with `make env`,
# README make targets exist, prompts 01-10 complete, CI workflow lint. Never starts containers; the clone only runs read-only/offline targets.
AREA=reusability; . "$(dirname "$0")/lib/common.sh"
C=$(mktemp -d); trap 'rm -rf "$C"' EXIT
git clone -q "$ROOT" "$C/lab" 2>/dev/null && pass reuse.clone "fresh clone of local repo at $(git -C "$C/lab" rev-parse --short HEAD)" || { fail reuse.clone "git clone failed"; finish; exit $?; }
( cd "$C/lab"
  [ ! -f .env ] && echo "no .env in clone (correct: ignored)" >/dev/null )
[ ! -f "$C/lab/.env" ] && pass reuse.no-env-in-clone "clone contains no .env" || fail reuse.no-env-in-clone ".env present in clone"
[ -f "$C/lab/.env.example" ] && pass reuse.env-example ".env.example present" || fail reuse.env-example ".env.example missing"
# CI suite in the clone (no .env)
( cd "$C/lab" && bash claude/ci/run-all.sh >"$C/ci.log" 2>&1 ); rc=$?
[ $rc -eq 0 ] && pass reuse.ci-run-all "claude/ci/run-all.sh in fresh clone: $(tail -1 "$C/ci.log")" || fail reuse.ci-run-all "run-all failed in clone: $(grep -E 'FAIL' "$C/ci.log" | head -3 | tr '\n' ';')"
grep -q 'yamllint: SKIP' "$C/ci.log" && skip reuse.ci-yamllint "yamllint not installed locally (pip install yamllint); CI installs it" || pass reuse.ci-yamllint "yamllint step executed"
# doctor, colleague without .env
( cd "$C/lab" && make doctor >"$C/d0.log" 2>&1 ); r0=$?
[ $r0 -ne 0 ] && grep -q '.env missing' "$C/d0.log" && pass reuse.doctor-no-env "doctor without .env fails and points to 'make setup' (rc=$r0)" || fail reuse.doctor-no-env "doctor without .env rc=$r0"
# doctor with placeholder .env.example copy
cp "$C/lab/.env.example" "$C/lab/.env"; chmod 600 "$C/lab/.env"
( cd "$C/lab" && make doctor >"$C/d1.log" 2>&1 ); r1=$?
if [ $r1 -ne 0 ] && grep -q 'compose config invalid' "$C/d1.log"; then pass reuse.doctor-placeholders "placeholder .env: doctor fails on 'compose config invalid' (empty ELASTIC_PASSWORD etc.); WARN lines say 'make setup'"; else fail reuse.doctor-placeholders "unexpected doctor rc=$r1 with placeholder env"; fi
grep -q 'empty (make setup)' "$C/d1.log" && grep -q 'compose config invalid' "$C/d1.log" && ! grep -qiE 'required variable' "$C/d1.log" && warn reuse.doctor-message " doctor prints 'compose config invalid' without the reason (required variable ELASTIC_PASSWORD missing); colleague must infer 'make env'"
# make env then doctor
rm -f "$C/lab/.env"; ( cd "$C/lab" && make env >"$C/env.log" 2>&1 ); [ "$(stat -f %Lp "$C/lab/.env" 2>/dev/null)" = 600 ] && pass reuse.make-env "make env creates .env mode 600" || fail reuse.make-env "make env failed"
( cd "$C/lab" && make doctor >"$C/d2.log" 2>&1 ); r2=$?
[ $r2 -eq 0 ] && pass reuse.doctor-after-env "doctor passes after make env (OpAMP vars empty -> WARN only)" || fail reuse.doctor-after-env "doctor rc=$r2 after make env"
grep -q 'OPAMP_ENDPOINT EMPTY' "$C/d2.log" && pass reuse.opamp-hint "doctor tells the colleague where to get OpAMP endpoint/key" || fail reuse.opamp-hint "no OpAMP hint"
( cd "$C/lab" && make pipeline-check >/dev/null 2>&1 ) && pass reuse.pipeline-check "pipeline-check works in clone" || fail reuse.pipeline-check "pipeline-check failed in clone"
( cd "$C/lab" && make scenario-check S=all >"$C/sc.log" 2>&1 ) && [ "$(grep -c '^RESULT .*PASS' "$C/sc.log")" -ge 6 ] && pass reuse.scenario-check "scenario-check S=all in clone: 6 PASS" || fail reuse.scenario-check "scenario-check failed in clone"
# README accuracy: every `make <target>` mentioned exists; quick start order
make -pRrq : 2>/dev/null | awk -F: '/^[a-zA-Z][a-zA-Z0-9_-]*:/{print $1}' | sort -u > "$C/targets"
miss=""; for t in $(grep -rhoE '`make [a-z][a-z0-9]*(-[a-z0-9]+)*([` ]|$)' README.md CLAUDE.md docs claude scenarios .claude 2>/dev/null | sed -E 's/`make //; s/[` ]$//' | sort -u); do grep -qx "$t" "$C/targets" || miss="$miss $t"; done
[ -z "$miss" ] && pass reuse.readme-targets "every 'make <target>' mentioned in README/CLAUDE/docs/prompts/scenarios exists" || fail reuse.readme-targets "missing targets:$miss"
# quick-start: targets present in order
qs=$(sed -n '/^## Quick start/,/^Optional parts/p' README.md | grep -oE '^make [a-z-]+' | sed 's/make //'); miss=""; for t in $qs; do grep -qx "$t" "$C/targets" || miss="$miss $t"; done
[ -z "$miss" ] && pass reuse.quickstart-targets "all quick-start targets exist: $(echo $qs | tr '\n' ' ')" || fail reuse.quickstart-targets "missing:$miss"
# 'make up' without profiles brings up generators too, so quick-start 'make gen-up' is redundant but harmless
n=$(scripts/compose.sh config --services 2>/dev/null | grep -c '^gen-'); [ "$n" = 4 ] && warn reuse.quickstart-order " 'make up' (no profile) already starts the 4 generators and gateway; README then runs 'make gen-up' (redundant) and 'pipeline-apply' after generators already send" || pass reuse.quickstart-order "make up does not start generators"
# prompts
for i in 01 02 03 04 05 06 07 08 09 10; do f=$(ls claude/prompts/$i-*.md 2>/dev/null | head -1); [ -n "$f" ] || { fail "reuse.prompt-$i" "missing"; continue; }
  w=$(wc -w < "$f"); miss=""; for s in "## Input" "## Steps" "## Deliverables" "## Startup" "## Cleanup" "## Ground rules"; do grep -qF "$s" "$f" || miss="$miss [$s]"; done
  ph=$(grep -nEi '\b(TODO|TBD|FIXME|XXX|lorem ipsum)\b|<fill|<insert|<your[ -]|\[insert' "$f" | head -1)
  [ -z "$miss$ph" ] && [ "$w" -ge 250 ] && pass "reuse.prompt-$i" "$(basename "$f"): $w words, all sections, no placeholders" || fail "reuse.prompt-$i" "$(basename "$f"): words=$w missing:$miss placeholder:$ph"; done
for i in 01 02 03 04 05 06 07 08 09 10; do ls .claude/commands/bdl-$i-*.md >/dev/null 2>&1 || echo "bdl-$i"; done | grep . >"$C/nocmd" && fail reuse.slash-commands "missing slash commands: $(tr '\n' ' ' <"$C/nocmd")" || pass reuse.slash-commands "slash commands bdl-01..bdl-10 exist"
# CI workflow lint
W=.github/workflows/ci.yml
yq e '.jobs | keys | .[]' $W >/dev/null 2>&1 && pass reuse.workflow-parse "ci.yml parses; jobs: $(yq e '.jobs | keys | .[]' $W | tr '\n' ' ')" || fail reuse.workflow-parse "ci.yml does not parse"
bad=""; for s in $(grep -oE 'claude/ci/[a-z-]+\.sh' $W | sort -u); do [ -x "$s" ] || [ -f "$s" ] || bad="$bad $s"; done
[ -z "$bad" ] && pass reuse.workflow-scripts "all scripts referenced by ci.yml exist" || fail reuse.workflow-scripts "missing:$bad"
grep -q 'permissions:' $W && grep -q 'contents: read' $W && pass reuse.workflow-perms "workflow uses least-privilege permissions (contents: read)" || fail reuse.workflow-perms "no least-privilege permissions"
grep -qE 'uses: actions/[a-z-]+@v[0-9]+$' $W && ! grep -qE 'uses: [^@]+$' $W && pass reuse.workflow-actions "actions pinned to major versions (note: not SHA-pinned)" || fail reuse.workflow-actions "unpinned action"
if command -v yamllint >/dev/null; then yamllint -c claude/ci/yamllint.yml infrastructure configurations scenarios .github .claude >/dev/null 2>&1 && pass reuse.yamllint "yamllint clean" || fail reuse.yamllint "yamllint findings"
elif [ -x "${BDL_YAMLLINT:-}" ]; then "$BDL_YAMLLINT" -c claude/ci/yamllint.yml infrastructure configurations scenarios .github .claude >/dev/null 2>&1 && pass reuse.yamllint "yamllint clean (BDL_YAMLLINT)" || fail reuse.yamllint "yamllint findings"
else skip reuse.yamllint "yamllint not installed (set BDL_YAMLLINT=/path/to/yamllint or pip install yamllint)"; fi
command -v actionlint >/dev/null && { actionlint $W >/dev/null 2>&1 && pass reuse.actionlint "actionlint clean" || fail reuse.actionlint "actionlint findings"; } || skip reuse.actionlint "actionlint not installed; workflow only parse-checked"
finish
