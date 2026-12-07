# shared helpers; source me
export PATH="$HOME/.local/bin:$PATH"
BDL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BDL_PROFILE="bdl-lab"
export DOCKER_CONTEXT="colima-bdl-lab"
export COMPOSE_PROJECT_NAME="bdl"
ok()   { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*" >&2; }
export BDL_ROOT   # compose modules reference ${BDL_ROOT} for bind mounts that must resolve from any project-directory
export BDL_LOCK_DIR="${BDL_LOCK_DIR:-$BDL_ROOT/.build/lock}"
