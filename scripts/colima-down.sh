#!/usr/bin/env bash
# Stop ONLY profile bdl-lab.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
colima stop --profile "$BDL_PROFILE"
