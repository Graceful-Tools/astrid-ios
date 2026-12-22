#!/bin/bash
# parity-check.sh — the native app beside the web app, the same screen at the same size, on an
# iPhone and an iPad simulator (ADEV-1018). `npm run parity:check`.
#
# Every client should match the iOS experience, and a fix on one client should hold on the
# others. This mints one per-run test account (one set of seeded data for both sides), then on
# each simulator runs WebParityCaptureUITests: each screen is captured in the native app, then as
# the web app in the app's Debug-only web view, full bleed, so both fill the same screen. The
# captures are exported and `scripts/parity-compose.swift` writes app | web | difference per
# screen, with the share of pixels that match, into test-results/parity-<stamp>/ (summary.md
# holds the table). A low score is a finding to look at, not a failure.
#
# Screens so far: `list`, task `details`, the project `board`. Each is captured in every variant:
# the ocean and dark themes on both, and ocean in landscape on the iPad too. A variant is a theme
# (`ocean`, `light`, `dark`), with `-landscape` to turn the device. Each side is handed the theme,
# since neither follows the system appearance. Not a CI gate: it needs this Mac's simulators and a live server.
#
#   npm run parity:check                              # production
#   npm run parity:check -- --url https://preview…    # a staging/preview deploy or a local build
#   npm run parity:check -- --iphone "iPhone 17" --ipad "id=<udid>"
#   npm run parity:check -- --only iphone
#   npm run parity:check -- --variants dark,dark-landscape   # these on every device
#   npm run parity:check -- --screens board           # only these screens (list, details, board)
#   npm run parity:check -- --dry-run                 # print the plan, mint nothing
#
# Ends with one `RESULT: OK` / `RESULT: FAILED — <why>` line and the output folder.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${ASTRID_PARITY_CHECK_PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"

IPHONE="${ASTRID_PARITY_CHECK_IPHONE:-iPhone 17}"
IPAD="${ASTRID_PARITY_CHECK_IPAD:-iPad Air 11-inch (M4)}"
BASE_URL=""
ONLY=""
VARIANTS=""
SCREENS="list,details,board"
IPHONE_VARIANTS="ocean,dark"
IPAD_VARIANTS="ocean,dark,ocean-landscape"
DRY_RUN=false
DERIVED_DATA="${ASTRID_PARITY_CHECK_DERIVED_DATA:-}"

RESULT_PRINTED=false
result() {
    RESULT_PRINTED=true
    echo "RESULT: $*"
}

usage() {
    sed -n '2,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --url) BASE_URL="${2:-}"; shift 2 ;;
        --iphone) IPHONE="${2:-}"; shift 2 ;;
        --ipad) IPAD="${2:-}"; shift 2 ;;
        --only) ONLY="${2:-}"; shift 2 ;;
        --variants) VARIANTS="${2:-}"; shift 2 ;;
        --screens) SCREENS="${2:-}"; shift 2 ;;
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

if [[ -n "$VARIANTS" ]]; then
    if [[ ! "$VARIANTS" =~ ^((ocean|light|dark)(-landscape)?)(,(ocean|light|dark)(-landscape)?)*$ ]]; then
        result "FAILED — --variants takes a comma list of ocean, light or dark, each optionally -landscape; got: $VARIANTS"
        exit 2
    fi
    IPHONE_VARIANTS="$VARIANTS"
    IPAD_VARIANTS="$VARIANTS"
fi

if [[ ! "$SCREENS" =~ ^(list|details|board)(,(list|details|board))*$ ]]; then
    result "FAILED — --screens takes a comma list of list, details or board; got: $SCREENS"
    exit 2
fi

# Each screen is one test in WebParityCaptureUITests.
ONLY_TESTING=()
IFS=',' read -r -a SCREEN_LIST <<<"$SCREENS"
for screen in "${SCREEN_LIST[@]}"; do
    case "$screen" in
        list) test_name="testADEV1018_list" ;;
        details) test_name="testADEV1018_taskDetails" ;;
        board) test_name="testADEV1018_projectBoard" ;;
    esac
    ONLY_TESTING+=(-only-testing:"Astrid AppUITests/WebParityCaptureUITests/$test_name")
done

variants_for() {
    if [[ "$1" == "ipad" ]]; then echo "$IPAD_VARIANTS"; else echo "$IPHONE_VARIANTS"; fi
}

destination_for() {
    if [[ "$1" == id=* ]]; then
        echo "platform=iOS Simulator,$1"
    else
        echo "platform=iOS Simulator,name=$1"
    fi
}

DEVICES=()
case "$ONLY" in
    "") DEVICES=("iphone:$IPHONE" "ipad:$IPAD") ;;
    ipad) DEVICES=("ipad:$IPAD") ;;
    iphone) DEVICES=("iphone:$IPHONE") ;;
    *) result "FAILED — --only takes ipad or iphone, got: $ONLY"; exit 2 ;;
esac

echo "Parity check (ADEV-1018)"
echo "  Server: ${BASE_URL:-https://www.astrid.cc (production)}"
echo "  Screens: ${SCREENS//,/, }"
for entry in "${DEVICES[@]}"; do
    variants="$(variants_for "${entry%%:*}")"
    echo "  ${entry%%:*}: $(destination_for "${entry#*:}") (${variants//,/, })"
done

if [[ "$DRY_RUN" == "true" ]]; then
    result "OK — dry run, nothing minted or run"
    exit 0
fi

cd "$PROJECT_DIR" || { result "FAILED — no project at $PROJECT_DIR"; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
RESULTS_DIR="$PROJECT_DIR/test-results"
OUT_DIR="$RESULTS_DIR/parity-$STAMP"
mkdir -p "$OUT_DIR"

SESSION_PLIST="$PROJECT_DIR/Astrid AppUITests/UITestSession.plist"
source "$SCRIPT_DIR/lib/uitest-session.sh"

finish() {
    cleanup_uitest_session
    [[ "$RESULT_PRINTED" == "true" ]] || echo "RESULT: FAILED — no test-account session (mint log: /tmp/uitest_mint.log)"
}
trap finish EXIT

[[ -n "$BASE_URL" ]] && export ASTRID_UITEST_BASE_URL="$BASE_URL"
export ASTRID_PARITY_CHECK=1
write_uitest_session

DD_FLAGS=()
[[ -n "$DERIVED_DATA" ]] && DD_FLAGS=(-derivedDataPath "$DERIVED_DATA")

FIRST_DESTINATION="$(destination_for "${DEVICES[0]#*:}")"
echo "Building for testing..."
if ! xcodebuild build-for-testing -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "Astrid App" \
        -destination "$FIRST_DESTINATION" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"} -quiet > /tmp/parity_check_build.log 2>&1; then
    tail -20 /tmp/parity_check_build.log
    result "FAILED — build-for-testing failed (/tmp/parity_check_build.log)"
    exit 1
fi

FAILED_DEVICES=()
for entry in "${DEVICES[@]}"; do
    kind="${entry%%:*}"
    destination="$(destination_for "${entry#*:}")"
    bundle="$OUT_DIR/$kind.xcresult"

    echo "Capturing on $kind ($destination)..."
    # xcodebuild hands TEST_RUNNER_<name> to the UI test runner as <name>.
    TEST_RUNNER_PARITY_VARIANTS="$(variants_for "$kind")" xcodebuild test-without-building -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "Astrid App" \
        -destination "$destination" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"} \
        "${ONLY_TESTING[@]}" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -resultBundlePath "$bundle" -quiet > "/tmp/parity_check_$kind.log" 2>&1
    status=$?
    counts="$("$SCRIPT_DIR/xcresult-summary.sh" counts "$bundle" 2>/dev/null || true)"
    echo "  $kind: ${counts:-no result bundle}"
    if [[ $status -ne 0 ]]; then
        "$SCRIPT_DIR/xcresult-summary.sh" failures "$bundle" 2>/dev/null | sed 's/^/    /' || true
        FAILED_DEVICES+=("$kind")
    elif [[ "$counts" != *" passed"* || "$counts" == "0 passed"* ]]; then
        FAILED_DEVICES+=("$kind (nothing ran: $counts)")
    fi

    shots="$OUT_DIR/$kind-captures"
    mkdir -p "$shots"
    if ! xcrun xcresulttool export attachments --path "$bundle" --output-path "$shots" >/dev/null 2>&1; then
        FAILED_DEVICES+=("$kind (no captures exported)")
        continue
    fi
    # Compose what was captured even when a screen failed: the pairs that exist are still worth a look.
    swift "$SCRIPT_DIR/parity-compose.swift" "$shots" "$OUT_DIR" "$kind" | sed 's/^/  /'
    [[ ${PIPESTATUS[0]} -eq 0 ]] || FAILED_DEVICES+=("$kind (a screen has no pair)")
done

echo "Side by side: $OUT_DIR (summary.md)"

if [[ ${#FAILED_DEVICES[@]} -gt 0 ]]; then
    result "FAILED — ${FAILED_DEVICES[*]}"
    exit 1
fi
result "OK — ${#DEVICES[@]} device(s) captured; scores in $OUT_DIR/summary.md"
