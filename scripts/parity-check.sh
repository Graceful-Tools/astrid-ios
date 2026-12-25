#!/bin/bash
# parity-check.sh — the native app beside the web app, the same screen at the same size, on an
# iPhone and an iPad simulator and in the Mac app's window (ADEV-1018). `npm run parity:check`.
#
# Every client should match the iOS experience, and a fix on one client should hold on the
# others. This mints one per-run test account (one set of seeded data for both sides), then on
# each simulator runs WebParityCaptureUITests, and on this Mac MacParityCaptureUITests: each
# screen is captured in the native app, then as the web app in the app's Debug-only web view, full
# bleed, so both fill the same screen or window. The
# captures are exported and `scripts/parity-compose.swift` writes app | web | difference per
# screen, with the share of pixels that match, into test-results/parity-<stamp>/ (summary.md
# holds the table). A low score is a finding to look at, not a failure. Under the table,
# `parity-exceptions.mjs` lists the differences core's exceptions register already agrees to.
#
# Screens so far: `list`, task `details`, the project `board`, an `empty` list, and on the iPhone
# and iPad only, 'settings', its 'agents' page, the open `sidebar`, `quickadd` (typed into, with the on-screen keyboard up),
# quick add's `options` sheet, task details' `assignee`, `due`, `time`, `repeat` and `lists` pickers,
# and `mytasks`. `collapsed`, the list with its sidebar hidden, is the iPad on its side only: a
# phone and an upright iPad keep the sidebar in a drawer, closed in `list`.
#
# Interactions, on the iPhone and iPad: `opendetails` (tap a task), `opensidebar` (tap the menu
# button) and `swiperow` (drag a task row left and let go before it deletes). The simulator films
# them, and `scripts/parity-motion.swift` writes the frames, app above web, with how long each side
# took to come to rest from the finger lifting (ADEV-1219). They have no match score, and run in ocean, upright, whatever the variants.
#
# Every variant: the ocean and dark themes on both, and ocean in landscape on the iPad too. A variant is a theme
# (`ocean`, `light`, `dark`), with `-landscape` to turn the device. Each side is handed the theme,
# since neither follows the system appearance. The Mac has no landscape, so those are left out
# there. It takes over the screen while it runs, and needs developer mode and an unlocked screen.
# Not a CI gate: it needs this Mac's simulators and a live server.
#
#   npm run parity:check                              # production
#   npm run parity:check -- --url https://preview…    # a staging/preview deploy or a local build
#   npm run parity:check -- --iphone "iPhone 17" --ipad "id=<udid>"
#   npm run parity:check -- --only iphone             # or ipad, or mac
#   npm run parity:check -- --variants dark,dark-landscape   # these on every device
#   npm run parity:check -- --screens board,settings  # only these screens
#   npm run parity:check -- --dry-run                 # print the plan, mint nothing
#
# Ends with one `RESULT: OK` / `RESULT: FAILED — <why>` line and the output folder.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${ASTRID_PARITY_CHECK_PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"

# Simulators of its own: CI uses "iPhone 17" on this Mac (lib/parity-machine.sh).
IPHONE="${ASTRID_PARITY_CHECK_IPHONE:-Astrid Parity iPhone 17}"
IPAD="${ASTRID_PARITY_CHECK_IPAD:-Astrid Parity iPad Air 11-inch (M4)}"
BASE_URL=""
ONLY=""
VARIANTS=""
SCREENS="list,details,board,settings,agents,sidebar,quickadd,options,assignee,due,time,repeat,lists,empty,mytasks,collapsed,opendetails,opensidebar,swiperow"
IPHONE_VARIANTS="ocean,dark"
IPAD_VARIANTS="ocean,dark,ocean-landscape"
MAC_VARIANTS="ocean,dark"
MAC_DESTINATION="platform=macOS,arch=arm64"
# The Mac UI suite's own build folder (run-mac-tests.sh --ui): its app is re-identified after the
# build, so it must never be the folder the unit tests use.
MAC_DERIVED_DATA="${ASTRID_PARITY_CHECK_MAC_DERIVED_DATA:-/tmp/astrid-mac-ui-dd}"
DRY_RUN=false
DERIVED_DATA="${ASTRID_PARITY_CHECK_DERIVED_DATA:-}"

RESULT_PRINTED=false
result() {
    RESULT_PRINTED=true
    echo "RESULT: $*"
}

usage() {
    sed -n '2,37p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

ORIGINAL_ARGS=("$@")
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
    MAC_VARIANTS=""
    IFS=',' read -r -a VARIANT_LIST <<<"$VARIANTS"
    for variant in "${VARIANT_LIST[@]}"; do
        [[ "$variant" == *-landscape ]] || MAC_VARIANTS="${MAC_VARIANTS:+$MAC_VARIANTS,}$variant"
    done
fi

SCREEN_NAMES="list|details|board|settings|agents|sidebar|quickadd|options|assignee|due|time|repeat|lists|empty|mytasks|collapsed|opendetails|opensidebar|swiperow"
if [[ ! "$SCREENS" =~ ^($SCREEN_NAMES)(,($SCREEN_NAMES))*$ ]]; then
    result "FAILED — --screens takes a comma list of ${SCREEN_NAMES//|/, }; got: $SCREENS"
    exit 2
fi

# Each screen is one test, of the same name, in WebParityCaptureUITests and MacParityCaptureUITests.
# The Mac leaves out 'settings' and 'agents' (its own window, of its own size, so no pair with the web page),
# `sidebar` (open in every other Mac capture), `quickadd` and `options` (no on-screen keyboard
# or sheet there), the pickers of task details (popovers there), `mytasks` and `collapsed`
# (not written for it yet), and the interactions (filmed by the simulator).
ONLY_TESTING=()
COLLAPSED_TESTING=()
MOTION_TESTING=()
MAC_ONLY_TESTING=()
MAC_LEFT_OUT=""
IFS=',' read -r -a SCREEN_LIST <<<"$SCREENS"
for screen in "${SCREEN_LIST[@]}"; do
    case "$screen" in
        list) test_name="testADEV1018_list" ;;
        details) test_name="testADEV1018_taskDetails" ;;
        board) test_name="testADEV1018_projectBoard" ;;
        settings) test_name="testADEV1018_settings" ;;
        agents) test_name="testADEV1222_agents" ;;
        sidebar) test_name="testADEV1018_sidebar" ;;
        quickadd) test_name="testADEV1018_quickAdd" ;;
        options) test_name="testADEV1018_quickAddOptions" ;;
        assignee) test_name="testADEV1018_assigneePicker" ;;
        due) test_name="testADEV1018_duePicker" ;;
        time) test_name="testADEV1018_timePicker" ;;
        repeat) test_name="testADEV1018_repeatPicker" ;;
        lists) test_name="testADEV1018_listsPicker" ;;
        empty) test_name="testADEV1018_emptyList" ;;
        mytasks) test_name="testADEV1018_myTasks" ;;
        collapsed) test_name="testADEV1018_collapsedSidebar" ;;
        opendetails) test_name="testADEV1018_openDetailsMotion" ;;
        opensidebar) test_name="testADEV1018_openSidebarMotion" ;;
        swiperow) test_name="testADEV1018_swipeRowMotion" ;;
    esac
    selector="-only-testing:Astrid AppUITests/WebParityCaptureUITests/$test_name"
    case "$screen" in
        collapsed) COLLAPSED_TESTING=("$selector") ;;
        opendetails|opensidebar|swiperow) MOTION_TESTING+=("$selector") ;;
        *) ONLY_TESTING+=("$selector") ;;
    esac
    case "$screen" in
        settings|agents|sidebar|quickadd|options|assignee|due|time|repeat|lists|mytasks|collapsed|opendetails|opensidebar|swiperow) MAC_LEFT_OUT="${MAC_LEFT_OUT:+$MAC_LEFT_OUT, }$screen" ;;
        *) MAC_ONLY_TESTING+=(-only-testing:"Astrid MacUITests/MacParityCaptureUITests/$test_name") ;;
    esac
done

variants_for() {
    case "$1" in
        ipad) echo "$IPAD_VARIANTS" ;;
        mac) echo "$MAC_VARIANTS" ;;
        *) echo "$IPHONE_VARIANTS" ;;
    esac
}

# Only an iPad on its side has a sidebar to collapse.
captures_collapsed() {
    [[ ${#COLLAPSED_TESTING[@]} -gt 0 && "$1" == ipad && "$IPAD_VARIANTS" == *-landscape* ]]
}

# Whether this simulator captures any still of the screens asked for.
has_stills() {
    [[ ${#ONLY_TESTING[@]} -gt 0 ]] || captures_collapsed "$1"
}

# Whether it has anything to do at all.
has_screens() {
    [[ ${#MOTION_TESTING[@]} -gt 0 ]] || has_stills "$1"
}

destination_for() {
    if [[ "$1" == platform=* ]]; then
        echo "$1"
    elif [[ "$1" == id=* ]]; then
        echo "platform=iOS Simulator,$1"
    else
        echo "platform=iOS Simulator,name=$1"
    fi
}

DEVICES=()
case "$ONLY" in
    "")
        ! has_screens iphone || DEVICES+=("iphone:$IPHONE")
        ! has_screens ipad || DEVICES+=("ipad:$IPAD")
        [[ -z "$MAC_VARIANTS" || ${#MAC_ONLY_TESTING[@]} -eq 0 ]] || DEVICES+=("mac:$MAC_DESTINATION")
        ;;
    ipad) ! has_screens ipad || DEVICES=("ipad:$IPAD") ;;
    iphone) ! has_screens iphone || DEVICES=("iphone:$IPHONE") ;;
    mac)
        if [[ -z "$MAC_VARIANTS" ]]; then
            result "FAILED — the Mac has no landscape; --variants named nothing else: $VARIANTS"
            exit 2
        fi
        if [[ ${#MAC_ONLY_TESTING[@]} -eq 0 ]]; then
            result "FAILED — the Mac captures none of --screens $SCREENS (it has list, details, board and empty)"
            exit 2
        fi
        DEVICES=("mac:$MAC_DESTINATION")
        ;;
    *) result "FAILED — --only takes iphone, ipad or mac, got: $ONLY"; exit 2 ;;
esac
if [[ ${#DEVICES[@]} -eq 0 ]]; then
    result "FAILED — no device captures --screens $SCREENS (collapsed is the iPad's, in a -landscape variant)"
    exit 2
fi

echo "Parity check (ADEV-1018)"
echo "  Server: ${BASE_URL:-https://www.astrid.cc (production)}"
echo "  Screens: ${SCREENS//,/, }"
for entry in "${DEVICES[@]}"; do
    variants="$(variants_for "${entry%%:*}")"
    left_out=""
    if [[ "$entry" == mac:* ]]; then
        [[ -z "$MAC_LEFT_OUT" ]] || left_out=" without $MAC_LEFT_OUT"
    elif [[ ${#COLLAPSED_TESTING[@]} -gt 0 ]] && ! captures_collapsed "${entry%%:*}"; then
        left_out=" without collapsed"
    fi
    echo "  ${entry%%:*}: $(destination_for "${entry#*:}") (${variants//,/, })$left_out"
done
[[ ${#MOTION_TESTING[@]} -eq 0 ]] || echo "  interactions: ocean, upright"

if [[ "$DRY_RUN" == "true" ]]; then
    result "OK — dry run, nothing minted or run"
    exit 0
fi

# One heavy step at a time on this Mac, CI included (ADEV-1142).
source "$SCRIPT_DIR/lib/heavy-step.sh"
heavy_step "parity check" "$SCRIPT_DIR/parity-check.sh" ${ORIGINAL_ARGS[@]+"${ORIGINAL_ARGS[@]}"}

cd "$PROJECT_DIR" || { result "FAILED — no project at $PROJECT_DIR"; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
RESULTS_DIR="$PROJECT_DIR/test-results"
OUT_DIR="$RESULTS_DIR/parity-$STAMP"
mkdir -p "$OUT_DIR"

SESSION_PLIST="$PROJECT_DIR/Astrid AppUITests/UITestSession.plist"
MAC_SESSION_PLIST="$PROJECT_DIR/Astrid MacUITests/UITestSession.plist"
source "$SCRIPT_DIR/lib/uitest-session.sh"
source "$SCRIPT_DIR/lib/mac-ui-ready.sh"
source "$SCRIPT_DIR/lib/mac-adhoc-signing.sh"
source "$SCRIPT_DIR/lib/sim-keyboard.sh"
source "$SCRIPT_DIR/lib/parity-machine.sh"

finish() {
    stop_recording
    rm -f "$MAC_SESSION_PLIST"
    cleanup_uitest_session
    [[ "$RESULT_PRINTED" == "true" ]] || echo "RESULT: FAILED — no test-account session (mint log: /tmp/uitest_mint.log)"
}
trap finish EXIT

source "$SCRIPT_DIR/lib/core-framework.sh"
if ! ensure_core_framework "$PROJECT_DIR"; then
    result "FAILED — the app would link an astrid-core other than the pinned one (scripts/core/check-framework.sh)"
    exit 1
fi

[[ -n "$BASE_URL" ]] && export ASTRID_UITEST_BASE_URL="$BASE_URL"
export ASTRID_PARITY_CHECK=1
# The account is named after the run, and its name is on screen: always the same length, so a
# longer process id cannot wrap a line and move the score.
export ASTRID_UITEST_RUN_ID="${ASTRID_UITEST_RUN_ID:-local-$(printf %05d $$)-$(date +%s)}"
write_uitest_session

for entry in "${DEVICES[@]}"; do
    if ! ensure_parity_simulator "${entry#*:}"; then
        result "FAILED — could not make the simulator ${entry#*:} (does Xcode have that device type?)"
        exit 1
    fi
done

DD_FLAGS=()
[[ -n "$DERIVED_DATA" ]] && DD_FLAGS=(-derivedDataPath "$DERIVED_DATA")

# Build one family's app and tests: `build <scheme> <log> <xcodebuild flags…>`.
build() {
    local scheme="$1" log="$2"; shift 2
    echo "Building $scheme for testing..."
    if ! xcodebuild build-for-testing -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "$scheme" \
            "$@" -quiet > "$log" 2>&1; then
        # The errors by name; the tail of a compile failure is one command line pages long.
        grep -E "error:" "$log" | sort -u | head -20 || tail -20 "$log"
        return 1
    fi
}

if [[ "${DEVICES[0]}" != mac:* ]]; then
    if ! build "Astrid App" /tmp/parity_check_build.log \
            -destination "$(destination_for "${DEVICES[0]#*:}")" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"}; then
        result "FAILED — build-for-testing failed (/tmp/parity_check_build.log)"
        exit 1
    fi
fi

FAILED_DEVICES=()

# Run tests on one device and export what they attached:
# `capture <label> <destination> <scheme> <variants> <attachments dir> <xcodebuild flags…>`.
# Fails only when there is nothing to compose from; a failed test is noted and the rest stands.
capture() {
    local label="$1" destination="$2" scheme="$3" variants="$4" shots="$5"; shift 5
    local bundle="$OUT_DIR/$label.xcresult" status counts
    echo "Capturing on $label ($destination)..."
    # xcodebuild hands TEST_RUNNER_<name> to the UI test runner as <name>.
    TEST_RUNNER_PARITY_VARIANTS="$variants" xcodebuild test-without-building -project "$PROJECT_DIR/Astrid App.xcodeproj" -scheme "$scheme" \
        -destination "$destination" "$@" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -resultBundlePath "$bundle" -quiet > "/tmp/parity_check_$label.log" 2>&1
    status=$?
    counts="$("$SCRIPT_DIR/xcresult-summary.sh" counts "$bundle" 2>/dev/null || true)"
    echo "  $label: ${counts:-no result bundle}"
    if [[ $status -ne 0 ]]; then
        "$SCRIPT_DIR/xcresult-summary.sh" failures "$bundle" 2>/dev/null | sed 's/^/    /' || true
        FAILED_DEVICES+=("$label")
    elif [[ "$counts" != *" passed"* || "$counts" == "0 passed"* ]]; then
        FAILED_DEVICES+=("$label (nothing ran: $counts)")
    fi

    mkdir -p "$shots"
    if ! xcrun xcresulttool export attachments --path "$bundle" --output-path "$shots" >/dev/null 2>&1; then
        FAILED_DEVICES+=("$label (no captures exported)")
        return 1
    fi
}

# The interactions, filmed by the simulator while the tests do them: `film <kind> <destination>`.
film() {
    local label="$1-motion" shots="$OUT_DIR/$1-motion-captures" movie="$OUT_DIR/$1-motion.mov" began exported=true
    if ! start_recording "$(sim_udid_for_destination "$2")" "$movie"; then
        FAILED_DEVICES+=("$label (the simulator would not record, $movie.log)")
        return
    fi
    began="$RECORDING_STARTED"
    capture "$label" "$2" "Astrid App" ocean "$shots" ${DD_FLAGS[@]+"${DD_FLAGS[@]}"} "${MOTION_TESTING[@]}" || exported=false
    stop_recording
    [[ "$exported" == true ]] || return
    swift -suppress-warnings "$SCRIPT_DIR/parity-motion.swift" "$movie" "$began" "$shots" "$OUT_DIR" "$1" | sed 's/^/  /'
    [[ ${PIPESTATUS[0]} -eq 0 ]] || FAILED_DEVICES+=("$label (an interaction has no pair)")
}

for entry in "${DEVICES[@]}"; do
    kind="${entry%%:*}"
    destination="$(destination_for "${entry#*:}")"
    scheme="Astrid App"
    flags=(${DD_FLAGS[@]+"${DD_FLAGS[@]}"} ${ONLY_TESTING[@]+"${ONLY_TESTING[@]}"})
    ! captures_collapsed "$kind" || flags+=("${COLLAPSED_TESTING[@]}")

    if [[ "$kind" == "mac" ]]; then
        # The simulators' captures stand even when the Mac cannot run its own.
        if ! mac_ui_ready; then
            FAILED_DEVICES+=("mac ($MAC_UI_NOT_READY)")
            continue
        fi
        scheme="Astrid Mac"
        flags=(-derivedDataPath "$MAC_DERIVED_DATA" "${MAC_ONLY_TESTING[@]}")
        # The same account for every family; the plist is copied into the Mac UI test bundle.
        cp "$SESSION_PLIST" "$MAC_SESSION_PLIST"
        if ! build "$scheme" /tmp/parity_check_build_mac.log -destination "$destination" \
                -derivedDataPath "$MAC_DERIVED_DATA" "${MAC_ADHOC_SIGNING[@]}"; then
            FAILED_DEVICES+=("mac (build-for-testing failed, /tmp/parity_check_build_mac.log)")
            continue
        fi
        # Its own bundle id before anything launches it, so it never opens the installed app's data.
        if ! "$SCRIPT_DIR/lib/mac-uitest-identity.sh" "$MAC_DERIVED_DATA/Build/Products/Debug/Astrid.app"; then
            FAILED_DEVICES+=("mac (the test copy was not re-identified)")
            continue
        fi
    else
        # A remembered hardware keyboard hides the on-screen one `quickadd` shows (ADEV-214).
        ensure_software_keyboard "$(sim_udid_for_destination "$destination")"
    fi

    shots="$OUT_DIR/$kind-captures"
    if [[ "$kind" == mac ]] || has_stills "$kind"; then
        if capture "$kind" "$destination" "$scheme" "$(variants_for "$kind")" "$shots" "${flags[@]}"; then
            # Compose what was captured even when a screen failed: the pairs that exist are still worth a look.
            swift "$SCRIPT_DIR/parity-compose.swift" "$shots" "$OUT_DIR" "$kind" | sed 's/^/  /'
            [[ ${PIPESTATUS[0]} -eq 0 ]] || FAILED_DEVICES+=("$kind (a screen has no pair)")
        fi
    fi
    [[ "$kind" == mac || ${#MOTION_TESTING[@]} -eq 0 ]] || film "$kind" "$destination"
done

# Which of the differences are already agreed, from core's exceptions register.
if [[ -s "$OUT_DIR/summary.md" ]]; then
    node "$SCRIPT_DIR/parity-exceptions.mjs" "$OUT_DIR" | sed 's/^/  /'
    [[ ${PIPESTATUS[0]} -eq 0 ]] || FAILED_DEVICES+=("agreed exceptions (scripts/parity-exceptions.json does not match core's register)")
fi

echo "Side by side: $OUT_DIR (summary.md)"

if [[ ${#FAILED_DEVICES[@]} -gt 0 ]]; then
    result "FAILED — ${FAILED_DEVICES[*]}"
    exit 1
fi
result "OK — ${#DEVICES[@]} device(s) captured; scores in $OUT_DIR/summary.md"
