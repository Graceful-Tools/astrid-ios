#!/bin/bash

# Predeploy Script for Astrid iOS
# Runs all validation checks before deployment

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib/ios-destination.sh"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Default options
RUN_UI_TESTS=false
SKIP_BUILD=false
QUICK_MODE=false

# Parse arguments
ORIGINAL_ARGS=("$@")
while [[ $# -gt 0 ]]; do
    case $1 in
        --full)
            RUN_UI_TESTS=true
            shift
            ;;
        --quick)
            QUICK_MODE=true
            shift
            ;;
        --skip-build)
            SKIP_BUILD=true
            shift
            ;;
        --help)
            echo "Astrid iOS Predeploy Script"
            echo ""
            echo "Usage: $0 [options]"
            echo ""
            echo "Options:"
            echo "  --full        Run full checks including UI tests"
            echo "  --quick       Run quick checks only (skip tests)"
            echo "  --skip-build  Skip the build verification step"
            echo "  --help        Show this help"
            echo ""
            echo "Default behavior:"
            echo "  - Check neither target's MARKETING_VERSION is already released (skips offline)"
            echo "  - Check astrid-web's released iOS version matches the App Store (skips offline)"
            echo "  - Check localizations"
            echo "  - Check brand literals"
            echo "  - Audit partner brand profiles"
            echo "  - Run unit tests"
            echo "  - Verify build compiles"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

# One heavy step at a time on this Mac, CI included (ADEV-1142).
source "$SCRIPT_DIR/lib/heavy-step.sh"
heavy_step "predeploy${ORIGINAL_ARGS[*]+ ${ORIGINAL_ARGS[*]}}" "$SCRIPT_DIR/predeploy.sh" ${ORIGINAL_ARGS[@]+"${ORIGINAL_ARGS[@]}"}

cd "$PROJECT_DIR"

echo ""
echo -e "${CYAN}╔════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║           Astrid iOS Predeploy Checks                      ║${NC}"
echo -e "${CYAN}╚════════════════════════════════════════════════════════════╝${NC}"
echo ""

STEP=0
TOTAL_STEPS=9
if [[ "$RUN_UI_TESTS" == "true" ]]; then
    TOTAL_STEPS=12
fi
if [[ "$QUICK_MODE" == "true" ]]; then
    TOTAL_STEPS=7
fi

# Print the numbered banner for the next step.
step() {
    STEP=$((STEP + 1))
    echo -e "${BLUE}[$STEP/$TOTAL_STEPS] $1${NC}"
    echo ""
}

# Run a gate script; exit with the given failure message if it fails.
gate() {
    local ok="$1" fail="$2"; shift 2
    if "$@"; then
        echo -e "${GREEN}✓ $ok${NC}"
    else
        echo -e "${RED}✗ $fail${NC}"
        exit 1
    fi
    echo ""
}

# The simulator build. One definition — the quick-mode path used to carry its own copy.
build_ios() {
    set +e
    xcodebuild build \
        -scheme "Astrid App" \
        -destination "$ASTRID_IOS_DESTINATION" \
        -quiet 2>&1
    local build_exit=$?
    set -e
    [[ $build_exit -eq 0 ]]
}

# Step 1: App Store version state (AITD-396)
# First, in every mode, because it is the cheapest check and the one that used to cost the most
# to miss: a MARKETING_VERSION that App Store Connect has already released makes Xcode Cloud fail
# nine minutes in with a bare "PrepareBuildForAppStoreConnect failed" and nothing in the logs.
# Both targets — they version independently under one app record, and the failure mode is one
# of them drifting. Fails ONLY on a positive collision: no key or no network prints a "skipped"
# line and passes, so the gate still runs offline. In quick mode too: that is the mode people
# reach for in a hurry, which is exactly when this gets missed.
step "Checking App Store version state..."
gate "Version check passed" "Version check failed — a released MARKETING_VERSION cannot take new builds" \
    "$SCRIPT_DIR/check-version.sh" all

# Step 2: astrid-web's released-version table vs the actual App Store (AITD-407)
# The in-app Update card reads the iOS row of `RELEASED_APP_VERSIONS` from astrid-web, which is
# hand-maintained and goes stale when a release here goes live. Ahead-of-store is the direction
# that hurts — every user nagged on every launch to install something that does not exist — so
# that fails; behind-the-store only warns, because it is the correct state for the hours after a
# release. iOS only: the Mac row is resolved per request from GitHub Releases, because the Mac
# app is not on the App Store (AWTD-942), so there is nothing there to drift.
# Skips (and passes) with no key, no network or no astrid-web checkout, like the check above.
step "Checking the released-version table..."
gate "App version table matches the App Store" \
    "App version table is AHEAD of the App Store — users are being nagged to install a build that is not there" \
    "$SCRIPT_DIR/check-app-version-table.sh"

# Step 3: Localization checks
step "Checking localizations..."
gate "Localization checks passed" "Localization checks failed" "$SCRIPT_DIR/check-localizations.sh"

# Step 3b: Source contracts (AITD-533) — the rules the compiler cannot check (no URLSession.shared,
# no network client in a view, every key in every language, the Mac's entitlement allowlist…),
# run once here rather than as source greps inside both simulator test runs.
step "Checking source contracts..."
gate "Source contracts hold" "Source contracts broken" node "$SCRIPT_DIR/check-source-contracts.mjs"

# Step 4: Brand-literal checks (whitelabel — task 97208a72)
# Its own gate, not folded into the unit tests, so a whitelabel regression is reported
# as itself rather than as one failure among 1200. A brand literal is invisible on an
# Astrid build and only surfaces on a partner's, where nobody is watching.
step "Checking brand literals and design budgets..."
gate "Brand checks passed" "Brand checks failed" "$SCRIPT_DIR/check-brand.sh"
# The design ratchet (AITD-608), in the same step: colours, sizes, durations and copy typed out
# instead of asked of Theme/AstridTokens and Localizable.strings. Counted per target against
# scripts/design-metrics.budget.json, and a count may only fall. Mirror of web's check:design.
gate "Design counts within budget" "Design counts rose above budget — use the token or string key, do not raise the budget" \
    node "$SCRIPT_DIR/report-design-metrics.mjs" --check

# Step 5: The astrid-core framework (docs/CORE_MIGRATION.md)
# The apps link a prebuilt Rust framework: a local build when one is present, the pinned release
# otherwise, which is all Xcode Cloud ever sees. Testing against a local build of some other core
# revision would test an app nobody will install, so the two must be the same revision — and
# there must be a release at all, or Xcode Cloud cannot resolve the package.
step "Checking the astrid-core framework..."
gate "astrid-core framework matches the pinned release" \
    "astrid-core framework mismatch — see the message above" \
    "$SCRIPT_DIR/core/check-framework.sh"
# The download every Xcode Cloud run pays for, and the slices a local build links (AITD-625).
gate "astrid-core framework within its size budget" \
    "astrid-core framework over its size budget — see scripts/core/size-budget.json" \
    node "$SCRIPT_DIR/core/check-size.mjs"
# A local framework must link the system SQLite, like the release built by the same script (AITD-644).
gate "astrid-core framework links the system SQLite" \
    "astrid-core framework bundles its own SQLite — see scripts/core/check-sqlite.mjs" \
    node "$SCRIPT_DIR/core/check-sqlite.mjs"

# Step 6: Build verification (unless skipped). Quick mode builds too, after the cheap checks.
if [[ "$SKIP_BUILD" != "true" ]]; then
    step "Verifying build compiles..."
    gate "Build verification passed" "Build failed" build_ios
fi

# Step 7: Partner brand audit (unless quick mode)
# Its own gate for the same reason as the web's brand matrix: a whitelabel regression
# should be reported as itself. This is the ONLY gate that can see one — on an Astrid
# build every brand assertion is vacuous, because a reverted literal still compares
# equal to the configured value. Task 97208a72.
if [[ "$QUICK_MODE" != "true" ]]; then
    step "Auditing partner brand profiles..."
    # ADEV-685: about 20 minutes, so a branch whose every change is one no brand build reads
    # (scripts, docs, config) skips it. Never in CI, never on the merged main (no diff), and a
    # path the rule doesn't know runs it. The rule and its tests: scripts/lib/brand-audit-needed.mjs.
    if BRAND_AUDIT_WHY=$(node "$SCRIPT_DIR/lib/brand-audit-needed.mjs"); then
        gate "Brand audit passed" "Brand audit failed" "$SCRIPT_DIR/check-brands.sh"
    else
        echo -e "${YELLOW}  Brand audit ${BRAND_AUDIT_WHY}${NC}"
    fi
fi

# Step 8: Unit tests (unless quick mode)
if [[ "$QUICK_MODE" != "true" ]]; then
    step "Running unit tests..."
    gate "Unit tests passed" "Unit tests failed" "$SCRIPT_DIR/run-tests.sh"
    # The version check above is a shell script; this is its test (AITD-396). Here rather than
    # in run-tests.sh because it is not an Xcode test, and it takes well under a second.
    gate "Script tests passed" "Script tests failed" "$SCRIPT_DIR/test-check-version.sh"
    gate "App version table script tests passed" "App version table script tests failed" \
        "$SCRIPT_DIR/test-check-app-version-table.sh"
    gate "fixall loop script tests passed" "fixall loop script tests failed" \
        "$SCRIPT_DIR/test-fixall-loop.sh"
    gate "iOS destination script tests passed" "iOS destination script tests failed" \
        "$SCRIPT_DIR/test-ios-destination.sh"
    gate "simulator keyboard script tests passed" "simulator keyboard script tests failed" \
        "$SCRIPT_DIR/test-sim-keyboard.sh"
    gate "xcresult summary script tests passed" "xcresult summary script tests failed" \
        "$SCRIPT_DIR/test-xcresult-summary.sh"
    gate "monkey verdict script tests passed" "monkey verdict script tests failed" \
        "$SCRIPT_DIR/test-monkey-verdict.sh"
    gate "brand variant smoke check tests passed" "brand variant smoke check tests failed" \
        "$SCRIPT_DIR/test-brand-variant-smoke.sh"
    gate "Apple signing script tests passed" "Apple signing script tests failed" \
        node --test "$SCRIPT_DIR/test-developer-id.mjs" "$SCRIPT_DIR/test-appstore-release.mjs" "$SCRIPT_DIR/test-appstore-submit.mjs"
    gate "Gate safety and workflow tests passed" "Gate safety or workflow tests failed" \
        node --test "$SCRIPT_DIR/test-brand-audit-snapshot.mjs" "$SCRIPT_DIR/test-brand-audit-needed.mjs" "$SCRIPT_DIR/test-test-runner-safety.mjs" \
        "$SCRIPT_DIR/test-predeploy-workflow.mjs"
    # The AstridCore package's tests and the Rust binding tests, which nothing ran (AITD-541).
    gate "astrid-core package and binding tests passed" "astrid-core package or binding tests failed" \
        "$SCRIPT_DIR/test-core.sh"
fi

# Step 9: UI tests (only with --full)
if [[ "$RUN_UI_TESTS" == "true" ]]; then
    step "Running UI tests..."
    gate "UI tests passed" "UI tests failed" "$SCRIPT_DIR/run-tests.sh" --ui --no-unit
fi

# Step 10: Mac tests (only with --full)
if [[ "$RUN_UI_TESTS" == "true" ]]; then
    step "Running Mac tests..."
    gate "Mac tests passed" "Mac tests failed" "$SCRIPT_DIR/run-mac-tests.sh"
fi

# Step 11: Mac UI tests, signed in with a per-run account (AITD-529; only with --full). After the
# Mac unit tests, never alongside them: both drive the same Mac.
if [[ "$RUN_UI_TESTS" == "true" ]]; then
    step "Running Mac UI tests..."
    gate "Mac UI tests passed" "Mac UI tests failed" "$SCRIPT_DIR/run-mac-tests.sh" --ui
fi

# Summary
echo ""
echo -e "${CYAN}╔════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║                                                            ║${NC}"
echo -e "${CYAN}║  ${GREEN}✓ All predeploy checks passed!${CYAN}                           ║${NC}"
echo -e "${CYAN}║                                                            ║${NC}"
echo -e "${CYAN}║  Ready to push to main for Xcode Cloud deployment.        ║${NC}"
echo -e "${CYAN}║                                                            ║${NC}"
echo -e "${CYAN}╚════════════════════════════════════════════════════════════╝${NC}"
echo ""
