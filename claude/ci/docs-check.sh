#!/usr/bin/env bash
# Required sections, local markdown links, and file presence.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT" || exit 1
rc=0
need() { # file, heading regex...
  local f="$1"; shift
  [ -f "$f" ] || { echo "FAIL missing $f"; rc=1; return; }
  for h in "$@"; do grep -qiE "^#{1,3} .*$h" "$f" || { echo "FAIL $f lacks section: $h"; rc=1; }; done
}
need README.md "Architecture" "Prerequisites" "Quick start" "Make interface" "Capability status" "Resource notes" "Known limitations" "Cleanup"
need CLAUDE.md "Safety rules" "Conventions" "Where things live" "How to add things"
need docs/customization/README.md "Customize with Claude" "Colleague onboarding"
need docs/troubleshooting/README.md "bdl-net" "Splunk" "concurrent" "OpAMP" "Colima" "virtual-host"
for f in README.md CLAUDE.md docs/customization/README.md docs/troubleshooting/README.md claude/templates/demo-script.md; do [ -f "$f" ] || { echo "FAIL missing $f"; rc=1; }; done
# local links [text](path) excluding http(s), anchors, mailto
for f in README.md CLAUDE.md docs/customization/README.md docs/troubleshooting/README.md; do
  grep -oE '\]\(([^)#]+)(#[^)]*)?\)' "$f" | sed -E 's/^\]\(([^)#]+).*/\1/' | grep -vE '^(https?:|mailto:)' | while read -r l; do
    [ -e "$(dirname "$f")/$l" ] || { echo "FAIL $f broken link: $l"; exit 1; }
  done || rc=1
done
# every make target named in README exists
if command -v make >/dev/null; then
  targets=$(make -pRrq : 2>/dev/null | awk -F: '/^[a-zA-Z][a-zA-Z0-9_-]*:/{print $1}' | sort -u)
  for t in $(grep -ohE '`make [a-z][a-z0-9]*(-[a-z0-9]+)*[` ]' README.md CLAUDE.md | sed -E 's/.*`make //; s/[` ]$//' | sort -u); do
    echo "$targets" | grep -qx "$t" || { case "$t" in scenario-use|scenario-list) echo "NOTE make $t not defined yet (scenario work pending)";; *) echo "FAIL README/CLAUDE mention missing make target: $t"; rc=1;; esac; }
  done
fi
[ $rc -eq 0 ] && echo "OK   docs checks"
exit $rc
