#!/bin/bash
# test-monkey-verdict.sh — self-test for monkey-test.sh's verdict (AITD-530).
#
# The weekly Mac monkey failed four Mondays running on a locked screen and reported it as "did
# not survive": a month-old false red. The verdict is now a pure function of the xcodebuild log
# and exit code, reachable with `monkey-test.sh --classify <log> <rc>`, so it is pinned here.
set -uo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d "${TMPDIR:-/tmp}/astrid-monkey-test.XXXXXXXX") || exit 1
if [[ "${ASTRID_KEEP_TEST_FIXTURES:-0}" != 1 ]]; then trap 'rm -rf "$TMP"' EXIT; fi
FAILS=0

check() {  # name, expected verdict word, rc, log body
  printf "%s\n" "$4" > "$TMP/log"
  local got; got=$(./scripts/monkey-test.sh --classify "$TMP/log" "$3" 2>&1 | head -1)
  if [[ "$got" == "$2"* ]]; then echo "  ✓ $1"; else echo "  ✗ $1 — expected $2, got: $got"; FAILS=$((FAILS+1)); fi
}

echo "monkey-test.sh verdict"
check "locked screen is HARNESS, not a crash" harness 65 \
  "/x/MacMonkeyUITests.swift:36: error: -[Astrid_MacUITests.MacMonkeyUITests testMonkey] : Failed to activate application 'Graceful-Tools-Inc.Astrid-App at /x/Astrid.app' (current state: Running Background)
Test Case '-[Astrid_MacUITests.MacMonkeyUITests testMonkeyStressesTheMacAppWithoutCrashingOrHanging]' failed (62.878 seconds)."
check "a real failure is FAILED" failed 65 \
  "Test Case '-[Astrid_AppUITests.MonkeyUITests testMonkey]' failed (12.0 seconds)."
check "a skipped monkey is FAILED" failed 0 \
  "Test Case '-[Astrid_AppUITests.MonkeyUITests testMonkey]' skipped (1.0 seconds)."
check "exit 0 with no passing test is FAILED" failed 0 "nothing here"
check "a pass is OK" ok 0 \
  "Test Case '-[Astrid_AppUITests.MonkeyUITests testMonkey]' passed (80.0 seconds)."
# ADEV-447 (AITD-296 part B): a Mac run that ends with no window clicked into nothing for most
# of its actions. The summary said windows=0 and the run still said OK.
check "ADEV-447: a pass that ends with no window is FAILED" failed 0 \
  "MONKEY_SUMMARY actions=200 seed=7 slowest=1.20s action=click windows=0
Test Case '-[Astrid_MacUITests.MacMonkeyUITests testMonkeyStressesTheMacAppWithoutCrashingOrHanging]' passed (80.0 seconds)."
check "ADEV-447: a pass that ends with a window is OK" ok 0 \
  "MONKEY_SUMMARY actions=200 seed=7 slowest=1.20s action=click windows=1
Test Case '-[Astrid_MacUITests.MacMonkeyUITests testMonkeyStressesTheMacAppWithoutCrashingOrHanging]' passed (80.0 seconds)."
check "ADEV-447: windows=10 is not windows=0" ok 0 \
  "MONKEY_SUMMARY actions=200 seed=7 slowest=1.20s action=click windows=10
Test Case '-[Astrid_MacUITests.MacMonkeyUITests testMonkey]' passed (80.0 seconds)."

# ADEV-447 (AITD-293): an iOS run whose session mint failed runs OFFLINE, which never touches the
# signed-in paths. It used to end in a plain RESULT: OK that read exactly like a full run.
label() {  # name, expected, target, mode
  local got; got=$(./scripts/monkey-test.sh --ok-label "$3" "$4" 2>&1)
  if [ "$got" = "$2" ]; then echo "  ✓ $1"; else echo "  ✗ $1 — expected \"$2\", got: \"$got\""; FAILS=$((FAILS+1)); fi
}
echo "monkey-test.sh OK label"
label "ADEV-447: an offline iOS run says so" "OK (OFFLINE — signed-in paths not stressed)" ios offline
label "ADEV-447: a signed-in iOS run is plain OK" "OK" ios signed-in
label "ADEV-447: the Mac run is hermetic, plain OK" "OK" mac offline

# ADEV-447 (AITD-295): the weekly Mac half failed for weeks with nothing saying since when.
# `monkey-weekly.sh --record <target> <rc> <dir>` keeps a per-platform last-success timestamp
# and prints the note a failure carries.
echo "monkey-weekly.sh last success"
REC="$TMP/rec"; mkdir -p "$REC"
record() { ./scripts/monkey-weekly.sh --record "$@" 2>&1; }
got=$(record mac 1 "$REC")
if [[ "$got" == "Mac monkey has not run successfully since"*"no successful run recorded"* ]]; then echo "  ✓ ADEV-447: a first failure says no success is on record"
else echo "  ✗ ADEV-447: first failure — got: \"$got\""; FAILS=$((FAILS+1)); fi
got=$(record mac 0 "$REC")
if [ -z "$got" ] && [ -s "$REC/last-success-mac.txt" ]; then echo "  ✓ ADEV-447: a pass records its time and prints nothing"
else echo "  ✗ ADEV-447: pass — got: \"$got\", file: $(cat "$REC/last-success-mac.txt" 2>/dev/null)"; FAILS=$((FAILS+1)); fi
stamp=$(cat "$REC/last-success-mac.txt" 2>/dev/null)
got=$(record mac 3 "$REC")
if [ "$got" = "Mac monkey has not run successfully since $stamp." ]; then echo "  ✓ ADEV-447: a later HARNESS run names the last success"
else echo "  ✗ ADEV-447: later harness — got: \"$got\""; FAILS=$((FAILS+1)); fi
got=$(record ios 1 "$REC")
if [[ "$got" == "iOS monkey has not run successfully since"* ]] && [ "$(cat "$REC/last-success-mac.txt")" = "$stamp" ]; then
  echo "  ✓ ADEV-447: platforms keep separate timestamps"
else echo "  ✗ ADEV-447: per platform — got: \"$got\""; FAILS=$((FAILS+1)); fi

# ADEV-471: the weekly monkey takes the per-machine lock, and waits for it before giving up.
echo "monkey-weekly.sh machine lock"
cat > "$TMP/tsx-held" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOCK_CALLS"
case "$*" in *acquire*--machine*) exit 2 ;; esac
exit 0
STUB
chmod +x "$TMP/tsx-held"
export LOCK_CALLS="$TMP/lock-calls.log"; : > "$LOCK_CALLS"
got=$(FIXALL_TSX="$TMP/tsx-held" MONKEY_LOCK_WAIT_MINUTES=0 ./scripts/monkey-weekly.sh 2>&1 | tail -1)
if [ "$got" = "RESULT: SKIPPED — another unattended run held this machine for 0m" ] \
   && grep -q "acquire --machine --pid [0-9]* --harness monkey" "$LOCK_CALLS"; then
  echo "  ✓ ADEV-471: a held machine skips the week once the wait runs out"
else echo "  ✗ ADEV-471: held machine — got: \"$got\", calls: $(cat "$LOCK_CALLS")"; FAILS=$((FAILS+1)); fi
cat > "$TMP/tsx-broken" <<'STUB'
#!/bin/bash
exit 1
STUB
chmod +x "$TMP/tsx-broken"
got=$(FIXALL_TSX="$TMP/tsx-broken" ./scripts/monkey-weekly.sh 2>&1 | tail -1)
if [ "$got" = "RESULT: FAILED — could not take the machine lock (exit 1)" ]; then
  echo "  ✓ ADEV-471: an unreadable machine lock fails loudly"
else echo "  ✗ ADEV-471: broken lock — got: \"$got\""; FAILS=$((FAILS+1)); fi

# The capture level (AITD-548). At `debug` the stream itself switches on every framework's debug
# logging in the app process; XCTest's per-action accessibility snapshots then emit ~1.5M lines
# in 200 actions and the OS quarantines the app's log, hiding everything after. The sweep reads
# only Error and Fault lines, so `info` loses it nothing.
level() {  # name, expected, env value ("" for unset)
  local got
  if [ -n "$3" ]; then got=$(ASTRID_MONKEY_LOG_LEVEL="$3" ./scripts/monkey-test.sh --capture-level 2>/dev/null)
  else got=$(env -u ASTRID_MONKEY_LOG_LEVEL ./scripts/monkey-test.sh --capture-level 2>/dev/null); fi
  if [ "$got" = "$2" ]; then echo "  ✓ $1"; else echo "  ✗ $1 — expected $2, got: $got"; FAILS=$((FAILS+1)); fi
}
echo "monkey-test.sh capture level"
level "the log is captured at info by default, never debug" info ""
level "debug is there when asked for, for a deliberate deep dive" debug debug
level "an unknown level falls back to info" info verbose

# ADEV-1054: the W52 weekly run filed "the ios app did not survive" when the app never ran.
# Its default simulator, iPhone 17 Pro, had left this Mac's simulator set. The run exited
# FAILED (1) before the test started, and the digest pasted in the previous week's findings.
echo "monkey-test.sh simulator choice"
cat > "$TMP/sims.json" <<'JSON'
{"devices":{
 "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
  {"name":"iPad Air 11-inch (M4)","udid":"IPAD"},
  {"name":"iPhone 17","udid":"PLAIN"},
  {"name":"iPhone 18 Pro","udid":"PRO18"}],
 "com.apple.CoreSimulator.SimRuntime.watchOS-27-0":[
  {"name":"Apple Watch Ultra 3","udid":"WATCH"}]}}
JSON
cat > "$TMP/ipads.json" <<'JSON'
{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"name":"iPad (A16)","udid":"IPAD"}]}}
JSON
pick() {  # name, expected udid ("" for none), json, env NAME ("" for unset)
  local got
  if [ -n "$4" ]; then got=$(ASTRID_MONKEY_SIMULATOR_NAME="$4" ./scripts/monkey-test.sh --pick-simulator "$3" 2>/dev/null)
  else got=$(env -u ASTRID_MONKEY_SIMULATOR_NAME ./scripts/monkey-test.sh --pick-simulator "$3" 2>/dev/null); fi
  if [ "$got" = "$2" ]; then echo "  ✓ $1"; else echo "  ✗ $1 — expected \"$2\", got: \"$got\""; FAILS=$((FAILS+1)); fi
}
pick "ADEV-1054: a named simulator that exists is used" PLAIN "$TMP/sims.json" "iPhone 17"
pick "ADEV-1054: a missing default falls back to an iPhone Pro" PRO18 "$TMP/sims.json" ""
pick "ADEV-1054: a simulator named on purpose is never swapped" "" "$TMP/sims.json" "iPhone 17 Pro Max"
pick "ADEV-1054: iPads only means no simulator" "" "$TMP/ipads.json" ""

# No iPhone simulator at all is the machine, not the app: HARNESS (exit 3), and it leaves no
# findings file behind for the weekly digest to report as this week's.
echo "monkey-test.sh early exit"
mkdir -p "$TMP/bin" "$TMP/out"
cat > "$TMP/bin/xcrun" <<STUB
#!/bin/bash
cat "$TMP/ipads.json"
STUB
chmod +x "$TMP/bin/xcrun"
echo "last week's findings" > "$TMP/out/findings-ios.txt"
got=$(env -u ASTRID_MONKEY_SIMULATOR_NAME -u ASTRID_MONKEY_SIMULATOR_UDID PATH="$TMP/bin:$PATH" \
  ASTRID_HEAVY_STEP=off ASTRID_MONKEY_OUT="$TMP/out" ./scripts/monkey-test.sh ios --actions 1 2>&1)
rc=$?
if [ "$rc" -eq 3 ] && [[ "$(printf "%s\n" "$got" | tail -1)" == "RESULT: HARNESS — no iPhone simulator"* ]]; then
  echo "  ✓ ADEV-1054: no iPhone simulator is HARNESS, not FAILED"
else echo "  ✗ ADEV-1054: no simulator — rc $rc, got: \"$(printf "%s\n" "$got" | tail -1)\""; FAILS=$((FAILS+1)); fi
if [ ! -e "$TMP/out/findings-ios.txt" ]; then echo "  ✓ ADEV-1054: an early exit leaves no stale findings file"
else echo "  ✗ ADEV-1054: last week's findings file is still there"; FAILS=$((FAILS+1)); fi

# ADEV-1390: the W53 weekly run filed the ADEV-1054 false red again, a week after its fix. The job
# ran from the interactive checkout, 497 commits behind main, so it ran the old scripts. It now
# runs in the loop's tree and brings that up to origin/main first, or says how far behind it is.
echo "monkey-weekly.sh runs current code"
if grep -q 'cd "__REPO_PARENT__/astrid-ios-loop"' scripts/launchd/cc.astrid.monkey.weekly.plist.template; then
  echo "  ✓ ADEV-1390: the weekly job runs in the loop's tree"
else echo "  ✗ ADEV-1390: the weekly job does not run in the loop's tree"; FAILS=$((FAILS+1)); fi

fgit() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
stub_monkey() {  # dir, word the stub prints
  printf '#!/bin/bash\necho "MONKEY-%s $1"\necho "RESULT: OK"\n' "$2" > "$1/scripts/monkey-test.sh"
  chmod +x "$1/scripts/monkey-test.sh"
}
SRC="$TMP/src"; mkdir -p "$SRC/scripts"
cp scripts/monkey-weekly.sh "$SRC/scripts/"
echo "build/" > "$SRC/.gitignore"
stub_monkey "$SRC" old
{ fgit -C "$SRC" init -q -b main; fgit -C "$SRC" add -A; fgit -C "$SRC" commit -qm old
  fgit clone -q "$SRC" "$TMP/clean"; fgit clone -q "$SRC" "$TMP/dirty"; } >/dev/null 2>&1
stub_monkey "$SRC" new
fgit -C "$SRC" commit -qam new
echo "someone's edit" >> "$TMP/dirty/.gitignore"
weekly() { env -u MONKEY_TREE_UPDATED FIXALL_TSX=/nonexistent ASTRID_MONKEY_NO_POST=1 "$1/scripts/monkey-weekly.sh" 2>&1; }

got=$(weekly "$TMP/clean")
if [[ "$got" == *"MONKEY-new ios"* && "$got" != *"MONKEY-old"* && "$got" != *"behind origin/main"* ]]; then
  echo "  ✓ ADEV-1390: a clean stale tree is brought up to main before the run"
else echo "  ✗ ADEV-1390: clean stale tree — got: \"$got\""; FAILS=$((FAILS+1)); fi
got=$(weekly "$TMP/dirty")
if [[ "$got" == *"MONKEY-old ios"* ]] && grep -q "1 commit(s) behind origin/main" "$TMP"/dirty/build/monkey/weekly-*.md \
   && grep -q "someone's edit" "$TMP/dirty/.gitignore"; then
  echo "  ✓ ADEV-1390: a dirty tree is left alone and the digest says it is behind"
else echo "  ✗ ADEV-1390: dirty tree — got: \"$got\""; FAILS=$((FAILS+1)); fi

[ "$FAILS" -eq 0 ] && echo "RESULT: OK — monkey verdict" || { echo "RESULT: FAILED — $FAILS monkey verdict case(s)"; exit 1; }
