# parity-capture.sh — run the parity captures on one device, and take the ones it lost once more
# (ADEV-1018, ADEV-1321). Sourced by parity-check.sh, which sets PROJECT_DIR, OUT_DIR and
# FAILED_DEVICES. XCODEBUILD, XCRUN and XCRESULT_SUMMARY are replaced by the self-test.

# On 2026-12-27 nothing loaded for about two and a half minutes, and three screens were filed as
# broken. A second pass, after the rest of the device's screens, outlives that. More failures than
# this are not a blip, and taking them all again could outlast the nightly's own time limit.
PARITY_RETRY_LIMIT=6

# `<class>/<test>() — <why>` lines on stdin → one selector per failed test of <target>.
retry_selectors() {
    sed -nE "s|^([A-Za-z0-9_]+/[A-Za-z0-9_]+)\(\) — .*|-only-testing:$1/\1|p" | sort -u
}

# One pass: `capture_pass <label> <destination> <scheme> <variants> <attachments dir> <flags…>`.
# Sets PASS_STATUS, PASS_COUNTS and PASS_FAILURES. Fails when nothing could be exported.
capture_pass() {
    local label="$1" destination="$2" scheme="$3" variants="$4" shots="$5"; shift 5
    local bundle="$OUT_DIR/$label.xcresult"
    # xcodebuild hands TEST_RUNNER_<name> to the UI test runner as <name>.
    TEST_RUNNER_PARITY_VARIANTS="$variants" "${XCODEBUILD:-xcodebuild}" test-without-building -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "$scheme" \
        -destination "$destination" "$@" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -resultBundlePath "$bundle" -quiet > "/tmp/parity_check_$label.log" 2>&1
    PASS_STATUS=$?
    PASS_COUNTS="$("$XCRESULT_SUMMARY" counts "$bundle" 2>/dev/null || true)"
    PASS_FAILURES="$("$XCRESULT_SUMMARY" failures "$bundle" 2>/dev/null || true)"
    echo "  $label: ${PASS_COUNTS:-no result bundle}"
    mkdir -p "$shots"
    "${XCRUN:-xcrun}" xcresulttool export attachments --path "$bundle" --output-path "$shots" >/dev/null 2>&1
}

# Run tests on one device and export what they attached, with the arguments of `capture_pass`.
# Failed screens are taken once more, into <attachments dir>/retry, where parity-compose.swift
# finds them. Fails only when there is nothing to compose from; a failed test is noted and the
# rest stands. A filmed run is not retried: its film is one recording of all of it.
capture() {
    local label="$1" destination="$2" scheme="$3" variants="$4" shots="$5" exported=true
    local target="Astrid AppUITests" flag selector
    local again=() flags=()
    [[ "$scheme" != "Astrid Mac" ]] || target="Astrid MacUITests"
    echo "Capturing on $label ($destination)..."
    capture_pass "$@" || exported=false

    if [[ $PASS_STATUS -ne 0 && "$label" != *-motion ]]; then
        while IFS= read -r selector; do
            [[ -z "$selector" ]] || again+=("$selector")
        done < <(retry_selectors "$target" <<<"$PASS_FAILURES")
        if [[ ${#again[@]} -gt 0 && ${#again[@]} -le $PARITY_RETRY_LIMIT ]]; then
            echo "  Failed once, trying again: ${again[*]##*/}"
            shift 5
            for flag in "$@"; do
                [[ "$flag" == -only-testing:* ]] || flags+=("$flag")
            done
            ! capture_pass "$label-retry" "$destination" "$scheme" "$variants" "$shots/retry" \
                ${flags[@]+"${flags[@]}"} "${again[@]}" || exported=true
        fi
    fi

    if [[ $PASS_STATUS -ne 0 ]]; then
        [[ -z "$PASS_FAILURES" ]] || sed 's/^/    /' <<<"$PASS_FAILURES"
        FAILED_DEVICES+=("$label")
    elif [[ "$PASS_COUNTS" != *" passed"* || "$PASS_COUNTS" == "0 passed"* ]]; then
        FAILED_DEVICES+=("$label (nothing ran: $PASS_COUNTS)")
    fi
    if [[ "$exported" == false ]]; then
        FAILED_DEVICES+=("$label (no captures exported)")
        return 1
    fi
}
