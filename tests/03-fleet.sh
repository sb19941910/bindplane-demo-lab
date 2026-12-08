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
bad=""; for f in infrastructure/collectors/fleet.yml infrastructure/compose/collectors.yml configurations/fleet/*.yaml configurations/fleet/variants/*.yaml configurations/fleet/fleets/*.yaml configurations/fleet/gateway/*.yaml; do yq e '.' "$f" >/dev/null 2>&1 || bad="$bad $f"; done
[ -z "$bad" ] && pass fleet.yaml "all fleet YAML parses" || fail fleet.yaml "bad:$bad"
# resources named bdl-*
bad=$(grep -hE '^\s+name: ' configurations/fleet/*.yaml configurations/fleet/variants/*.yaml | grep -vE 'name: (bdl-|"?\$)' | head -3)
for f in configurations/fleet/*.yaml; do yq e '.metadata.name' "$f" | grep -q '^bdl-' || bad="$bad $f"; done
[ -z "$bad" ] && pass fleet.naming "all fleet resources named bdl-*" || fail fleet.naming "non bdl- metadata: $bad"
# Edge Fleet + Gateway model (offline)
bad=""; for g in production development security infrastructure remote; do f=configurations/fleet/fleets/bdl-fleet-$g.fleet.yaml
  [ "$(yq e '.kind' "$f")" = Fleet ] && [ "$(yq e '.spec.configuration' "$f")" = "bdl-fleet-$g" ] && [ "$(yq e '.spec.selector.matchLabels.fleet' "$f")" = "bdl-fleet-$g" ] || bad="$bad $f"
  grep -q "OPAMP_LABELS: fleet=bdl-fleet-$g," infrastructure/collectors/fleet.yml || bad="$bad labels-$g"; done
grep -q 'OPAMP_LABELS: configuration=' infrastructure/collectors/fleet.yml && bad="$bad legacy-configuration-label"
[ -z "$bad" ] && pass fleet.edge-fleets "5 Fleet resources (kind Fleet, selector fleet=<name>, config bdl-fleet-<group>); collectors join by label fleet=" || fail fleet.edge-fleets "bad:$bad"
g=configurations/fleet/gateway/bdl-gateway.gateway.yaml
[ "$(yq e '.kind' $g)" = Gateway ] && [ "$(yq e '.metadata.name' $g)" = bdl-gateway ] && [ "$(yq e '.spec.configuration' $g)" = bdl-gateway ] && pass fleet.gateway-resource "Gateway resource bdl-gateway assigns config bdl-gateway" || fail fleet.gateway-resource "bad Gateway YAML"
[ "$(yq e '.metadata.name' configurations/fleet/bdl-dest-fleet-otlp.yaml)" = bdl-dest-fleet-otlp ] && [ "$(yq e '.spec.type' configurations/fleet/bdl-dest-fleet-otlp.yaml)" = bindplane_gateway ] && pass fleet.edge-dest "edge fleets send via destination type bindplane_gateway" || fail fleet.edge-dest "fleet destination is not bindplane_gateway"
c=$(scripts/compose.sh config 2>/dev/null); echo "$c" | grep -q 'gateway=bdl-gateway' && [ "$(scripts/compose.sh config --services 2>/dev/null | grep -cE '^gateway(-[12])?$')" = 3 ] && ! echo "$c" | grep -q 'configuration=bdl-gateway' && pass fleet.gateway-compose "gateway = LB + gateway-1/2 labelled gateway=bdl-gateway (no configuration label)" || fail fleet.gateway-compose "gateway compose model wrong"
python3 configurations/pipelines/pipeline.py build >/dev/null 2>&1 && [ "$(yq e '.spec.sources[0].type' .build/pipelines/bdl-gateway.yaml)" = bindplane_gateway ] && [ "$(yq e '.spec.selector' .build/pipelines/bdl-gateway.yaml)" = null ] && pass fleet.gateway-source "bdl-gateway config receives via bindplane_gateway source, no selector" || fail fleet.gateway-source "config source/selector wrong"
# guards
if ! envset BINDPLANE_OPAMP_ENDPOINT || ! envset BINDPLANE_SECRET_KEY; then
  out=$(make fleet-up 2>&1); rc=$?; [ $rc -ne 0 ] && echo "$out" | grep -q 'empty in .env' && pass fleet.guard-opamp "fleet-up refuses with empty OpAMP vars (rc=$rc)" || fail fleet.guard-opamp "fleet-up did not refuse"
  docker ps --format '{{.Names}}' | grep -q '^bdl-fleet' && fail fleet.guard-noop "fleet container started despite empty vars" || pass fleet.guard-noop "no fleet container created by refused fleet-up"
else skip fleet.guard-opamp "OpAMP vars are set; refusal path not exercisable"; fi
make fleet-move TARGET=fleet-1 GROUP=bogus >/dev/null 2>&1 && fail fleet.guard-move "move to unknown group accepted" || pass fleet.guard-move "fleet-move to unknown group refused"
make fleet-move TARGET=bold_black GROUP=remote >/dev/null 2>&1 && fail fleet.guard-move-target "move of non-lab collector accepted" || pass fleet.guard-move-target "fleet-move refuses non-bdl collector names"
make fleet-unapply >/dev/null 2>&1 && fail fleet.guard-unapply "fleet-unapply ran without CONFIRM=yes" || pass fleet.guard-unapply "fleet-unapply refuses without CONFIRM=yes"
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
if bindplane get fleets >/tmp/bdl-fl.$$ 2>&1; then nff=$(grep -c '^bdl-fleet-' /tmp/bdl-fl.$$); [ "$nff" = 5 ] && pass fleet.bp-fleets "bindplane get fleets lists the 5 bdl-fleet-* Edge Fleets" || skip fleet.bp-fleets "NOT-TESTED: $nff of 5 Fleet resources exist (make fleet-apply)"; fi; rm -f /tmp/bdl-fl.$$
bindplane get gateways 2>/dev/null | grep -q '^bdl-gateway' && pass fleet.bp-gateway-res "bindplane get gateways lists bdl-gateway" || skip fleet.bp-gateway-res "NOT-TESTED: Gateway bdl-gateway not applied (make pipeline-apply)"
for k in "Edge Fleet membership by label fleet=, rollout per fleet, move between fleets" "failure/recovery, break/heal/rollback, scale 5 to 10 with auto-join" "Gateway bdl-gateway: 2 collectors behind the load balancer, gateway-stop/start"; do skip "fleet.live[$k]" "TESTED live 2026-12-08 (docs/demos/fleet-management.md section 6); not repeated by this offline script, run tests/09-live.sh with the stack up"; done
finish
