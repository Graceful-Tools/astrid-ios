# shellcheck shell=bash
#
# parity-machine.sh — sourced by parity-check.sh to share this Mac with CI (ADEV-1018).
#
# The self-hosted runner (ios-tests.yml) works on this Mac too, outside the machine lock the
# scheduled jobs share. Its unit tests use the "iPhone 17" simulator, and its Mac UI tests take
# the screen under the same test identity as ours. On 2026-12-22 its unit tests ran during a
# capture on that simulator, and two of the capture's tests ended with SIGTERM.
#
#   ensure_parity_simulator <name>   makes "Astrid Parity <device type>" when it is missing; a
#                                    simulator the caller named themselves is left to them
#   wait_for_ci_idle <minutes>       0 once no runner job is alive, 1 when one still is by then
#
# Seams for scripts/test-parity-check.sh: XCRUN, PGREP and CI_POLL_SECONDS.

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

wait_for_ci_idle() {
    local deadline=$((SECONDS + $1 * 60)) said=false
    # The runner starts a Runner.Worker for each job, and it exits with the job.
    while "${PGREP:-pgrep}" -f "Runner.Worker" >/dev/null 2>&1; do
        [[ $SECONDS -lt $deadline ]] || return 1
        [[ "$said" == "true" ]] || echo "Waiting for a CI job to finish with this Mac's screen (up to $1 minutes)..."
        said=true
        sleep "${CI_POLL_SECONDS:-10}"
    done
    return 0
}
