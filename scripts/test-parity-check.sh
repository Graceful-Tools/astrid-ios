#!/bin/bash
#
# test-parity-check.sh — the parts of `npm run parity:check` that run without a simulator
# (ADEV-1018): the plan it prints, the refusals on one RESULT line, and the composer's own
# self-test (pairing app/web captures by name, the score, the side-by-side sheet). The capture
# itself needs a Mac's simulators and a live server.
set -u
cd "$(dirname "$0")/.."
SCRIPT="./scripts/parity-check.sh"
fail=0

check() {
  local name="$1" expected_status="$2" pattern="$3"; shift 3
  local out status
  out="$(ASTRID_PARITY_CHECK_IPHONE= ASTRID_PARITY_CHECK_IPAD= "$SCRIPT" "$@" 2>&1)"; status=$?
  if [ "$status" -ne "$expected_status" ] || ! grep -qE "$pattern" <<<"$out"; then
    echo "✗ $name: expected exit $expected_status and /$pattern/; got ($status):"
    echo "$out" | sed 's/^/    /'
    fail=1
  fi
  if [ "$(grep -c '^RESULT: ' <<<"$out")" -ne 1 ]; then
    echo "✗ $name: must print exactly one RESULT line"
    fail=1
  fi
}

check "dry run plans the iPhone" 0 "iphone: platform=iOS Simulator,name=Astrid Parity iPhone 17" --dry-run
check "dry run plans the iPad" 0 "ipad: platform=iOS Simulator,name=Astrid Parity iPad Air 11-inch \(M4\)" --dry-run
check "dry run defaults to production" 0 "Server: https://www.astrid.cc" --dry-run
check "--url is the server" 0 "Server: https://preview.example.test$" --dry-run --url https://preview.example.test/
check "an id= destination passes through" 0 "ipad: platform=iOS Simulator,id=ABC-123" --dry-run --only ipad --ipad id=ABC-123
out="$("$SCRIPT" --dry-run --only iphone 2>&1)"
if grep -q "ipad:" <<<"$out"; then echo "✗ --only iphone still planned the iPad"; fail=1; fi
check "a URL that is not http(s) is refused" 2 "RESULT: FAILED — --url must be" --dry-run --url ftp://x
check "--only takes iphone, ipad or mac" 2 "RESULT: FAILED — --only takes" --dry-run --only watch
check "an unknown option is refused" 2 "RESULT: FAILED — unknown option" --frobnicate
# ADEV-1018 second slice: the dark theme on both, landscape on the iPad.
check "the iPhone runs ocean and dark" 0 "iphone: .*name=Astrid Parity iPhone 17 \(ocean, dark\)( without collapsed)?$" --dry-run
check "the iPad adds landscape" 0 "ipad: .*\(M4\) \(ocean, dark, ocean-landscape\)$" --dry-run
check "--variants overrides both" 0 "ipad: .* \(dark-landscape\)$" --dry-run --variants dark-landscape
check "--variants takes a list" 0 "iphone: .* \(light, dark-landscape\)( without collapsed)?$" --dry-run --variants light,dark-landscape
check "an unknown variant is refused" 2 "RESULT: FAILED — --variants takes" --dry-run --variants sepia-landscape
check "an empty variant is refused" 2 "RESULT: FAILED — --variants takes" --dry-run --variants light,,dark
grep -q 'TEST_RUNNER_PARITY_VARIANTS' scripts/lib/parity-capture.sh \
  || { echo "✗ parity-capture.sh does not hand the variants to the test runner"; fail=1; }
# ADEV-1018 fourth slice: the project board, and --screens to run only some.
check "every screen runs by default" 0 "Screens: list, details, board, settings, agents, sidebar, quickadd, options, assignee, due, time, repeat, lists, empty, mytasks, collapsed, opendetails, opensidebar$" --dry-run
check "--screens picks screens" 0 "Screens: board, list$" --dry-run --screens board,list
check "an unknown screen is refused" 2 "RESULT: FAILED — --screens takes" --dry-run --screens list,settingz
check "an empty screen is refused" 2 "RESULT: FAILED — --screens takes" --dry-run --screens list,,board
grep -q 'func testADEV1018_projectBoard' "Astrid AppUITests/WebParityCaptureUITests.swift" \
  || { echo "✗ WebParityCaptureUITests has no project board screen"; fail=1; }
# ADEV-1018 fifth slice: the Mac app beside desktop web, in the same window.
check "the Mac runs ocean and dark" 0 "mac: platform=macOS,arch=arm64 \(ocean, dark\)$" --dry-run --screens list
check "--only mac plans the Mac" 0 "mac: platform=macOS" --dry-run --only mac
out="$("$SCRIPT" --dry-run --only mac 2>&1)"
if grep -qE "iphone:|ipad:" <<<"$out"; then echo "✗ --only mac still planned a simulator"; fail=1; fi
check "a landscape variant is left out on the Mac" 0 "mac: .* \(dark\)$" --dry-run --screens list --variants dark,ocean-landscape
out="$("$SCRIPT" --dry-run --variants dark-landscape 2>&1)"
if grep -q "mac:" <<<"$out"; then echo "✗ a landscape-only run still planned the Mac"; fail=1; fi
check "--only mac with only landscape is refused" 2 "RESULT: FAILED — the Mac has no landscape" --dry-run --only mac --variants dark-landscape
for screen in list taskDetails projectBoard; do
  grep -q "func testADEV1018_$screen" "Astrid MacUITests/MacParityCaptureUITests.swift" \
    || { echo "✗ MacParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 sixth slice: Settings and the open sidebar, on the iPhone and iPad only (the Mac's
# Settings is a window of its own size, and its sidebar is open in every other capture).
check "settings and sidebar can be picked" 0 "Screens: settings, sidebar$" --dry-run --screens settings,sidebar
check "the Mac says which screens it leaves out" 0 "mac: .* without settings, agents, sidebar, quickadd, options, assignee, due, time, repeat, lists, mytasks, collapsed, opendetails, opensidebar$" --dry-run
out="$("$SCRIPT" --dry-run --screens settings,sidebar 2>&1)"
if grep -q "mac:" <<<"$out"; then echo "✗ a run of only iPhone and iPad screens still planned the Mac"; fail=1; fi
check "--only mac with none of its screens is refused" 2 "RESULT: FAILED — the Mac captures none of" --dry-run --only mac --screens settings
for screen in settings sidebar; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 seventh slice: quick add with the keyboard up, and the sheet behind its checkbox, on
# the iPhone and iPad only (the Mac has neither an on-screen keyboard nor a sheet there).
check "quickadd and options can be picked" 0 "Screens: quickadd, options$" --dry-run --screens quickadd,options
check "--only mac with only quick add is refused" 2 "RESULT: FAILED — the Mac captures none of" --dry-run --only mac --screens quickadd,options
for screen in quickAdd quickAddOptions; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 tenth slice: the assignee and due date pickers, opened from task details, on the iPhone
# and iPad only (the Mac opens popovers).
check "the pickers can be picked" 0 "Screens: assignee, due$" --dry-run --screens assignee,due
check "--only mac with only the pickers is refused" 2 "RESULT: FAILED — the Mac captures none of" --dry-run --only mac --screens assignee,due
for screen in assigneePicker duePicker; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 thirteenth slice: the time, repeat and list pickers, the same way.
check "the time, repeat and list pickers can be picked" 0 "Screens: time, repeat, lists$" --dry-run --screens time,repeat,lists
check "--only mac with only those pickers is refused" 2 "RESULT: FAILED — the Mac captures none of" --dry-run --only mac --screens time,repeat,lists
for screen in timePicker repeatPicker listsPicker; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 twelfth slice: an empty list, on every device, from the list web ADEV-1179 seeds.
check "the empty list can be picked" 0 "Screens: empty$" --dry-run --screens empty
check "the Mac captures the empty list" 0 "mac: .* \(ocean, dark\)$" --dry-run --only mac --screens empty
for file in "Astrid AppUITests/WebParityCaptureUITests.swift" "Astrid MacUITests/MacParityCaptureUITests.swift"; do
  grep -q "func testADEV1018_emptyList()" "$file" || { echo "✗ $file has no empty list screen"; fail=1; }
done
grep -q 'let empty: ListRef?' UITestSupport/UITestFixtures.swift \
  || { echo "✗ UITestFixtures does not read the seeded empty list"; fail=1; }
# ADEV-1018 fifteenth slice: My Tasks on the iPhone and iPad, and the iPad on its side with its
# sidebar hidden. No other family has that state: a drawer's closed state is `list`.
check "My Tasks and the collapsed sidebar can be picked" 0 "Screens: mytasks, collapsed$" --dry-run --screens mytasks,collapsed
check "the iPhone leaves the collapsed sidebar out" 0 "iphone: .* \(ocean, dark\) without collapsed$" --dry-run
check "the iPad captures the collapsed sidebar" 0 "ipad: .* \(ocean, dark, ocean-landscape\)$" --dry-run --screens collapsed
out="$("$SCRIPT" --dry-run --screens collapsed 2>&1)"
if grep -qE "iphone:|mac:" <<<"$out"; then echo "✗ a run of only the collapsed sidebar planned more than the iPad"; fail=1; fi
check "an upright iPad leaves the collapsed sidebar out" 0 "ipad: .* \(dark\) without collapsed$" --dry-run --only ipad --screens list,collapsed --variants dark
check "a run that captures nothing is refused" 2 "RESULT: FAILED — no device captures" --dry-run --screens collapsed --variants dark
check "--only iphone with only the collapsed sidebar is refused" 2 "RESULT: FAILED — no device captures" --dry-run --only iphone --screens collapsed
for screen in myTasks collapsedSidebar; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen screen"; fail=1; }
done
# ADEV-1018 sixteenth slice: interactions, as film strips cut from the simulator's own recording.
check "the interactions can be picked" 0 "Screens: opendetails, opensidebar$" --dry-run --screens opendetails,opensidebar
check "the interactions run upright whatever the variants" 0 "interactions: ocean, upright$" --dry-run --only ipad --screens list,opensidebar --variants ocean-landscape
check "--only mac with only interactions is refused" 2 "RESULT: FAILED — the Mac captures none of" --dry-run --only mac --screens opensidebar
out="$("$SCRIPT" --dry-run --screens opensidebar 2>&1)"
if ! grep -q "iphone:" <<<"$out" || ! grep -q "ipad:" <<<"$out" || grep -q "mac:" <<<"$out"; then
  echo "✗ a run of only interactions must plan the iPhone and the iPad, not the Mac"; fail=1
fi
for screen in openDetailsMotion openSidebarMotion; do
  grep -q "func testADEV1018_$screen()" "Astrid AppUITests/WebParityCaptureUITests.swift" \
    || { echo "✗ WebParityCaptureUITests has no $screen interaction"; fail=1; }
done
# The first nightly lost two open screens: a settings row is one button, not a text (web ADEV-1134),
# and a landscape iPad has no menu button to fall back on while the page has not reported yet.
grep -q 'webElements(app, NSPredicate(format: "label CONTAINS %@", text))' "Astrid AppUITests/WebParityCaptureUITests.swift" \
  || { echo "✗ a web page whose text is inside a button reads as not loaded"; fail=1; }
grep -q 'waitForWebSidebarOrMenu' "Astrid AppUITests/WebParityCaptureUITests.swift" \
  || { echo "✗ the sidebar capture looks for the web's open sidebar only once"; fail=1; }
grep -q '^ *ensure_software_keyboard ' "$SCRIPT" \
  || { echo "✗ parity-check.sh does not restore the on-screen keyboard before a simulator run"; fail=1; }
grep -q 'mac-uitest-identity.sh' "$SCRIPT" \
  || { echo "✗ parity-check.sh runs the Mac app under the shipping identity"; fail=1; }

# ADEV-1018 eighth slice: the summary says which differences core's register already agrees to.
grep -q 'node "$SCRIPT_DIR/parity-exceptions.mjs" "$OUT_DIR"' "$SCRIPT" \
  || { echo "✗ parity-check.sh does not label the agreed exceptions"; fail=1; }
node --test scripts/test-parity-exceptions.mjs >/dev/null \
  || { echo "✗ parity-exceptions: run node --test scripts/test-parity-exceptions.mjs"; fail=1; }

# ADEV-1018 ninth slice: CI's unit tests run on this Mac's "iPhone 17" and ended two captures with
# SIGTERM, so the check makes simulators of its own. It also takes a turn (ADEV-1142), which
# keeps CI off the screen while the Mac app has it. Fake: an xcrun that logs.
TMP=$(mktemp -d "${TMPDIR:-/tmp}/astrid-parity-check.XXXXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/xcrun" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
[ "$*" != "simctl list devices available" ] || echo "    ${STUB_DEVICE:-iPhone 17} (AAAA-1) (Booted)"
STUB
chmod +x "$TMP/xcrun"
export CALLS="$TMP/calls"
lib() { : > "$CALLS"; XCRUN="$TMP/xcrun" bash -c "source scripts/lib/parity-machine.sh; $1" 2>&1; }

lib 'ensure_parity_simulator "Astrid Parity iPhone 17"' >/dev/null
grep -qx 'simctl create Astrid Parity iPhone 17 iPhone 17' "$CALLS" \
  || { echo "✗ a missing parity simulator is not created from its device type"; sed 's/^/    /' "$CALLS"; fail=1; }
STUB_DEVICE="Astrid Parity iPhone 17" lib 'ensure_parity_simulator "Astrid Parity iPhone 17"' >/dev/null
if grep -q 'simctl create' "$CALLS"; then echo "✗ an existing parity simulator is created again"; fail=1; fi
lib 'ensure_parity_simulator "iPhone 17"; ensure_parity_simulator "id=ABC-123"' >/dev/null
if grep -q 'simctl create' "$CALLS"; then echo "✗ a simulator the caller named is created"; fail=1; fi
for call in ensure_parity_simulator heavy_step; do
  grep -qE "^ *(if ! )?$call " "$SCRIPT" || { echo "✗ parity-check.sh never calls $call"; fail=1; }
done
# ADEV-1018 sixteenth slice: the recorder. It returns once frames are arriving, with the time the
# first one did, and stops with the signal that finishes the file. Fake: an xcrun that records.
cat > "$TMP/recorder" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
[ -z "${STUB_NEVER:-}" ] || exit 1
trap 'echo finished >> "$CALLS"; exit 0' INT
echo "Recording started" >&2
for _ in $(seq 100); do sleep 0.05; done
STUB
chmod +x "$TMP/recorder"
record() { : > "$CALLS"; XCRUN="$TMP/recorder" bash -c "source scripts/lib/parity-machine.sh; $1" 2>&1; }
started="$(record "start_recording UDID-1 '$TMP/film.mov' && echo \"\$RECORDING_STARTED\"; stop_recording")"
[[ "$started" =~ ^[0-9]{10}\.[0-9]+$ ]] || { echo "✗ start_recording does not say when the recording began: $started"; fail=1; }
grep -q "^simctl io UDID-1 recordVideo .*$TMP/film.mov$" "$CALLS" || { echo "✗ start_recording records nothing"; fail=1; }
grep -qx finished "$CALLS" || { echo "✗ stop_recording does not let the recording finish its file"; fail=1; }
if STUB_NEVER=1 record "start_recording UDID-1 '$TMP/film.mov'" >/dev/null; then
  echo "✗ a recording that never starts reads as started"; fail=1
fi
# ADEV-1321: a short outage lost three screens. What failed is taken once more, after the rest, and
# only that. Fakes: an xcodebuild that logs its tests and fails the passes named in STUB_FAILS, an
# exporter that does nothing, and a summary that names two failures (one test in two variants).
cat > "$TMP/xcodebuild" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
pass=first; case "$*" in *-retry.xcresult*) pass=retry ;; esac
case " ${STUB_FAILS:-} " in *" $pass "*) exit 65 ;; esac
STUB
cat > "$TMP/summary" <<'STUB'
#!/bin/bash
pass=first; case "$2" in *-retry.xcresult) pass=retry ;; esac
case " ${STUB_FAILS:-} " in *" $pass "*) ;; *) [ "$1" = failures ] || echo "3 passed, 0 skipped, 0 failed"; exit ;; esac
[ "$1" = failures ] || { echo "1 passed, 0 skipped, 2 failed"; exit; }
for ((i = 0; i < ${STUB_LOST:-1}; i++)); do echo "Parity/testLost$i() — failed - blank"; echo "Parity/testLost$i() — failed - blank, dark"; done
STUB
printf '#!/bin/bash\nexit 0\n' > "$TMP/export"
chmod +x "$TMP/xcodebuild" "$TMP/summary" "$TMP/export"
take() {  # take <label>: capture two tests; the run's lines, then what it holds failed
  : > "$CALLS"
  XCODEBUILD="$TMP/xcodebuild" XCRUN="$TMP/export" XCRESULT_SUMMARY="$TMP/summary" bash -uc "
    PROJECT_DIR='$TMP' OUT_DIR='$TMP'; FAILED_DEVICES=()
    source scripts/lib/parity-capture.sh
    capture '$1' platform=x 'Astrid App' ocean '$TMP/$1-shots' -derivedDataPath dd '-only-testing:Astrid AppUITests/Parity/testLost0' '-only-testing:Astrid AppUITests/Parity/testKept'
    echo \"failed: \${FAILED_DEVICES[*]:-none}\"" 2>&1
}
passes() { grep -c -- '-resultBundlePath' "$CALLS"; }
out="$(STUB_FAILS= take iphone)"
{ [ "$(passes)" -eq 1 ] && grep -qx 'failed: none' <<<"$out"; } || { echo "✗ a clean capture is taken twice: $out"; fail=1; }
out="$(STUB_FAILS=first take iphone)"
{ [ "$(passes)" -eq 2 ] && grep -qx 'failed: none' <<<"$out"; } || { echo "✗ a screen captured on the second try still fails: $out"; fail=1; }
if grep -q ' — failed' <<<"$out"; then echo "✗ a screen captured on the second try is reported as failed"; fail=1; fi
again="$(tail -1 "$CALLS")"
grep -q -- '-derivedDataPath dd .*-only-testing:Astrid AppUITests/Parity/testLost0 ' <<<"$again" || { echo "✗ the second pass does not take the failed screen: $again"; fail=1; }
if grep -q testKept <<<"$again"; then echo "✗ the second pass takes a screen that was captured"; fail=1; fi
[ -d "$TMP/iphone-shots/retry" ] || { echo "✗ the second pass is not exported where the composer looks"; fail=1; }
out="$(STUB_FAILS='first retry' take iphone)"
{ [ "$(passes)" -eq 2 ] && grep -qx 'failed: iphone' <<<"$out" && grep -q 'testLost0() — failed' <<<"$out"; } \
  || { echo "✗ a screen lost twice is not a failure: $out"; fail=1; }
out="$(STUB_LOST=7 STUB_FAILS=first take iphone)"
{ [ "$(passes)" -eq 1 ] && grep -qx 'failed: iphone' <<<"$out"; } || { echo "✗ a device that lost most screens is run again: $out"; fail=1; }
out="$(STUB_FAILS=first take iphone-motion)"
[ "$(passes)" -eq 1 ] || { echo "✗ a filmed run is taken again without its film"; fail=1; }
grep -q 'lib/parity-capture.sh' "$SCRIPT" || { echo "✗ parity-check.sh does not use the retrying capture"; fail=1; }

# ADEV-1018 tenth slice: a local core framework a pin behind drew an assignee picker with nobody in
# it. Fakes: a check that passes once the rebuild has run, and a rebuild that says it ran.
printf '#!/bin/bash\necho "RESULT: checked"\n[ -e "$BUILT" ]\n' > "$TMP/check-framework"
printf '#!/bin/bash\necho rebuild >> "$CALLS"\n[ -n "${STUB_BUILD_FAILS:-}" ] || touch "$BUILT"\n[ -z "${STUB_BUILD_FAILS:-}" ]\n' > "$TMP/build-framework"
chmod +x "$TMP/check-framework" "$TMP/build-framework"
export BUILT="$TMP/built"
core() { : > "$CALLS"; CHECK_FRAMEWORK="$TMP/check-framework" BUILD_FRAMEWORK="$TMP/build-framework" bash -c "source scripts/lib/core-framework.sh; ensure_core_framework '$TMP'" > "$TMP/said" 2>&1; }
if STUB_BUILD_FAILS=1 core; then echo "✗ a core framework that will not build reads as ready"; fail=1; fi
core || { echo "✗ an old core framework is not rebuilt"; fail=1; }
if grep -q '^RESULT: ' "$TMP/said"; then echo "✗ the core check prints a RESULT line of its own"; fail=1; fi
grep -qx rebuild "$CALLS" || { echo "✗ an old core framework is captured as it is"; fail=1; }
core || { echo "✗ the pinned core framework is refused"; fail=1; }
if grep -q rebuild "$CALLS"; then echo "✗ the pinned core framework is built again"; fail=1; fi
rm "$BUILT"; mkdir -p "$TMP/Packages/AstridCore/AstridCoreFFI.xcframework"
echo "abc1234+local" > "$TMP/Packages/AstridCore/AstridCoreFFI.xcframework/astrid-core-revision"
core || { echo "✗ a core framework built from a local checkout is refused"; fail=1; }
if grep -q rebuild "$CALLS"; then echo "✗ a core framework built from a local checkout is overwritten"; fail=1; fi
grep -qE '^ *if ! ensure_core_framework ' "$SCRIPT" \
  || { echo "✗ parity-check.sh does not check which core the app links"; fail=1; }
# The web's menu button has been named since web ADEV-1111; looking for a nameless one found none.
grep -q 'buttons\["Open menu"\]' "Astrid AppUITests/WebParityCaptureUITests.swift" \
  || { echo "✗ the sidebar capture does not find the web's menu button by its name"; fail=1; }

grep -q '"parity:check": "./scripts/parity-check.sh"' package.json \
  || { echo "✗ package.json has no parity:check script"; fail=1; }

if command -v swift >/dev/null 2>&1; then
  swift ./scripts/parity-compose.swift --self-test || fail=1
  swift -suppress-warnings ./scripts/parity-motion.swift --self-test || fail=1
else
  echo "- parity-compose self-test skipped: no swift toolchain"
fi

[ "$fail" -eq 0 ] || exit 1
echo "✓ parity-check: plans iPhone + iPad + Mac, honours --url/--only/id=, refuses bad input on one RESULT line"
