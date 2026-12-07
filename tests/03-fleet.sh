#!/usr/bin/env bash
# FLEET: offline checks only (compose config incl. fleet profile, YAML parse, guard behaviour with empty vars), read-only Bindplane lookups.
AREA=fleet; . "$(dirname "$0")/lib/common.sh"; need_env
# compose
PROFILES=fleet scripts/compose.sh config -q >/dev/null 2>&1 && pass fleet.compose-config "compose config valid with profile fleet" || fail fleet.compose-config "compose config invalid with fleet profile"
nf=$(PROFILES=fleet scripts/compose.sh config --services 2>/dev/null | grep -c '^fleet-[0-9]'); [ "$nf" = 20 ] && pass fleet.services "20 fleet-N services + loggen in profile" || fail fleet.services "fleet services=$nf (expected 20)"
nn=$(scripts/compose.sh config --services 2>/dev/null | grep -c '^fleet-'); [ "$nn" = 0 ] && pass fleet.profile-gated "plain make up cannot start fleet services (0 without profile)" || fail fleet.profile-gated "fleet services leak without profile: $nn"
# mem cap sanity
[ "$(PROFILES=fleet scripts/compose.sh config 2>/dev/null | grep -cE 'mem_limit: "?(268435456|256m)')" -ge 20 ] && pass fleet.memcap "mem_limit rendered (20 x 256m max = 5 GiB)" || fail fleet.memcap "no mem_limit"
# yaml parse
bad=""; for f in infrastructure/collectors/fleet.yml configurations/fleet/*.yaml configurations/fleet/variants/*.yaml; do yq e '.' "$f" >/dev/null 2>&1 || bad="$bad $f"; done
[ -z "$bad" ] && pass fleet.yaml "all fleet YAML parses" || fail fleet.yaml "bad:$bad"
# resources named bdl-*
bad=$(grep -hE '^\s+name: ' configurations/fleet/*.yaml configurations/fleet/variants/*.yaml | grep -vE 'name: (bdl-|"?\$)' | head -3)
for f in configurations/fleet/*.yaml; do yq e '.metadata.name' "$f" | grep -q '^bdl-' || bad="$bad $f"; done
[ -z "$bad" ] && pass fleet.naming "all fleet resources named bdl-*" || fail fleet.naming "non bdl- metadata: $bad"
# guards
if ! envset BINDPLANE_OPAMP_ENDPOINT || ! envset BINDPLANE_SECRET_KEY; then
  out=$(make fleet-up 2>&1); rc=$?; [ $rc -ne 0 ] && echo "$out" | grep -q 'empty in .env' && pass fleet.guard-opamp "fleet-up refuses with empty OpAMP vars (rc=$rc)" || fail fleet.guard-opamp "fleet-up did not refuse"
  docker ps --format '{{.Names}}' | grep -q '^bdl-fleet' && fail fleet.guard-noop "fleet container started despite empty vars" || pass fleet.guard-noop "no fleet container created by refused fleet-up"
else skip fleet.guard-opamp "OpAMP vars are set; refusal path not exercisable"; fi
for a in "fleet-up N=0" "fleet-up N=21" "fleet-scale COLLECTORS=99"; do make $a >/dev/null 2>&1 && fail "fleet.guard-n[$a]" "accepted out-of-range N" || pass "fleet.guard-n[$a]" "refused"; done
make fleet-rollout GROUP=bogus >/dev/null 2>&1 && fail fleet.guard-group "unknown group accepted" || pass fleet.guard-group "unknown group refused"
make fleet-prune >/dev/null 2>&1 && fail fleet.guard-prune "fleet-prune ran without CONFIRM=yes" || pass fleet.guard-prune "fleet-prune refuses without CONFIRM=yes"
# bindplane read-only
if bindplane get configurations >/tmp/bdl-cfg.$$ 2>&1; then
  pass fleet.bp-reachable "bindplane get configurations works (read-only)"
  grep -q '^bdl-gateway' /tmp/bdl-cfg.$$ && pass fleet.bp-gateway "config bdl-gateway exists" || fail fleet.bp-gateway "bdl-gateway not found"
  nfc=$(grep -c '^bdl-fleet-' /tmp/bdl-cfg.$$); [ "$nfc" -ge 5 ] && pass fleet.bp-fleet-configs "$nfc bdl-fleet-* configs exist" || skip fleet.bp-fleet-configs "NOT-TESTED: $nfc of 5 bdl-fleet-* configs applied in Bindplane (make fleet-apply never run; server-side validation of the 5 YAMLs untested)"
  lab=$(bindplane get configuration bdl-gateway -o yaml 2>/dev/null | grep -c 'lab: bindplane-demo-lab'); [ "$lab" -ge 1 ] && pass fleet.bp-labels "bdl-gateway carries label lab=bindplane-demo-lab" || fail fleet.bp-labels "label missing"
else skip fleet.bp-reachable "bindplane CLI not authorised/reachable"; fi
rm -f /tmp/bdl-cfg.$$
for k in "collector registration with label-based config assignment" "rollout / rollback / fleet-break / fleet-heal" "identity persistence across fleet-failure/recover" "fleet-scale up/down"; do skip "fleet.live[$k]" "NOT-TESTED: needs BINDPLANE_OPAMP_ENDPOINT + BINDPLANE_SECRET_KEY (empty)"; done
finish
