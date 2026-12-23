#!/bin/bash

set -euo pipefail

DERIVED_DATA_PATH="/tmp/astrid-mac-dd"
COMMON_ARGS=(
    -scheme "Astrid Mac"
    -destination "platform=macOS,arch=arm64"
    -derivedDataPath "${DERIVED_DATA_PATH}"
    # Instrumentation is decided at BUILD time: on test-without-building alone, the run finds no
    # coverage archive.
    -enableCodeCoverage YES
    -quiet
)

# Coverage (AITD-541): every run measures it, and a SANDBOXED Mac app writes no profile data —
# `xccov` then fails with "Failed to load coverage archive". So the app is built unsandboxed and
# ad-hoc signed, locally as in CI, which also lets the source-contract tests read the checkout.
# The one assertion that needs the sandboxed signature is skipped here and stays covered by the
# Xcode Cloud Mac lane. The settings are lib/mac-adhoc-signing.sh, shared with every Mac UI build.
TEST_ARGS=(
    -skip-testing:"Astrid MacTests/MacSignInOptionsTests/testItCanReadThisBuildsSignature"
)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/mac-adhoc-signing.sh"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# One heavy step at a time on this Mac, CI included (ADEV-1142).
source "$SCRIPT_DIR/lib/heavy-step.sh"
heavy_step "Mac tests${*:+ $*}" "$SCRIPT_DIR/run-mac-tests.sh" "$@"
mkdir -p "$PROJECT_DIR/test-results"

# --ui: the Mac UI suite, signed in with a per-run account (AITD-529). Until this existed the 12
# non-monkey Mac UI tests were launched by nothing, and they could not have been signed in if
# they were. The monkey keeps its own script (`monkey-test.sh mac`) and is skipped here.
if [[ "${1:-}" == "--ui" ]]; then
    # --only <Class or Class/test> narrows the run, as MAC_UI_ONLY does. An argument and not an
    # environment prefix, so `npm run test:mac:ui -- --only …` matches the scheduled runs' allowlist
    # (four cards asked for `MAC_UI_ONLY=… npm run test:mac:ui`, 2026-12-11 and 12-12).
    if [[ "${2:-}" == "--only" && -n "${3:-}" ]]; then
        case "$3" in "Astrid MacUITests/"*) MAC_UI_ONLY="$3" ;; *) MAC_UI_ONLY="Astrid MacUITests/$3" ;; esac
    fi
    # Developer mode on (exit 1 if not) and the screen unlocked (exit 3).
    source "$SCRIPT_DIR/lib/mac-ui-ready.sh"
    mac_ui_ready || { ready=$?; echo "RESULT: FAILED — $MAC_UI_NOT_READY"; exit "$ready"; }

    SESSION_PLIST="$PROJECT_DIR/Astrid MacUITests/UITestSession.plist"
    source "$SCRIPT_DIR/lib/uitest-session.sh"
    trap cleanup_uitest_session EXIT
    write_uitest_session

    UI_RESULT="$PROJECT_DIR/test-results/mac-ui-${GITHUB_RUN_ID:-local}-$(date +%s).xcresult"
    # Built, then given its own bundle id before anything launches it (AITD-529): under the
    # shipping id the app opens the installed Astrid's container and reads the owner's saved
    # settings. See lib/mac-uitest-identity.sh. One test at a time — the suite shares one screen.
    # MAC_UI_ONLY narrows the run to one class or test (`Astrid MacUITests/<Class>/<test>`).
    UI_ARGS=(
        -scheme "Astrid Mac"
        -destination "platform=macOS,arch=arm64"
        -derivedDataPath /tmp/astrid-mac-ui-dd
        -quiet
    )
    xcodebuild build-for-testing "${UI_ARGS[@]}" "${MAC_ADHOC_SIGNING[@]}"
    "$SCRIPT_DIR/lib/mac-uitest-identity.sh" /tmp/astrid-mac-ui-dd/Build/Products/Debug/Astrid.app
    set +e
    xcodebuild test-without-building "${UI_ARGS[@]}" \
        -only-testing:"${MAC_UI_ONLY:-Astrid MacUITests}" \
        -skip-testing:"Astrid MacUITests/MacMonkeyUITests" \
        -parallel-testing-enabled NO \
        -collect-test-diagnostics never \
        -resultBundlePath "$UI_RESULT"
    UI_EXIT=$?
    set -e
    echo "Mac UI tests: $("$SCRIPT_DIR/xcresult-summary.sh" counts "$UI_RESULT")"
    exit $UI_EXIT
fi

RESULT="$PROJECT_DIR/test-results/mac-unit-${GITHUB_RUN_ID:-local}-$(date +%s).xcresult"

xcodebuild build-for-testing "${COMMON_ARGS[@]}" "${MAC_ADHOC_SIGNING[@]}"
xcodebuild test-without-building \
    "${COMMON_ARGS[@]}" \
    -only-testing:"Astrid MacTests" \
    -parallel-testing-enabled NO \
    -resultBundlePath "$RESULT" \
    ${TEST_ARGS[@]+"${TEST_ARGS[@]}"} \
    "${MAC_ADHOC_SIGNING[@]}"

echo "Mac unit tests: $("$SCRIPT_DIR/xcresult-summary.sh" counts "$RESULT")"
node "$SCRIPT_DIR/coverage-report.mjs" mac "$RESULT" --floor "$SCRIPT_DIR/coverage-floor.json"
