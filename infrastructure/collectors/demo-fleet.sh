#!/usr/bin/env bash
# Guided fleet demo on the Edge Fleets and Gateways screens. Owner: fleet-management-engineer.
# Needs: make up (gateway + network), make pipeline-apply (Gateway bdl-gateway), .env OpAMP values, bindplane CLI profile.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd "$(dirname "$0")/../.."
step() { echo; echo "=================== $*"; }
pause() { [ -n "${DEMO_AUTO:-}" ] && { sleep 5; return; }; read -r -p "--- Enter to continue (open the Bindplane screen named above) " _; }
m() { echo "+ make $*"; make --no-print-directory "$@"; }

step "1/9 Visibility: 5 Edge Fleets, one collector each -> UI: Edge Fleets (5 fleets, members, status), Collectors (FLEET column)"
m fleet-apply; m fleet-up N=5; sleep 30; m fleet-status; pause

step "2/9 The Gateway: 2 collectors behind a load balancer -> UI: Gateways > bdl-gateway (members, throughput, config)"
m gateway-status; pause

step "3/9 Central config per fleet -> UI: Edge Fleets > bdl-fleet-production > assigned configuration"
bindplane get fleets 2>/dev/null | grep -E 'NAME|bdl-fleet' || true; pause

step "4/9 Rollout to one fleet -> UI: bdl-fleet-production configuration > Rollout / History"
m fleet-rollout GROUP=production VARIANT=v2 ROLLOUT_FLAGS="--initial 1 --multiplier 2"; pause

step "5/9 Segmentation + move: fleet-2 (development) joins security by a label change -> UI: Edge Fleets, member moves, config changes at once"
m fleet-move TARGET=fleet-2 GROUP=security; sleep 5; m fleet-status; pause
m fleet-move TARGET=fleet-2 GROUP=development

step "6/9 Failure and recovery: stop the remote fleet, then one gateway collector -> UI: Disconnected; gateway keeps serving"
m fleet-failure TARGET=remote; m gateway-stop TARGET=gateway-1; sleep 25; m fleet-status; m gateway-status; pause
m fleet-recover TARGET=remote; m gateway-start TARGET=gateway-1; sleep 25; m gateway-status

step "7/9 Expansion 5 -> 10: new collectors join their fleet purely by label -> UI: member counts per fleet"
m fleet-scale COLLECTORS=10; sleep 40; m fleet-status; pause

step "8/9 Config recovery: break development, watch rollout errors -> UI: bdl-fleet-development > Rollout, History"
m fleet-break ROLLOUT_FLAGS="--initial 1 --max-errors 1"; sleep 25; bindplane rollout status bdl-fleet-development || true; pause

step "9/9 Rollback: roll the known-good config forward"
m fleet-heal; echo "done. Cleanup: make fleet-down (keeps identities) | make fleet-scale COLLECTORS=5"
