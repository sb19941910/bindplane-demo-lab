#!/usr/bin/env bash
# Guided fleet demo (demos 1-8). Owner: fleet-management-engineer. Needs: make up (network), .env OpAMP values, bindplane CLI profile.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd "$(dirname "$0")/../.."
step() { echo; echo "=================== $*"; }
pause() { [ -n "${DEMO_AUTO:-}" ] && { sleep 5; return; }; read -r -p "--- Enter to continue (open the Bindplane screen named above) " _; }
m() { echo "+ make $*"; make --no-print-directory "$@"; }

step "1/8 Visibility: 5 collectors, one per group -> Bindplane UI: Fleet/Collectors (filter label lab=bindplane-demo-lab)"
m fleet-apply; m fleet-up N=5; sleep 20; m fleet-status; pause

step "2/8 Central configuration: one YAML per group, assigned by label -> UI: Configurations > bdl-fleet-production (Overview, Agents tab)"
bindplane get configurations -l lab=bindplane-demo-lab 2>/dev/null | grep -E 'NAME|bdl-fleet' || true; pause

step "3/8 Rollout: change production (drop /healthz), standard rollout -> UI: bdl-fleet-production > Rollout/History"
m fleet-rollout GROUP=production VARIANT=v2 ROLLOUT_FLAGS="--initial 1 --multiplier 2"; pause

step "4/8 Segmentation: labels per group -> UI: Collectors > filter group=development, then group=security; compare pipelines"
bindplane get collectors --show-all-labels --limit 100 2>/dev/null | grep -E 'ID|bdl-fleet' || true; pause

step "5/8 Failure: stop the remote group -> UI: collectors turn Disconnected"
m fleet-failure TARGET=remote; sleep 20; m fleet-status; pause

step "6/8 Recovery: start it again, same identity (no duplicate) -> UI: Connected again"
m fleet-recover TARGET=remote; sleep 20; m fleet-status; pause

step "7/8 Expansion 5 -> 10: new collectors self-register with the right config via labels -> UI: Collectors count"
m fleet-scale COLLECTORS=10; sleep 30; m fleet-status; pause

step "8/8 Config recovery: break development, watch rollout errors, roll back -> UI: bdl-fleet-development > Rollout, History"
m fleet-break ROLLOUT_FLAGS="--initial 1 --max-errors 1"; sleep 20; bindplane rollout status bdl-fleet-development || true; pause
m fleet-heal; echo "done. Cleanup: make fleet-down (keeps identities) | make fleet-scale COLLECTORS=5"
