#!/usr/bin/env bash
# SCENARIOS: offline check of all scenarios, scenario-use round trip (restores base, .env hash verified), isolation from shared services.
AREA=scenarios; . "$(dirname "$0")/lib/common.sh"; need_env
hash() { shasum -a 256 | cut -c1-16; }
out=$(make scenario-check S=all 2>&1); rc=$?
np=$(echo "$out" | grep -c '^RESULT .*: PASS'); nf=$(echo "$out" | grep -c '^RESULT .*: FAIL')
[ $rc -eq 0 ] && [ "$np" -ge 6 ] && [ "$nf" = 0 ] && pass scn.check-all "scenario-check S=all: $np scenarios PASS, $nf FAIL" || fail scn.check-all "rc=$rc pass=$np fail=$nf"
make scenario-check S=nonexistent >/dev/null 2>&1 && fail scn.check-bad "unknown scenario accepted" || pass scn.check-bad "unknown scenario rejected"
make scenario-use >/dev/null 2>&1 && fail scn.use-noarg "scenario-use without S accepted" || pass scn.use-noarg "scenario-use without S prints usage and fails"
make scenario-use S=nonexistent >/dev/null 2>&1 && fail scn.use-bad "unknown scenario activated" || pass scn.use-bad "unknown scenario refused"
# round trip
orig_all=$(hash < .env); orig_rest=$(grep -v '^SCENARIO=' .env | hash); orig_sc=$(grep -E '^SCENARIO=' .env | cut -d= -f2-); orig_mode=$(stat -f %Lp .env)
iso() { PROFILES="storage splunk" scripts/compose.sh config --format json 2>/dev/null | jq -S '[.services.s3, .services.splunk, .services.elasticsearch, .services.kibana]' | hash; }
iso0=$(iso)
for s in manufacturing retail financial-services; do
  make scenario-use S=$s >/dev/null 2>&1 && [ "$(grep -E '^SCENARIO=' .env | cut -d= -f2-)" = "$s" ] && pass "scn.use[$s]" "SCENARIO=$s written" || fail "scn.use[$s]" "activation failed"
  [ "$(grep -v '^SCENARIO=' .env | hash)" = "$orig_rest" ] && pass "scn.env-intact[$s]" "all other .env lines unchanged (hash)" || fail "scn.env-intact[$s]" "other .env lines changed"
  [ "$(iso)" = "$iso0" ] && pass "scn.isolation[$s]" "rendered config of s3/splunk/elasticsearch/kibana identical with scenario active" || fail "scn.isolation[$s]" "scenario changed config of shared services"
  make scenario-pipeline-check >/dev/null 2>&1 && pass "scn.pipeline[$s]" "scenario-pipeline-check ok" || fail "scn.pipeline[$s]" "pipeline check with overlay failed"
done
make scenario-use S="${orig_sc:-base}" >/dev/null 2>&1
[ "$(hash < .env)" = "$orig_all" ] && [ "$(stat -f %Lp .env)" = "$orig_mode" ] && pass scn.restore ".env byte-identical (hash) and mode $orig_mode after restoring SCENARIO=${orig_sc:-base}" || fail scn.restore ".env differs after restore"
# containers: no scenario container exists unless started
docker ps -a --format '{{.Names}}' | grep -qE '^bdl-gen-(mfg|rt|fin|ent)' && fail scn.no-containers "scenario containers present" || pass scn.no-containers "no scenario containers created by use/check"
skip scn.up "NOT-TESTED: make scenario-up needs a managed gateway to receive data (OpAMP key); generators alone covered in pipelines area"
finish
