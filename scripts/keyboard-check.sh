#!/bin/bash
# keyboard-check.sh — the WEB app's inputs against a real software keyboard, on an iPad and an
# iPhone simulator (ADEV-984). `npm run keyboard:check`.
#
# Five web bugs Jon filed only showed with an on-screen keyboard and a finger: the comment box on
# iPad, the task input on iPad, the board's add bar moving focus to Inbox. Desktop browsers and
# Playwright's device emulation have no software keyboard, so none of them reproduced. This loads
# the web app inside the iOS app's debug-only WKWebView (`WebKeyboardCheck`, compiled only in
# Debug) — the same WebKit as Safari, the same keyboard — signed in with a per-run test account's
# session cookie, and runs WebKeyboardCheckUITests: each input is tapped, typed into, and checked
# to sit above the keyboard with the same list/column still showing. A screenshot per input lands
# in the result bundle.
#
# Not a CI gate: it needs this Mac's simulators and a live server. Run it before handing off a web
# change to inputs, composers, snap scrollers, the viewport meta or fixed footers.
#
#   npm run keyboard:check                              # production
#   npm run keyboard:check -- --url https://preview…    # a staging/preview deploy or a local build
#   npm run keyboard:check -- --iphone "iPhone 17" --ipad "id=<udid>"
#   npm run keyboard:check -- --only ipad
#   npm run keyboard:check -- --dry-run                 # print the plan, mint nothing
#
# --url must be a server that accepts the minted cookie (the mint signs it with that server's
# NEXTAUTH_SECRET; a local `npm run dev` needs ASTRID_WEB_DIR's .env.local to match).
#
# Ends with one `RESULT: OK` / `RESULT: FAILED — <why>` line and the result bundles' paths.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${ASTRID_KEYBOARD_CHECK_PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"

IPHONE="${ASTRID_KEYBOARD_CHECK_IPHONE:-iPhone 17}"
IPAD="${ASTRID_KEYBOARD_CHECK_IPAD:-iPad Air 11-inch (M4)}"
BASE_URL=""
ONLY=""
DRY_RUN=false
DERIVED_DATA="${ASTRID_KEYBOARD_CHECK_DERIVED_DATA:-}"

RESULT_PRINTED=false
result() {
    RESULT_PRINTED=true
    echo "RESULT: $*"
}

usage() {
    sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

ORIGINAL_ARGS=("$@")
while [[ $# -gt 0 ]]; do
    case "$1" in
        --url) BASE_URL="${2:-}"; shift 2 ;;
        --iphone) IPHONE="${2:-}"; shift 2 ;;
        --ipad) IPAD="${2:-}"; shift 2 ;;
        --only) ONLY="${2:-}"; shift 2 ;;
        --derived-data) DERIVED_DATA="${2:-}"; shift 2 ;;
        --dry-run) DRY_RUN=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; result "FAILED — unknown option $1"; exit 2 ;;
    esac
done

if [[ -n "$BASE_URL" && ! "$BASE_URL" =~ ^https?://[^/]+ ]]; then
    result "FAILED — --url must be an http(s) URL, got: $BASE_URL"
    exit 2
fi
BASE_URL="${BASE_URL%/}"

# "id=<udid>" passes through; anything else is a simulator name.
destination_for() {
    if [[ "$1" == id=* ]]; then
        echo "platform=iOS Simulator,$1"
    else
        echo "platform=iOS Simulator,name=$1"
    fi
}

DEVICES=()
case "$ONLY" in
    "") DEVICES=("ipad:$IPAD" "iphone:$IPHONE") ;;
    ipad) DEVICES=("ipad:$IPAD") ;;
    iphone) DEVICES=("iphone:$IPHONE") ;;
    *) result "FAILED — --only takes ipad or iphone, got: $ONLY"; exit 2 ;;
esac

echo "Keyboard check (ADEV-984)"
echo "  Server: ${BASE_URL:-https://www.astrid.cc (production)}"
for entry in "${DEVICES[@]}"; do
    echo "  ${entry%%:*}: $(destination_for "${entry#*:}")"
done

if [[ "$DRY_RUN" == "true" ]]; then
    result "OK — dry run, nothing minted or run"
    exit 0
fi

# One heavy step at a time on this Mac, CI included (ADEV-1142).
source "$SCRIPT_DIR/lib/heavy-step.sh"
heavy_step "keyboard check" "$SCRIPT_DIR/keyboard-check.sh" ${ORIGINAL_ARGS[@]+"${ORIGINAL_ARGS[@]}"}

cd "$PROJECT_DIR" || { result "FAILED — no project at $PROJECT_DIR"; exit 1; }

RESULTS_DIR="$PROJECT_DIR/test-results"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RESULTS_DIR"

SESSION_PLIST="$PROJECT_DIR/Astrid AppUITests/UITestSession.plist"
source "$SCRIPT_DIR/lib/uitest-session.sh"
source "$SCRIPT_DIR/lib/sim-keyboard.sh"

finish() {
    cleanup_uitest_session
    # write_uitest_session exits on a failed mint; say so on the one line that counts.
    [[ "$RESULT_PRINTED" == "true" ]] || echo "RESULT: FAILED — no test-account session (mint log: /tmp/uitest_mint.log)"
}
trap finish EXIT

[[ -n "$BASE_URL" ]] && export ASTRID_UITEST_BASE_URL="$BASE_URL"
export ASTRID_KEYBOARD_CHECK=1
write_uitest_session

DD_FLAGS=()
[[ -n "$DERIVED_DATA" ]] && DD_FLAGS=(-derivedDataPath "$DERIVED_DATA")

# One build, then a run per device. The session plist is in the test bundle, so it is written first.
FIRST_DESTINATION="$(destination_for "${DEVICES[0]#*:}")"
echo "Building for testing..."
if ! xcodebuild build-for-testing -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "Astrid App" \
        -destination "$FIRST_DESTINATION" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"} -quiet > /tmp/keyboard_check_build.log 2>&1; then
    tail -20 /tmp/keyboard_check_build.log
    result "FAILED — build-for-testing failed (/tmp/keyboard_check_build.log)"
    exit 1
fi

FAILED_DEVICES=()
BUNDLES=()
for entry in "${DEVICES[@]}"; do
    kind="${entry%%:*}"
    destination="$(destination_for "${entry#*:}")"
    bundle="$RESULTS_DIR/keyboard-check-$kind-$STAMP.xcresult"
    BUNDLES+=("$bundle")

    # A remembered hardware keyboard hides the on-screen one, which is the whole point (ADEV-214).
    ensure_software_keyboard "$(sim_udid_for_destination "$destination")"

    echo "Running on $kind ($destination)..."
    xcodebuild test-without-building -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "Astrid App" \
        -destination "$destination" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"} \
        -only-testing:"Astrid AppUITests/WebKeyboardCheckUITests" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -resultBundlePath "$bundle" -quiet > "/tmp/keyboard_check_$kind.log" 2>&1
    status=$?
    counts="$("$SCRIPT_DIR/xcresult-summary.sh" counts "$bundle" 2>/dev/null || true)"
    echo "  $kind: ${counts:-no result bundle}"
    if [[ $status -ne 0 ]]; then
        "$SCRIPT_DIR/xcresult-summary.sh" failures "$bundle" 2>/dev/null | sed 's/^/    /' || true
        FAILED_DEVICES+=("$kind")
    elif [[ "$counts" != *" passed"* || "$counts" == "0 passed"* ]]; then
        # Every test skipped is a check that looked at nothing, not a pass.
        FAILED_DEVICES+=("$kind (nothing ran: $counts)")
    fi

    shots="$RESULTS_DIR/keyboard-check-$kind-$STAMP-screenshots"
    if xcrun xcresulttool export attachments --path "$bundle" --output-path "$shots" >/dev/null 2>&1 \
            || { mkdir -p "$shots" && xcrun xcresulttool export attachments --path "$bundle" --output-path "$shots" >/dev/null 2>&1; }; then
        echo "  screenshots: $shots"
    fi
done

echo "Result bundles (screenshots attached to each test):"
printf '  %s\n' "${BUNDLES[@]}"

if [[ ${#FAILED_DEVICES[@]} -gt 0 ]]; then
    result "FAILED — ${FAILED_DEVICES[*]}"
    exit 1
fi
result "OK — every input stayed above the keyboard on ${#DEVICES[@]} device(s)"
