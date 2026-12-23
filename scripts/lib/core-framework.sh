# shellcheck shell=bash
#
# core-framework.sh — sourced by parity-check.sh so the apps it captures link the pinned astrid-core
# (ADEV-1018).
#
# A local AstridCoreFFI.xcframework wins over the released one, and it stays behind when a pin bump
# lands. On 2026-12-23 the loop's was a pin old: the app could not read that core's answer, and its
# assignee picker was captured with nobody in it. Predeploy refuses such a framework; an unattended
# check has nobody to ask, so this rebuilds it.
#
#   ensure_core_framework <project dir>   0 once the framework is the pinned core, or is one built on
#                                         purpose from a local checkout (`+local`, said out loud)
#
# Seams for scripts/test-parity-check.sh: CHECK_FRAMEWORK and BUILD_FRAMEWORK.

ensure_core_framework() {
    local check="${CHECK_FRAMEWORK:-$1/scripts/core/check-framework.sh}"
    local rebuild="${BUILD_FRAMEWORK:-$1/scripts/core/build-xcframework.sh}"
    local log="${TMPDIR:-/tmp}/astrid-core-framework.log"
    local built
    "$check" >/dev/null 2>&1 && return 0
    built="$(cat "$1/Packages/AstridCore/AstridCoreFFI.xcframework/astrid-core-revision" 2>/dev/null)"
    if [[ "$built" == *+local ]]; then
        echo "Using the local astrid-core build ${built:0:7}, not the pinned one."
        return 0
    fi
    echo "The local astrid-core framework is not the pinned one; rebuilding it (a few minutes)..."
    if ! "$rebuild" >"$log" 2>&1; then
        tail -5 "$log"
        return 1
    fi
    # Its verdict without the RESULT line: the caller prints the only one.
    if ! built="$("$check" 2>&1)"; then
        echo "${built//RESULT: /}"
        return 1
    fi
}
