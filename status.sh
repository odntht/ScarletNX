#!/bin/bash
# status.sh [INICIO] [WT_DIR] [MAIN_DIR] [OC_CHAMADAS]: status of the pass and git workspaces.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
exec python3 -I "$HERE/status.py" "$@"
