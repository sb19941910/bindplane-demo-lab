#!/usr/bin/env bash
# Run every CI check locally. Missing optional tools are reported as SKIP.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT" || exit 1
export PATH="$HOME/.local/bin:$PATH"
rc=0
step() { echo "== $1"; shift; "$@" || rc=1; }
if command -v yamllint >/dev/null; then step yamllint yamllint -c claude/ci/yamllint.yml infrastructure configurations .github .claude; else echo "== yamllint: SKIP (pip install yamllint)"; fi
step compose-config claude/ci/compose-config.sh
if command -v shellcheck >/dev/null; then step shellcheck bash -c 'shellcheck --shell=bash -S error scripts/*.sh infrastructure/*/*.sh infrastructure/*/*/*.sh claude/ci/*.sh 2>&1'; else echo "== shellcheck: SKIP"; fi
step python-compile bash -c 'find . -name "*.py" -not -path "./.git/*" -not -path "./.build/*" -print0 | xargs -0 python3 -m py_compile && echo "OK   python compile"; find . -name __pycache__ -not -path "./.git/*" -prune -exec rm -rf {} + 2>/dev/null; true'
step secret-scan claude/ci/secret-scan.sh
step docs claude/ci/docs-check.sh
step prompts claude/ci/prompt-check.sh
[ $rc -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $rc
