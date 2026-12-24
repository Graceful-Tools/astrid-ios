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
#   start_recording <udid> <file>    films the simulator's screen until stop_recording, and leaves the
#                                    time of the first frame (epoch seconds) in RECORDING_STARTED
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

RECORDING_PID=""
RECORDING_STARTED=""

start_recording() {
    local udid="$1" file="$2" log="$2.log" try
    RECORDING_STARTED=""
    # A script's background job ignores SIGINT, the one signal that finishes the file, so undo that.
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV or die' \
        "${XCRUN:-xcrun}" simctl io "$udid" recordVideo --codec=h264 --force "$file" >"$log" 2>&1 &
    RECORDING_PID=$!
    for try in $(seq 400); do
        if grep -q "Recording started" "$log" 2>/dev/null; then
            RECORDING_STARTED="$(perl -MTime::HiRes=time -e 'printf "%.3f", time')"
            return 0
        fi
        kill -0 "$RECORDING_PID" 2>/dev/null || break
        sleep 0.05
    done
    stop_recording
    return 1
}

stop_recording() {
    [[ -n "$RECORDING_PID" ]] || return 0
    kill -INT "$RECORDING_PID" 2>/dev/null || true
    wait "$RECORDING_PID" 2>/dev/null || true
    RECORDING_PID=""
}
