#!/usr/bin/env bash
# Prompts 01-10 must exist, be complete and contain no placeholder text.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT" || exit 1
rc=0
names=(01-analyze-customer 02-create-customer-demo 03-add-data-source 04-add-destination 05-customize-fleet 06-create-security-demo 07-create-rehydration-demo 08-create-demo-script 09-validate-demo 10-reset-environment)
for n in "${names[@]}"; do
  f="claude/prompts/$n.md"
  [ -f "$f" ] || { echo "FAIL missing $f"; rc=1; continue; }
  for s in "## Input" "## Steps" "## Deliverables" "## Startup" "## Cleanup" "## Ground rules"; do grep -qF "$s" "$f" || { echo "FAIL $f lacks $s"; rc=1; }; done
  [ "$(wc -w < "$f")" -ge 250 ] || { echo "FAIL $f too short"; rc=1; }
  if grep -nEi '\b(TODO|TBD|FIXME|XXX|lorem ipsum|to be defined|to be determined)\b|<fill|<insert|<your[ -]|\[insert|\.\.\.$' "$f"; then echo "FAIL $f contains placeholder text"; rc=1; fi
  [ -f ".claude/commands/bdl-$n.md" ] || { echo "FAIL missing slash command bdl-$n"; rc=1; }
done
[ $rc -eq 0 ] && echo "OK   prompts: 10 complete, no placeholder text, slash commands present"
exit $rc
