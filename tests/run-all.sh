#!/usr/bin/env bash
# Run every validation area; exit non-zero if any check FAILs. Usage: tests/run-all.sh [area-number ...]   e.g. tests/run-all.sh 03 07
# Non-destructive by design: no make down/reset, no volume deletion, no non-bdl- Bindplane resources, .env never printed.
# Area 01 restarts elasticsearch and s3 once each (persistence test); area 04 starts Elastic via make elastic-up if absent.
cd "$(dirname "$0")/.." || exit 2
export BDL_TEST_RESULTS="${BDL_TEST_RESULTS:-$PWD/.build/test-results.tsv}"; : > "$BDL_TEST_RESULTS"
export PATH="$HOME/.local/bin:$PATH" DOCKER_CONTEXT=colima-bdl-lab
areas=("$@"); [ ${#areas[@]} -eq 0 ] && areas=(01 02 03 04 05 06 07 08 09)
rc=0
for a in "${areas[@]}"; do
  f=$(ls tests/$a-*.sh 2>/dev/null | head -1); [ -n "$f" ] || { echo "no test $a"; rc=2; continue; }
  echo; echo "##### $f"; bash "$f" || rc=1
done
echo; echo "##### SUMMARY"
for s in PASS FAIL WARN NOT-TESTED; do printf '%-11s %s\n' "$s" "$(grep -c "^$s|" "$BDL_TEST_RESULTS")"; done
grep '^FAIL|' "$BDL_TEST_RESULTS" | sed 's/^/  /'
[ "$rc" -eq 0 ] && echo "RESULT: ALL AREAS PASSED" || echo "RESULT: FAILURES (exit 1)"
exit $rc
