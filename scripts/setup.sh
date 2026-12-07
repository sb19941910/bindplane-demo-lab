#!/usr/bin/env bash
# First-time setup: .env, Colima, doctor.
set -euo pipefail
. "$(dirname "$0")/lib.sh"; cd "$BDL_ROOT"
scripts/gen-env.sh
scripts/colima-up.sh
scripts/compose.sh up --no-start 2>/dev/null || true
scripts/doctor.sh || true
