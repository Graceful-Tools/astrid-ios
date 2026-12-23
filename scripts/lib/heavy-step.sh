# shellcheck shell=bash
# heavy-step.sh — sourced by every script that builds or tests, so they take turns on this Mac
# with each other and with CI (ADEV-1142; the rules are in scripts/heavy-step.mjs).
#
#   heavy_step "<label>" "$0" "$@"
#
# Returns at once when this process is already inside a turn. Otherwise it restarts the script
# inside one, so call it before doing anything that must not happen twice, and pass the arguments
# the script was started with.

heavy_step() {
    local label="$1" node_script
    shift
    [ "${ASTRID_HEAVY_STEP:-}" != off ] || return 0
    node_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/heavy-step.mjs"
    if ! command -v node >/dev/null 2>&1; then
        echo "⚠ no node: \"$label\" runs without taking a turn (ADEV-1142)" >&2
        return 0
    fi
    if node "$node_script" held; then return 0; fi
    exec node "$node_script" run "$label" -- "$@"
}
