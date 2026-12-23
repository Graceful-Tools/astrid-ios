# shellcheck shell=bash
#
# parity-machine.sh — sourced by parity-check.sh for simulators of its own (ADEV-1018).
#
# CI's unit tests use the "iPhone 17" simulator on this Mac. On 2026-12-22 they ran during a
# capture on that simulator, and two of the capture's tests ended with SIGTERM. CI and the parity
# check now take turns as well (lib/heavy-step.sh, ADEV-1142).
#
#   ensure_parity_simulator <name>   makes "Astrid Parity <device type>" when it is missing; a
#                                    simulator the caller named themselves is left to them
#
# Seam for scripts/test-parity-check.sh: XCRUN.

PARITY_SIMULATOR_PREFIX="Astrid Parity "

ensure_parity_simulator() {
    local name="$1"
    [[ "$name" == "$PARITY_SIMULATOR_PREFIX"* ]] || return 0
    if "${XCRUN:-xcrun}" simctl list devices available 2>/dev/null | grep -qF "    $name ("; then
        return 0
    fi
    echo "Making the simulator \"$name\"..."
    "${XCRUN:-xcrun}" simctl create "$name" "${name#"$PARITY_SIMULATOR_PREFIX"}" >/dev/null
}
