#!/bin/bash
#
# test-fixall-loop.sh — the regression test for scripts/fixall-loop.sh (Task AITD-422).
#
# What it pins is the TWO-PHASE WAKE. An inbox or lane item wakes exactly one run, which the
# seen-file enforces. If that file is written at the PREFLIGHT, a run that crashes, is
# watchdog-killed or runs out of budget has already muted the item that woke it — "one run per
# item" quietly becomes "one attempt ever". So the preflight must defer the write
# (--no-write-seen, handing its keys back on a KEYS: line) and the run's OUTCOME must record
# them: --mark-seen after a finished run, --mark-seen --failed after one that died.
#
# The loop is run for real against stubs: a fake `tsx` that answers for agent-queue-status.ts
# and the session lock and logs every call, and a fake `claude` whose exit code the test picks.
# Nothing here touches the network, the board, the real working-tree lock, or Xcode Cloud.
#
# What is pinned:
#   - the preflight defers the seen-file write and its keys are read back;
#   - a finished run marks exactly those keys seen, with no strike;
#   - a run that died gives them a strike instead (--failed) and does not mute them outright;
#   - the keys reach the second phase verbatim;
#   - marking happens BEFORE the RESULT: line, which stays last in the output;
#   - a skipped tick (nothing queued) marks nothing — no run was woken, so nothing was answered;
#   - a run whose own last RESULT: line says FAILED is FAILED even when it exits 0 (AITD-440).
set -u
cd "$(dirname "$0")/.."

# predeploy runs inside a scheduled /fixall, whose launcher exports its own run state. Inherited,
# the real run's claims file leaks into the loop under test and the AITD-572 retry check reads
# the wrong claims (AITD-605's gate failed on exactly that). Every case starts from none of it.
# Scrub by prefix, not by a hand-kept list, so a variable the launcher adds later cannot leak
# in either (AITD-614). ASTRID_WEB_DIR is set explicitly below.
for _var in $(compgen -e | grep -E '^(ASTRID_FIXALL_|FIXALL_)'); do unset "$_var"; done
unset _var

SOURCE_LOOP="$PWD/scripts/fixall-loop.sh"
SOURCE_DIR="$PWD/scripts"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/astrid-fixall-test.XXXXXXXX") || exit 1
if [[ "${ASTRID_KEEP_TEST_FIXTURES:-0}" != 1 ]]; then trap 'rm -rf "$TMP"' EXIT; fi
mkdir -p "$TMP/bin" "$TMP/workspace/ios/scripts" "$TMP/workspace/astrid-web"
LOOP="$TMP/workspace/ios/scripts/fixall-loop.sh"
cp "$SOURCE_LOOP" "$LOOP"
cp "${SOURCE_LOOP%/*}/run-fixall-loop.mjs" "${LOOP%/*}/"
# The shim chains runs through this helper (scripts/lib/fixall-chain.mjs).
mkdir -p "${LOOP%/*}/lib"
cp "${SOURCE_LOOP%/*}/lib/fixall-chain.mjs" "${LOOP%/*}/lib/"
cp "${SOURCE_LOOP%/*}/lib/claude-sign-in.sh" "${LOOP%/*}/lib/" 2>/dev/null
SIGN_IN_DIR="$TMP/sign-in"
unset CLAUDE_CODE_OAUTH_TOKEN
chmod +x "$LOOP"
export ASTRID_WEB_DIR="$TMP/workspace/astrid-web"
export CALLS="$TMP/calls.log"

# The fake tsx: answers for every script the loop shells out to, and records the argv of each.
cat > "$TMP/bin/tsx" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
case "$*" in
  *fixall-session.ts*acquire*--machine*) exit "${STUB_MACHINE_EXIT:-0}" ;;
  *fixall-session.ts*)      exit 0 ;;
  *fixall-pause.ts*yield*)
    # 2 = someone is working this Mac, 1 = state unreadable, 0 = go.
    [ "${STUB_YIELD_EXIT:-0}" = "2" ] && echo "claude-code (pid 999) is working /w/web — this tick stands down"
    [ "${STUB_YIELD_EXIT:-0}" = "1" ] && echo "boom"
    exit "${STUB_YIELD_EXIT:-0}" ;;
  *post-list-message.ts*)   exit 0 ;;
  *open-fixall-prs.ts*)
    [ "${STUB_PR_EXIT:-0}" = "3" ] && echo "PR: FAILED AITD-1 fix/aitd-1 — gh: no commits between main and fix/aitd-1"
    exit "${STUB_PR_EXIT:-0}" ;;
  *release-stuck-doing.ts*--claims-file*) exit "${STUB_RELEASE_EXIT:-0}" ;;
  *agent-queue-status.ts*--mark-seen*)
    echo "SEEN: recorded"; exit "${STUB_SEEN_EXIT:-0}" ;;
  *agent-queue-status.ts*)
    echo "${STUB_QUEUE_LINE:-QUEUE: 1 task ready for claude}"
    echo 'KEYS: ["comment:c1","task:t1"]'
    exit "${STUB_QUEUE_EXIT:-0}" ;;
esac
exit 0
STUB
chmod +x "$TMP/bin/tsx"

# The fake claude: never reads the board, exits however the test asks. It records
# its own pid so the caffeinate checks can prove the assertion names THIS process.
cat > "$TMP/bin/claude" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "$$" > "$CLAUDE_PID_FILE"
# STUB_CLAUDE_SLEEP keeps the fake run alive for a moment. A run that exits
# instantly is killed by the loop's own `kill "$CAFFEINATE_PID"` before the
# caffeinate stub is ever scheduled, so the assertion it recorded would be
# missing for a reason that cannot happen with the real binary.
sleep "${STUB_CLAUDE_SLEEP:-0}"
exit "${STUB_CLAUDE_EXIT:-0}"
STUB
chmod +x "$TMP/bin/claude"
export CLAUDE_PID_FILE="$TMP/claude.pid"

# The fake caffeinate: records the assertion the loop asks for and returns at once.
# The real one would hold until the watched pid exits, which is the whole point of
# -w, so a stub is the only way to see the arguments without waiting on the run.
cat > "$TMP/bin/caffeinate" <<'STUB'
#!/bin/bash
echo "caffeinate $*" >> "$CALLS"
STUB
chmod +x "$TMP/bin/caffeinate"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); }
bad()  { FAIL=$((FAIL+1)); echo "✗ $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/    /'; return 0; }

# The loop's output goes to a FILE, never a command substitution: the watchdog it spawns
# outlives the run (killing the subshell orphans its `sleep`), and an orphan holding the read
# end of a pipe would make `$(…)` block for the whole watchdog interval.
invoke_loop() {
  if [ "${TEST_SHIM:-0}" = 1 ]; then
    node "${LOOP%/*}/run-fixall-loop.mjs"
  else
    "$LOOP"
  fi
}

run() {  # run <claude-exit> <queue-exit>   → $OUT (loop output), $CALLS (argv log), $STATUS
  : > "$CALLS"
  : > "$CLAUDE_PID_FILE"
  FIXALL_CAFFEINATE="$TMP/bin/caffeinate" \
  STUB_CLAUDE_SLEEP="${STUB_CLAUDE_SLEEP:-0}" \
  STUB_YIELD_EXIT="${STUB_YIELD_EXIT:-0}" \
  STUB_MACHINE_EXIT="${STUB_MACHINE_EXIT:-0}" \
  FIXALL_SPILL="${FIXALL_SPILL:-1}" \
  STUB_QUEUE_LINE="${STUB_QUEUE_LINE:-}" \
  FIXALL_STALL_STATE="$TMP/stall.state" \
  FIXALL_NODE_STATE="$TMP/node.state" \
  FIXALL_RUN_STATE="$TMP/run-state" \
  FIXALL_FORCE=1 \
  FIXALL_SIGN_IN_DIR="$SIGN_IN_DIR" \
  FIXALL_LOOP_TREE= \
  FIXALL_TSX="$TMP/bin/tsx" \
  FIXALL_PROD_SYNC= \
  FIXALL_CLOSE_BUILT="${TEST_CLOSE_BUILT:-}" \
  FIXALL_PARITY_NIGHTLY="${TEST_PARITY_NIGHTLY:-}" \
  FIXALL_WAKE_UNBLOCKED= \
  FIXALL_WEB_UPDATE="${TEST_WEB_UPDATE:-}" \
  FIXALL_HOUSEKEEPING_STATE="$TMP/housekeeping.state" \
  CLAUDE_BIN="${TEST_CLAUDE_BIN:-$TMP/bin/claude}" \
  FIXALL_MAX_MINUTES="${TEST_MAX_MINUTES:-1}" \
  FIXALL_SOFT_MINUTES="${TEST_SOFT_MINUTES:-}" \
  FIXALL_MAX_USD= \
  FIXALL_FREE_GB="${TEST_FREE_GB:-1000}" \
  STUB_CLAUDE_EXIT="$1" \
  STUB_QUEUE_EXIT="$2" \
  invoke_loop > "$TMP/out.txt" 2>&1
  STATUS=$?
  OUT=$(cat "$TMP/out.txt")
}

# A call to agent-queue-status.ts matching every pattern given, and none of the "!" ones.
called() {  # called <description> <pattern…>
  local desc="$1"; shift
  local line found=0
  while IFS= read -r line; do
    local want all=1
    for want in "$@"; do
      case "$want" in
        '!'*) case "$line" in *"${want#!}"*) all=0 ;; esac ;;
        *)    case "$line" in *"$want"*) ;; *) all=0 ;; esac ;;
      esac
    done
    [ "$all" = 1 ] && found=1
  done < "$CALLS"
  if [ "$found" = 1 ]; then ok; else bad "$desc" "$(cat "$CALLS")"; fi
}

not_called() {  # not_called <pattern> <description>
  if grep -q -- "$1" "$CALLS"; then bad "$2" "$(cat "$CALLS")"; else ok; fi
}

[ -x "$LOOP" ] || { echo "✗ $LOOP is missing or not executable"; exit 1; }

# --- Phase one: the preflight must NOT write the seen-file -------------------------
run 0 0
called "preflight defers the seen-file write (--no-write-seen)" \
       "agent-queue-status.ts" "--no-write-seen" "!--mark-seen"

# --- Phase two, finished run: mark the keys seen -----------------------------------
called "a finished run marks its wake keys seen" \
       "agent-queue-status.ts" "--mark-seen" "--seen-keys" "!--failed"
called "…and passes the preflight's keys through verbatim" \
       "--seen-keys" '["comment:c1","task:t1"]'
if echo "$OUT" | tail -1 | grep -q '^RESULT: OK'; then ok
else bad "RESULT: OK is the last line after a finished run" "$OUT"; fi
if [ "$STATUS" = 0 ]; then ok; else bad "a finished run exits 0 (got $STATUS)" "$OUT"; fi

# --- The run is held awake, for exactly as long as it lives (AITD-488) -------------
STUB_CLAUDE_SLEEP=0.3 run 0 0
called "the run is held awake while it lives" "caffeinate " "-i" "-w"
CAFF_PID=$(grep '^caffeinate ' "$CALLS" | head -1 | sed -n 's/.*-w \([0-9][0-9]*\).*/\1/p')
RUN_PID=$(cat "$CLAUDE_PID_FILE" 2>/dev/null)
if [ -n "$CAFF_PID" ] && [ "$CAFF_PID" = "$RUN_PID" ]; then ok
else bad "caffeinate names the run's OWN pid — as a wrapper it would take the kill the watchdog means for the run" \
         "caffeinate -w '$CAFF_PID', run pid '$RUN_PID'"; fi
if grep '^caffeinate ' "$CALLS" | grep -q -- ' -d'; then
  bad "no -d: the display may sleep, nobody is watching" "$(grep '^caffeinate ' "$CALLS")"
else ok; fi

# --- An idle Mac takes the web board's work (ADEV-469) -----------------------------
# The preflight asks for the iOS board first and the web board as spill, with this Mac's
# capabilities (web ADEV-481); the server decides when web work is offered.
called "ADEV-469: the preflight names the web board as spill, with this Mac's capabilities" \
       "agent-queue-status.ts" "--list aa41c1a3" "--spill-list a623f322-4c3c-49b5-8a94-d2d9f00c82ba" \
       "--capabilities xcode,node,cargo" "--no-write-seen"
called "ADEV-469: a spilled web task's lease is renewed on the web board too" \
       "heartbeat-held-claims.ts" "--list a623f322-4c3c-49b5-8a94-d2d9f00c82ba" "--until-pid"

cat > "$TMP/bin/claude-env" <<'STUB'
#!/bin/bash
echo "claude SPILL=${ASTRID_FIXALL_SPILL_LIST_IDS:-none} CAPS=${ASTRID_FIXALL_CAPABILITIES:-none}" >> "$CALLS"
exit 0
STUB
chmod +x "$TMP/bin/claude-env"

# iOS empty, a web task offered: the tick runs a session, which asks the same question, and the
# log names the board the work came from.
STUB_QUEUE_LINE="QUEUE: 1 task ready (1 from spill board a623f322-4c3c-49b5-8a94-d2d9f00c82ba: ADEV-900)" \
  TEST_CLAUDE_BIN="$TMP/bin/claude-env" run 0 0
if grep -q "^claude SPILL=a623f322-4c3c-49b5-8a94-d2d9f00c82ba CAPS=xcode,node,cargo" "$CALLS"; then ok
else bad "ADEV-469: offered web work starts a session that asks with the same spill boards" "$(cat "$CALLS")"; fi
if echo "$OUT" | grep -q "from spill board a623f322"; then ok
else bad "ADEV-469: the run's log names the board the task came from" "$OUT"; fi

# Nothing on either board: still a quiet skip that costs no session.
STUB_QUEUE_LINE="QUEUE: nothing for claude" TEST_CLAUDE_BIN="$TMP/bin/claude-env" run 0 3
not_called "^claude " "ADEV-469: nothing on either board starts no session"

# FIXALL_SPILL=0 keeps the loop on the iOS board alone.
FIXALL_SPILL=0 TEST_CLAUDE_BIN="$TMP/bin/claude-env" run 0 0
not_called "--spill-list" "ADEV-469: FIXALL_SPILL=0 asks for the iOS board only"
if grep -q "^claude SPILL=none" "$CALLS"; then ok
else bad "ADEV-469: …and the session is not told to spill" "$(cat "$CALLS")"; fi
run 0 0
called "ADEV-489: the session may edit in the web worktrees folder, made before it starts" \
       "claude -p" "--add-dir" "/astrid-web-worktrees"

# --- A soft deadline before the watchdog (ADEV-855) ----------------------------------
# On 2026-12-10 the 120m watchdog killed a run partway through its own predeploy. The run is
# told its clock, so past the soft deadline it takes no new work and finishes the gate it is in.
cat > "$TMP/bin/claude-clock" <<'STUB'
#!/bin/bash
echo "claude CLOCK ${ASTRID_FIXALL_STARTED_AT:-none} ${ASTRID_FIXALL_SOFT_DEADLINE:-none} ${ASTRID_FIXALL_HARD_DEADLINE:-none}" >> "$CALLS"
exit 0
STUB
chmod +x "$TMP/bin/claude-clock"
clock_line() { grep '^claude CLOCK ' "$CALLS" | head -1; }
TEST_CLAUDE_BIN="$TMP/bin/claude-clock" run 0 0   # FIXALL_MAX_MINUTES=1 in run()
read -r _ _ C_START C_SOFT C_HARD <<< "$(clock_line)"
if [[ "${C_START:-}" =~ ^[0-9]+$ && "${C_SOFT:-}" =~ ^[0-9]+$ && "${C_HARD:-}" =~ ^[0-9]+$ ]] \
   && [ $((C_HARD - C_START)) = 60 ] && [ "$C_SOFT" -gt "$C_START" ] && [ "$C_SOFT" -lt "$C_HARD" ]; then ok
else bad "ADEV-855: the run is told its start, a soft deadline before the watchdog, and the watchdog" "$(clock_line)"; fi
TEST_CLAUDE_BIN="$TMP/bin/claude-clock" TEST_MAX_MINUTES=120 run 0 0
read -r _ _ C_START C_SOFT C_HARD <<< "$(clock_line)"
if [ $((${C_SOFT:-0} - ${C_START:-0})) = 5400 ] && [ $((${C_HARD:-0} - ${C_START:-0})) = 7200 ]; then ok
else bad "ADEV-855: by default the soft deadline is 90m and the watchdog 120m" "$(clock_line)"; fi
TEST_CLAUDE_BIN="$TMP/bin/claude-clock" TEST_MAX_MINUTES=120 TEST_SOFT_MINUTES=30 run 0 0
read -r _ _ C_START C_SOFT C_HARD <<< "$(clock_line)"
if [ $((${C_SOFT:-0} - ${C_START:-0})) = 1800 ]; then ok
else bad "ADEV-855: FIXALL_SOFT_MINUTES sets the soft deadline" "$(clock_line)"; fi

CLOCK="$PWD/scripts/fixall-clock.sh"
NOW=$(date +%s)
C_OUT=$(ASTRID_FIXALL_STARTED_AT=$((NOW - 600)) ASTRID_FIXALL_SOFT_DEADLINE=$((NOW + 4800)) \
        ASTRID_FIXALL_HARD_DEADLINE=$((NOW + 6600)) "$CLOCK" 2>&1); C_STATUS=$?
if [ "$C_STATUS" = 0 ] && [[ "$C_OUT" == "CLOCK: "*"80m to the soft deadline"*"110m to the watchdog"* ]]; then ok
else bad "ADEV-855: before the soft deadline the clock says how long is left and exits 0 (got $C_STATUS)" "$C_OUT"; fi
C_OUT=$(ASTRID_FIXALL_STARTED_AT=$((NOW - 5700)) ASTRID_FIXALL_SOFT_DEADLINE=$((NOW - 300)) \
        ASTRID_FIXALL_HARD_DEADLINE=$((NOW + 1500)) "$CLOCK" 2>&1); C_STATUS=$?
if [ "$C_STATUS" = 3 ] && [[ "$C_OUT" == "CLOCK: past the soft deadline"*"take no new work"*"25m to the watchdog"* ]]; then ok
else bad "ADEV-855: past the soft deadline the clock says to take no new work and exits 3 (got $C_STATUS)" "$C_OUT"; fi
C_OUT=$("$CLOCK" 2>&1); C_STATUS=$?
if [ "$C_STATUS" = 0 ] && [[ "$C_OUT" == "CLOCK: no deadline"* ]]; then ok
else bad "ADEV-855: outside a scheduled run the clock has no deadline and exits 0 (got $C_STATUS)" "$C_OUT"; fi

# --- One unattended run per machine (ADEV-471) --------------------------------------
called "ADEV-471: the loop takes the machine lock" "fixall-session.ts" "acquire" "--machine"
MACHINE_LINE=$(grep -n "fixall-session.ts acquire --machine" "$CALLS" | head -1 | cut -d: -f1)
TREE_LINE=$(grep -n "fixall-session.ts acquire --pid" "$CALLS" | head -1 | cut -d: -f1)
FIRST_QUEUE_LINE=$(grep -n "agent-queue-status.ts" "$CALLS" | head -1 | cut -d: -f1)
if [ -n "$MACHINE_LINE" ] && [ -n "$TREE_LINE" ] && [ -n "$FIRST_QUEUE_LINE" ] \
   && [ "$MACHINE_LINE" -lt "$TREE_LINE" ] && [ "$MACHINE_LINE" -lt "$FIRST_QUEUE_LINE" ]; then ok
else bad "ADEV-471: the machine lock is taken before the tree lock and before any queue read" "$(cat "$CALLS")"; fi
called "ADEV-471: …and released when the run ends" "fixall-session.ts" "release" "--machine"

# A second unattended tick on this Mac, from another checkout, finds the machine held (exit 2).
STUB_MACHINE_EXIT=2 run 0 0
if echo "$OUT" | tail -1 | grep -q '^RESULT: SKIPPED — another unattended run holds this machine'; then ok
else bad "ADEV-471: a tick that finds the machine held skips quietly" "$OUT"; fi
not_called "agent-queue-status.ts" "ADEV-471: a skipped tick reads no queue"
not_called "fixall-session.ts acquire --pid" "ADEV-471: …and takes no tree lock"
not_called "^claude " "ADEV-471: …and starts no session"
STUB_MACHINE_EXIT=1 run 0 0
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED — could not take the machine lock'; then ok
else bad "ADEV-471: an unreadable machine lock fails loudly" "$OUT"; fi
run 0 0

# --- Stand down while someone is working this Mac (AITD-489) -----------------------
called "the loop asks whether to stand down, about OTHER sessions not itself" \
       "fixall-pause.ts" "yield" "--self-pid"
called "the loop takes its lock as --scheduled, so the two loops cannot pause each other" \
       "fixall-session.ts" "acquire" "--scheduled"

STUB_YIELD_EXIT=2 run 0 0
if echo "$OUT" | tail -1 | grep -q '^RESULT: SKIPPED'; then ok
else bad "a tick stands down while someone is working" "$OUT"; fi
if echo "$OUT" | grep -q "is working /w/web"; then ok
else bad "…and repeats the reason, so the log says who and where" "$OUT"; fi
not_called "^claude " "a paused tick must not start a session"

# Unreadable must RUN, not stall: until astrid-web lands the script it is absent,
# and a loop that stops for a missing file would be the worse outage.
STUB_YIELD_EXIT=1 run 0 0
if echo "$OUT" | grep -q "could not read the pause state"; then ok
else bad "an unreadable pause state is reported" "$OUT"; fi
called "…and the run still happens" "claude -p"

# --- Phase two, run that died: a strike, not a mute --------------------------------
run 3 0
called "a run that died gives its wake keys a strike (--failed)" \
       "agent-queue-status.ts" "--mark-seen" "--failed" "--seen-keys"
called "…with the same keys" "--seen-keys" '["comment:c1","task:t1"]'
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED'; then ok; else bad "a dead run still ends on RESULT: FAILED, last" "$OUT"; fi

# A watchdog kill is the case this exists for: 128+signal, not a clean non-zero exit.
run 143 0
called "a watchdog-killed run gives a strike too, it does not mute" \
       "agent-queue-status.ts" "--mark-seen" "--failed"

# --- A quiet tick answers nothing, so it marks nothing -----------------------------
run 0 3
not_called "--mark-seen" "a skipped tick must not mark anything seen"
not_called "^claude " "a skipped tick must not start a session"
if echo "$OUT" | tail -1 | grep -q '^RESULT: SKIPPED'; then ok; else bad "a quiet tick ends on RESULT: SKIPPED" "$OUT"; fi

# --- The stall alert, and the run that causes one (AITD-426) ------------------------
#
# The tree guards are RIGHT to refuse once. On 2026-09-22 they refused 25 times across 12
# hours with the queue non-empty the whole time, and said so only in a log nobody reads
# unless they already suspect a problem — Jon found out by asking. The skip is not the
# defect; the silence is.
#
# These need the guards to actually run, which FIXALL_FORCE=1 turns off, and they need a
# tree whose cleanliness the test controls rather than whatever this checkout happens to
# be mid-run. So the loop runs in a throwaway git repo: REPO comes from $0, so a copy of
# the script at $SANDBOX/repo/scripts/ makes $SANDBOX/repo the tree it guards and
# $SANDBOX/astrid-web the sibling it shells out to.
SANDBOX="$TMP/sandbox"
mkdir -p "$SANDBOX/repo/scripts" "$SANDBOX/astrid-web"
cp "$LOOP" "$SANDBOX/repo/scripts/fixall-loop.sh"
chmod +x "$SANDBOX/repo/scripts/fixall-loop.sh"
(
  cd "$SANDBOX/repo"
  git init -q -b main .
  git config user.email t@example.com
  git config user.name  Test
  # The copied loop is COMMITTED so fixture cleanup can refuse unexpected changes.
  git add -A
  git commit -q -m init
  # A bare origin, so the loop's end-of-run push has somewhere real to go.
  git init -q --bare -b main "$SANDBOX/origin.git"
  git remote add origin "$SANDBOX/origin.git"
  git push -q -u origin main
) >/dev/null 2>&1
sgit() { git -C "$SANDBOX/repo" "$@"; }

# A claude that does what the 17:30 run did: edits a file, then ends its turn anyway.
cat > "$TMP/bin/claude-leaves-mess" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "half-finished" > leftover.txt
exit 0
STUB
chmod +x "$TMP/bin/claude-leaves-mess"

STALL_STATE="$TMP/stall.state"

run_sandbox() {  # run_sandbox [claude-bin]  → $OUT, $STATUS, $CALLS
  : > "$CALLS"
  # AITD-614: every commit the loop makes carries the SAME timestamp. Commit dates have
  # one-second resolution, so two WIP saves in one second were already a tie at random; pinning
  # the clock makes that the only case, and no check may lean on commit-time order to tell them
  # apart.
  GIT_COMMITTER_DATE="2026-11-11T00:00:00Z" GIT_AUTHOR_DATE="2026-11-11T00:00:00Z" \
  FIXALL_TSX="$TMP/bin/tsx" \
  FIXALL_PROD_SYNC= \
  FIXALL_CLOSE_BUILT= \
  FIXALL_PARITY_NIGHTLY="${TEST_PARITY_NIGHTLY:-}" \
  FIXALL_WAKE_UNBLOCKED= \
  FIXALL_WEB_UPDATE= \
  FIXALL_HOUSEKEEPING_STATE="$TMP/sandbox-housekeeping.state" \
  CLAUDE_BIN="${1:-$TMP/bin/claude}" \
  FIXALL_MAX_MINUTES=1 \
  FIXALL_MAX_USD= \
  FIXALL_FREE_GB="${TEST_FREE_GB:-1000}" \
  FIXALL_STALL_STATE="$STALL_STATE" \
  FIXALL_NODE_STATE="$TMP/sandbox-node.state" \
  FIXALL_RUN_STATE="$TMP/sandbox-run-state" \
  FIXALL_STALL_ALERT_AFTER=3 \
  FIXALL_LOOP_TREE="${TEST_LOOP_TREE:-}" \
  STUB_CLAUDE_EXIT=0 \
  STUB_QUEUE_EXIT=0 \
  "$SANDBOX/repo/scripts/fixall-loop.sh" > "$TMP/out.txt" 2>&1
  STATUS=$?
  OUT=$(cat "$TMP/out.txt")
}

dirty_sandbox() { echo "uncommitted" > "$SANDBOX/repo/work-in-progress.txt"; }
clean_sandbox() {
  rm -f -- "$SANDBOX/repo/work-in-progress.txt"
  if [ -n "$(sgit status --porcelain)" ]; then
    bad "fixture has unexpected changes; refusing to discard them" "$(sgit status --short)"
    exit 1
  fi
}

# Fixture cleanup must never discard files other than the one the test dirtied (AITD-447).
echo "keep" > "$SANDBOX/repo/should-not-be-discarded.txt"
if (clean_sandbox >/dev/null 2>&1); then bad "fixture cleanup must refuse unexpected files"; else ok; fi
if [ -f "$SANDBOX/repo/should-not-be-discarded.txt" ]; then ok
else bad "fixture cleanup must preserve unexpected files"; fi
rm -f -- "$SANDBOX/repo/should-not-be-discarded.txt"

# `called` matches within ONE logged line, which the run summaries are. A stall alert is
# markdown with headings and a fenced block, so its words land on different lines of the
# log — this reads the whole file instead.
posted() {  # posted <description> <pattern…>
  local desc="$1"; shift
  grep -q "post-list-message.ts" "$CALLS" || { bad "$desc (nothing was posted)" "$(cat "$CALLS")"; return 0; }
  local want
  for want in "$@"; do
    grep -qF -- "$want" "$CALLS" || { bad "$desc (no \"$want\" in the message)" "$(cat "$CALLS")"; return 0; }
  done
  ok
}

# One skip is the healthy outcome and must stay silent — at two ticks an hour, a per-tick
# alert is just a different way of being ignored.
rm -f "$STALL_STATE"
dirty_sandbox
run_sandbox
not_called "post-list-message.ts" "the first dirty-tree skip stays quiet"
if echo "$OUT" | tail -1 | grep -q '^RESULT: SKIPPED'; then ok
else bad "a dirty tree still ends on RESULT: SKIPPED" "$OUT"; fi

# The second is still within tolerance…
run_sandbox
not_called "post-list-message.ts" "the second consecutive skip is still quiet"

# …the third is the stall, and it says so once, naming what is in the way.
run_sandbox
posted "the third consecutive skip posts to the list chat"
posted "…and names the branch it is stuck on" "On branch \`main\`"
posted "…and names the file holding it up" "work-in-progress.txt"
posted "…and says whether work is piling up behind it" "QUEUE:"

# Once per stall, not once per tick.
run_sandbox
not_called "post-list-message.ts" "a fourth skip does not post again — once per stall"

# Getting past the guards resets the counter, so the NEXT stall is heard too.
clean_sandbox
run_sandbox
not_called "post-list-message.ts" "a tick that gets past the guards posts nothing itself"
dirty_sandbox
run_sandbox
not_called "post-list-message.ts" "…and the count starts again from one after it"

# Standing down for someone working this Mac is a skip like any other (AITD-489): a
# pause nobody lifts must announce itself, not skip every tick in silence.
rm -f "$STALL_STATE"
clean_sandbox
STUB_YIELD_EXIT=2 run_sandbox
not_called "post-list-message.ts" "the first stood-down tick stays quiet"
STUB_YIELD_EXIT=2 run_sandbox
STUB_YIELD_EXIT=2 run_sandbox
posted "the third stood-down tick in a row posts to the list chat (AITD-489)" "is working /w/web"
STUB_YIELD_EXIT=2 run_sandbox
not_called "post-list-message.ts" "…once per stand-down, not once per tick"
run_sandbox
STUB_YIELD_EXIT=2 run_sandbox
not_called "post-list-message.ts" "a tick that runs in between starts the count again"

# The wrong-branch guard is the same failure class and gets the same treatment.
rm -f "$STALL_STATE"
clean_sandbox
( cd "$SANDBOX/repo" && git checkout -q -b some-fix )
run_sandbox; run_sandbox; run_sandbox
posted "three ticks stuck off main also post once" "HEAD is on some-fix, not main"
( cd "$SANDBOX/repo" && git checkout -q main )

# --- The other half: a run that leaves the tree dirty is a FAILED run ---------------
# `claude -p` exiting 0 is not enough. The 17:30 run exited 0 with four modified files
# still uncommitted, so the loop recorded OK and nothing downstream treated it as a
# failure — the wake keys were marked seen rather than struck, and the stall was left to
# be inferred from the next tick's skip.
rm -f "$STALL_STATE"
clean_sandbox
run_sandbox "$TMP/bin/claude-leaves-mess"
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED'; then ok
else bad "a run that leaves the tree dirty must not report OK" "$OUT"; fi
called "…and its wake keys get a strike, not a mute" \
       "agent-queue-status.ts" "--mark-seen" "--failed"
posted "…and it says so on the board, since the run cannot report for itself" \
       "left work uncommitted" "leftover.txt"

# --- …and the tree is PUT BACK, so the next tick is not wedged on it -----------------
# astrid-web 2026-09-27: reporting the mess was not enough — every later tick skipped on
# it until a human came. The work is saved as a WIP commit (never on main) and HEAD
# returns to main.
if [ "$(sgit rev-parse --abbrev-ref HEAD)" = "main" ] && [ -z "$(sgit status --porcelain)" ]; then ok
else bad "a dirty run is put back on a clean main" "$(sgit status)"; fi
if [ "$(sgit log -1 --format=%s main)" = "init" ]; then ok
else bad "…without committing anything to main" "$(sgit log --oneline -3 main)"; fi
WIP=$(sgit branch -r --list 'origin/wip/fixall-ios-*' | tr -d ' ' | head -1)
if [ -n "$WIP" ] && sgit show "$WIP:leftover.txt" >/dev/null 2>&1 \
   && sgit log -1 --format=%s "$WIP" | grep -q "UNFINISHED, UNVERIFIED"; then ok
else bad "…the leftover work is pushed as a WIP commit on a wip/ branch" "$(sgit branch -a)"; fi
posted "…and the board is told where it went" "saved as an unverified WIP commit"
# AITD-572: the release comment finds a task's work by the task id in branch names, and a
# wip/fixall-ios-* branch has none — so it named an old merged branch instead. The loop
# knows exactly where it saved the work, so it says so.
called "AITD-572: the release names the WIP branch the loop just saved" \
       "release-stuck-doing.ts" "--claims-file" "--saved-branch ${WIP#origin/}"
clean_sandbox

# A run the watchdog kills mid-task, on its task branch: the work lands on THAT branch.
cat > "$TMP/bin/claude-killed-mid-task" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
git checkout -q -b fix/aitd-9-half-done
echo "half" > half.txt
exit 143
STUB
chmod +x "$TMP/bin/claude-killed-mid-task"
rm -f "$STALL_STATE"
run_sandbox "$TMP/bin/claude-killed-mid-task"
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED — killed'; then ok
else bad "a killed run still reports FAILED" "$OUT"; fi
if [ "$(sgit rev-parse --abbrev-ref HEAD)" = "main" ] && [ -z "$(sgit status --porcelain)" ] \
   && sgit show origin/fix/aitd-9-half-done:half.txt >/dev/null 2>&1 \
   && sgit log -1 --format=%s origin/fix/aitd-9-half-done | grep -q "UNFINISHED"; then ok
else bad "a killed run's work is saved on its task branch, pushed, and HEAD is back on main" "$OUT
$(sgit branch -a)"; fi
posted "…and the board hears where its work went" "saved on \`fix/aitd-9-half-done\`"
called "AITD-572: a killed run's release names the task branch holding its work" \
       "release-stuck-doing.ts" "--saved-branch fix/aitd-9-half-done"

# AITD-572: recovery runs in a LATER process, so the saved branch is journaled. Here the
# work is saved but the release fails; the next tick's retry must still name the branch.
rm -f "$STALL_STATE"
# The branch this run saved is the one it ADDED. "Newest by commit date" picked the earlier
# case's WIP whenever both saves fell in the same second, failing at random (AITD-614).
WIP_BEFORE=$(sgit branch -r --list 'origin/wip/fixall-ios-*' | tr -d ' ' | sort)
STUB_RELEASE_EXIT=1 run_sandbox "$TMP/bin/claude-leaves-mess"
JOURNALED_WIP=$(comm -13 <(echo "$WIP_BEFORE") \
  <(sgit branch -r --list 'origin/wip/fixall-ios-*' | tr -d ' ' | sort))
if [ -n "$JOURNALED_WIP" ] && [ "$(echo "$JOURNALED_WIP" | wc -l | tr -d ' ')" = 1 ]; then ok
else bad "AITD-614 fixture: the journaled run saves exactly one new WIP branch" "$JOURNALED_WIP"; fi
if [ "$STATUS" != 0 ] && [ -d "$TMP/sandbox-run-state/active" ]; then ok
else bad "AITD-572 fixture: a failed release leaves the run pending" "$OUT"; fi
run_sandbox
called "AITD-572: the retried release still names the saved branch" \
       "release-stuck-doing.ts" "--claims-file" "--saved-branch ${JOURNALED_WIP#origin/}"
if [ ! -d "$TMP/sandbox-run-state/active" ]; then ok
else bad "AITD-572: the recovered run clears its journal, saved branch included" "$(ls "$TMP/sandbox-run-state/active")"; fi

# A run that committed its work but ended on its task branch: push it, go back to main.
cat > "$TMP/bin/claude-leaves-branch" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
git checkout -q -b fix/aitd-10-done
echo "done" > done.txt
git add done.txt && git commit -q -m "fix: done"
exit 0
STUB
chmod +x "$TMP/bin/claude-leaves-branch"
run_sandbox "$TMP/bin/claude-leaves-branch"
if echo "$OUT" | tail -1 | grep -q '^RESULT: OK' && [ "$(sgit rev-parse --abbrev-ref HEAD)" = "main" ] \
   && sgit rev-parse -q --verify origin/fix/aitd-10-done >/dev/null; then ok
else bad "a clean task branch is pushed and the loop returns to main" "$OUT"; fi

# --- Five-minute ticks keep the housekeeping at its old pace (2026-12-20) ---------------
# The build closer reads App Store Connect; it ran twice an hour and that was enough. With a
# tick every five minutes it runs when 25 minutes have passed since it last did, not every tick.
cat > "$TMP/bin/closer" <<'STUB'
#!/bin/bash
echo "closer ran" >> "$CALLS"
STUB
chmod +x "$TMP/bin/closer"
rm -f "$TMP/housekeeping.state"
TEST_CLOSE_BUILT="$TMP/bin/closer" run 0 0
if grep -q "closer ran" "$CALLS"; then ok
else bad "housekeeping runs on the first tick" "$(cat "$CALLS")"; fi
TEST_CLOSE_BUILT="$TMP/bin/closer" run 0 0
if ! grep -q "closer ran" "$CALLS"; then ok
else bad "housekeeping does not run again five minutes later" "$(cat "$CALLS")"; fi
echo $(( $(date +%s) - 26 * 60 )) > "$TMP/housekeeping.state"
TEST_CLOSE_BUILT="$TMP/bin/closer" run 0 0
if grep -q "closer ran" "$CALLS"; then ok
else bad "housekeeping runs again once 25 minutes have passed" "$(cat "$CALLS")"; fi
rm -f "$TMP/housekeeping.state"

# --- The nightly parity check runs inside the tick (ADEV-1018) ---------------------------
# It needs the machine lock (it drives the simulators and the screen) and a clean, current tree,
# and must run on a night when nothing is queued. Its own script decides whether it is due.
cat > "$TMP/bin/parity" <<'STUB'
#!/bin/bash
echo "parity ran $*" >> "$CALLS"
exit 1
STUB
chmod +x "$TMP/bin/parity"
TEST_PARITY_NIGHTLY="$TMP/bin/parity --if-due" run_sandbox
LOCKED=$(grep -n "acquire --machine" "$CALLS" | head -1 | cut -d: -f1)
RAN=$(grep -n "^parity ran --if-due" "$CALLS" | head -1 | cut -d: -f1)
ASKED=$(grep -n "agent-queue-status.ts" "$CALLS" | head -1 | cut -d: -f1)
if [ -n "$RAN" ] && [ "${LOCKED:-999}" -lt "$RAN" ] && [ "$RAN" -lt "${ASKED:-0}" ]; then ok
else bad "ADEV-1018: the nightly parity check runs under the machine lock, before the queue is read" "$(cat "$CALLS")"; fi
if echo "$OUT" | tail -1 | grep -q '^RESULT: OK' && grep -q "^claude " "$CALLS"; then ok
else bad "ADEV-1018: a failed parity check does not stop the run" "$OUT"; fi
dirty_sandbox
TEST_PARITY_NIGHTLY="$TMP/bin/parity --if-due" run_sandbox
not_called "^parity ran" "ADEV-1018: no parity check in a tree with someone's work in it"
clean_sandbox
STUB_YIELD_EXIT=2 TEST_PARITY_NIGHTLY="$TMP/bin/parity --if-due" run_sandbox
not_called "^parity ran" "ADEV-1018: no parity check while someone is working this Mac"
rm -f "$STALL_STATE"

# A batch per scheduled run (2026-12-20): the cap reaches the session, three by default.
cat > "$TMP/bin/claude-env" <<'STUB'
#!/bin/bash
echo "claude MAX_TASKS=$ASTRID_FIXALL_MAX_TASKS" >> "$CALLS"
exit 0
STUB
chmod +x "$TMP/bin/claude-env"
run_sandbox "$TMP/bin/claude-env"
if grep -q "claude MAX_TASKS=3" "$CALLS"; then ok
else bad "the session is told to take up to three tasks (ASTRID_FIXALL_MAX_TASKS=3)" "$(cat "$CALLS")"; fi
# …and fewer when the disk cannot hold three builds (15 GB each); never fewer than one.
TEST_FREE_GB=35 run_sandbox "$TMP/bin/claude-env"
if grep -q "claude MAX_TASKS=2" "$CALLS"; then ok
else bad "35 GB free holds two tasks" "$(cat "$CALLS")$OUT"; fi
TEST_FREE_GB=4 run_sandbox "$TMP/bin/claude-env"
if grep -q "claude MAX_TASKS=1" "$CALLS"; then ok
else bad "a nearly full disk still runs one task" "$(cat "$CALLS")$OUT"; fi
not_called "--saved-branch" "AITD-572: a run that saved nothing names no branch"
clean_sandbox

# --- A run that SAYS it failed is a failed run, whatever it exits (AITD-440) ---------
# 2026-09-27 08:30: the `astrid` MCP server timed out while the session was starting. The
# session reported "RESULT: FAILED — … never read the queue", but `claude -p` exited 0, so
# the loop wrote RESULT: OK under it, marked the wake keys seen, and told the board nothing.
# The run's own verdict is the better witness than its exit code.
cat > "$TMP/bin/claude-reports-failed" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "Tried to start."
echo "RESULT: FAILED — the astrid MCP server timed out after 30 seconds"
exit 0
STUB
chmod +x "$TMP/bin/claude-reports-failed"

rm -f "$STALL_STATE"
clean_sandbox
run_sandbox "$TMP/bin/claude-reports-failed"
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED'; then ok
else bad "a run whose own RESULT: line says FAILED must not be logged OK" "$OUT"; fi
if [ "$STATUS" != 0 ]; then ok; else bad "…and the loop exits non-zero" "$OUT"; fi
called "…and its wake keys get a strike, not a mute" \
       "agent-queue-status.ts" "--mark-seen" "--failed"
posted "…and the board hears the run's own reason" "MCP server timed out"
if echo "$OUT" | grep -q '^RESULT: FAILED — the astrid MCP'; then ok
else bad "…and the run's own output still reaches the log" "$OUT"; fi

# Only the LAST RESULT: line counts: a run that quotes an old failure and then finishes
# is a finished run.
cat > "$TMP/bin/claude-recovers" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "RESULT: FAILED — first attempt"
echo "RESULT: OK — 1 task"
exit 0
STUB
chmod +x "$TMP/bin/claude-recovers"
run_sandbox "$TMP/bin/claude-recovers"
if echo "$OUT" | tail -1 | grep -q '^RESULT: OK'; then ok
else bad "a run whose LAST RESULT: line is OK is still OK" "$OUT"; fi
clean_sandbox

# --- The loop runs what is MERGED, not what someone last pulled (2026-09-27) ---------
# A merged loop fix sat unused here until a human pulled it. Each tick that passes the
# guards fast-forwards main; if the loop script itself changed, it restarts on the new one.
UPSTREAM="$TMP/upstream"
git clone -q "$SANDBOX/origin.git" "$UPSTREAM" 2>/dev/null
git -C "$UPSTREAM" config user.email t@example.com; git -C "$UPSTREAM" config user.name Test
push_upstream() {  # push_upstream <file> <line>
  echo "$2" >> "$UPSTREAM/$1"
  git -C "$UPSTREAM" pull -q --ff-only origin main 2>/dev/null
  git -C "$UPSTREAM" add -A && git -C "$UPSTREAM" commit -q -m "upstream: $1" && git -C "$UPSTREAM" push -q origin main 2>/dev/null
}
sgit fetch -q origin 2>/dev/null
push_upstream NOTES.md "merged elsewhere"
run_sandbox
if [ "$(sgit rev-parse HEAD)" = "$(git -C "$UPSTREAM" rev-parse HEAD)" ] && echo "$OUT" | grep -q "updated main"; then ok
else bad "a tick fast-forwards main to origin/main" "$OUT"; fi
if echo "$OUT" | grep -q "restarting"; then bad "…and does not restart when the loop itself did not change" "$OUT"; else ok; fi

push_upstream scripts/fixall-loop.sh "# a change to the loop itself"
run_sandbox
if echo "$OUT" | grep -q "restarting on the new version" \
   && [ "$(grep -c "restarting on the new version" "$TMP/out.txt")" = 1 ] \
   && echo "$OUT" | tail -1 | grep -q '^RESULT: OK'; then ok
else bad "a changed loop restarts itself once, on the new version, and finishes" "$OUT"; fi
if tail -1 "$SANDBOX/repo/scripts/fixall-loop.sh" | grep -q "a change to the loop itself"; then ok
else bad "…and the checkout now holds the new loop" "$(tail -2 "$SANDBOX/repo/scripts/fixall-loop.sh")"; fi
clean_sandbox

# --- ADEV-681: the loop works in its own worktree, so an interactive branch cannot stall it ----
# 2026-12-06 21:30 → 12-07 05:00: an interactive session ended on adev-604-deciding-names with
# uncommitted Info.plist edits, and 16 ticks skipped on "HEAD is on …, not main" with three
# tasks Ready. The loop now runs from a sibling worktree on its own branch, made from
# origin/main, and never touches the interactive checkout.
cat > "$TMP/bin/claude-cwd" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "claude-cwd $PWD main=$ASTRID_FIXALL_MAIN_BRANCH" >> "$CALLS"
exit 0
STUB
chmod +x "$TMP/bin/claude-cwd"
LOOP_TREE="$SANDBOX/astrid-ios-loop"
sgit checkout -q -b adev-604-deciding-names
dirty_sandbox
TEST_LOOP_TREE="$LOOP_TREE" run_sandbox "$TMP/bin/claude-cwd"
LOOP_TREE_REAL="$(cd "$SANDBOX" && pwd -P)/astrid-ios-loop"
if grep -qxF "claude-cwd $LOOP_TREE_REAL main=fixall-loop" "$CALLS" || grep -qxF "claude-cwd $LOOP_TREE main=fixall-loop" "$CALLS"; then ok
else bad "ADEV-681: an interactive checkout on a branch with edits does not stop the run, which works in the loop tree" "$OUT
$(cat "$CALLS")"; fi
if echo "$OUT" | tail -1 | grep -q '^RESULT: OK'; then ok
else bad "ADEV-681: …and the tick finishes OK" "$OUT"; fi
if [ "$(sgit branch --show-current)" = adev-604-deciding-names ] && [ -f "$SANDBOX/repo/work-in-progress.txt" ] \
   && ! sgit log --oneline -1 | grep -q "wip:"; then ok
else bad "ADEV-681: …and leaves the interactive checkout's branch and edits alone" "$(sgit status --short; sgit log --oneline -2)"; fi
if [ "$(git -C "$LOOP_TREE" branch --show-current 2>/dev/null)" = fixall-loop ] \
   && [ "$(git -C "$LOOP_TREE" rev-parse HEAD 2>/dev/null)" = "$(sgit rev-parse origin/main)" ]; then ok
else bad "ADEV-681: the loop tree is on fixall-loop at origin/main" "$(git -C "$LOOP_TREE" status 2>&1 | head -3)"; fi
# A second tick reuses the tree rather than failing to recreate it.
TEST_LOOP_TREE="$LOOP_TREE" run_sandbox "$TMP/bin/claude-cwd"
if grep -q "^claude-cwd " "$CALLS" && echo "$OUT" | tail -1 | grep -q '^RESULT: OK'; then ok
else bad "ADEV-681: the next tick reuses the existing loop tree" "$OUT"; fi
# A loop tree left on a task branch is guarded like the checkout used to be, on ITS branch name.
git -C "$LOOP_TREE" checkout -q -b fix/left-behind
TEST_LOOP_TREE="$LOOP_TREE" run_sandbox "$TMP/bin/claude-cwd"
if echo "$OUT" | tail -1 | grep -q '^RESULT: SKIPPED — HEAD is on fix/left-behind, not fixall-loop'; then ok
else bad "ADEV-681: the loop tree's own branch guard names fixall-loop" "$OUT"; fi
git -C "$LOOP_TREE" checkout -q fixall-loop
rm -f "$STALL_STATE"
git -C "$SANDBOX/repo" worktree remove --force "$LOOP_TREE"
sgit branch -q -D fixall-loop fix/left-behind
sgit checkout -q main
clean_sandbox

# --- Doing must not be a dead end (2026-09-28) ------------------------------------
# A claim whose run died sat in Doing forever. Each tick releases abandoned claims
# BEFORE deciding whether there is work, and each run's own claims are released after it.
cat > "$TMP/bin/claude-claims" <<'STUB'
#!/bin/bash
echo "claude CLAIMS=$ASTRID_FIXALL_CLAIMS_FILE" >> "$CALLS"
[ -n "$ASTRID_FIXALL_CLAIMS_FILE" ] && echo "AITD-7" >> "$ASTRID_FIXALL_CLAIMS_FILE"
exit 0
STUB
chmod +x "$TMP/bin/claude-claims"
run_sandbox "$TMP/bin/claude-claims"
STALE_LINE=$(grep -n "release-stuck-doing.ts --agent claude --list aa41c1a3" "$CALLS" | head -1 | cut -d: -f1)
QUEUE_LINE=$(grep -n "agent-queue-status.ts" "$CALLS" | grep -v mark-seen | head -1 | cut -d: -f1)
CLAUDE_LINE=$(grep -n "^claude CLAIMS=" "$CALLS" | head -1 | cut -d: -f1)
CLAIMS_LINE=$(grep -n "release-stuck-doing.ts --agent claude --claims-file" "$CALLS" | head -1 | cut -d: -f1)
# ADEV-470: no 180-minute board sweep any more. It was keyed by mailbox and board, so another
# device on the iOS board could release this Mac's live task; a dead run's claim now lapses by
# lease. The run's leases are renewed by the heartbeat sidecar, started before the session.
if [ -z "$STALE_LINE" ]; then ok
else bad "ADEV-470: the tick no longer sweeps the board for idle Doing claims" "$(cat "$CALLS")"; fi
HEARTBEAT_LINE=$(grep -n "heartbeat-held-claims.ts --loop --agent claude --list aa41c1a3" "$CALLS" | head -1 | cut -d: -f1)
if [ -n "$HEARTBEAT_LINE" ] && [ -n "$CLAUDE_LINE" ] && [ "$HEARTBEAT_LINE" -lt "$CLAUDE_LINE" ] \
   && grep "heartbeat-held-claims.ts" "$CALLS" | grep -q -- "--until-pid [0-9]"; then ok
else bad "ADEV-470: the lease sidecar starts before the session claims, and exits with the loop" "$(cat "$CALLS")"; fi
if grep -q "^claude CLAIMS=/" "$CALLS"; then ok
else bad "the session is given a claims file to record into" "$(cat "$CALLS")"; fi
if [ -n "$CLAIMS_LINE" ] && [ -n "$CLAUDE_LINE" ] && [ "$CLAIMS_LINE" -gt "$CLAUDE_LINE" ]; then ok
else bad "the run's own claims are released after it" "$(cat "$CALLS")"; fi
# Waiting must come back on its own: the preflight sweeps the iOS board's lanes.
if grep "agent-queue-status.ts" "$CALLS" | grep -v mark-seen | grep -q -- "--board ios"; then ok
else bad "the preflight sweeps the iOS lanes (--board ios), so due/unblocked Waiting tasks return" "$(cat "$CALLS")"; fi
PRS_LINE=$(grep -n "open-fixall-prs.ts --claims-file" "$CALLS" | head -1 | cut -d: -f1)
if [ -n "$PRS_LINE" ] && [ "$PRS_LINE" -gt "$CLAUDE_LINE" ] && [ "$PRS_LINE" -lt "$CLAIMS_LINE" ] \
   && grep "open-fixall-prs.ts" "$CALLS" | grep -q -- "--repo .*/sandbox/repo$"; then ok
else bad "completed work gets its PR opened after the run, against this repo, before claims are released" "$(cat "$CALLS")"; fi
clean_sandbox

# --- Apple lifecycle: bookkeeping is durable, not a success-shaped fallback --------
STUB_PR_EXIT=1 run 0 0
if [ "$STATUS" != 0 ] && echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED'; then ok
else bad "Apple lifecycle: failed PR bookkeeping cannot report OK" "$OUT"; fi
not_called "--mark-seen" "failed bookkeeping must not acknowledge the wake"
if [ -f "$TMP/run-state/active/claims" ] && [ -f "$TMP/run-state/active/keys" ]; then ok
else bad "claims and exact wake keys survive a bookkeeping failure" "$OUT"; fi

# Recovery happens before even a quiet preflight; it does not pay for another agent.
run 0 3
called "pending bookkeeping is retried before a quiet tick" "open-fixall-prs.ts" "--claims-file"
called "recovery acknowledges the original exact wake keys" "--mark-seen" "--seen-keys" '["comment:c1","task:t1"]' "!--failed"
not_called "^claude " "recovery must not launch another agent on an empty queue"
if [ ! -d "$TMP/run-state/active" ]; then ok
else bad "successful recovery clears only its pending run" "$OUT"; fi

# AITD-559: exit 3 is "a PR could not be opened" — a message for a human, not a
# failed recovery. Retrying it every tick would wedge the worker on one expired gh login.
STUB_PR_EXIT=3 run 0 0
called "AITD-559: an unopened PR still releases the run's claims" "release-stuck-doing.ts" "--claims-file"
posted "AITD-559: an unopened PR is reported on the board" "could not open its PR" "PR: FAILED AITD-1"
if [ ! -d "$TMP/run-state/active" ]; then ok
else bad "AITD-559: an unopened PR does not leave a pending recovery behind" "$OUT"; fi
run 0 0
if grep -q '^claude ' "$CALLS"; then ok
else bad "AITD-559: the tick after an unopened PR still starts an agent" "$OUT"; fi
if ! echo "$OUT" | grep -q "recovering interrupted\|could not recover"; then ok
else bad "AITD-559: an unopened PR is not a failed recovery" "$OUT"; fi

STUB_RELEASE_EXIT=1 run 0 0
not_called "--mark-seen" "failed claims recovery must not acknowledge the wake"
if [ "$STATUS" != 0 ]; then ok
else bad "claims recovery failure is a failed tick" "$OUT"; fi
run 0 3
called "failed claims recovery is retried next tick" "release-stuck-doing.ts" "--claims-file"
not_called "open-fixall-prs.ts" "successful PR bookkeeping is not repeated during recovery"

STUB_SEEN_EXIT=1 run 0 0
if [ "$STATUS" != 0 ] && [ -f "$TMP/run-state/active/keys" ]; then ok
else bad "wake acknowledgement failure is reported and preserves its keys" "$OUT"; fi
run 0 3
called "failed wake acknowledgement is retried" "--mark-seen" '["comment:c1","task:t1"]'

# A crash before recording an outcome defaults to failure, never a success ack.
mkdir -p "$TMP/run-state/active"
printf '%s\n' '["comment:interrupted"]' > "$TMP/run-state/active/keys"
: > "$TMP/run-state/active/claims"
run 0 3
called "an interrupted run strikes its original wake key" "--mark-seen" "--failed" '["comment:interrupted"]'
not_called "^claude " "interrupted-run bookkeeping needs no new agent"

# ADEV-484: the permission hook writes permission-hinted into the run's state folder. It was not
# in finalize_run's list, so the rmdir failed after keys was gone, and every later tick died in
# recovery on `cat keys` (39 ticks from 2026-11-28 18:30). A run's own extra files must not wedge
# the loop, and a folder whose wake was already handled recovers instead of failing.
cat > "$TMP/bin/claude-hinted" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
[ -n "$ASTRID_FIXALL_CLAIMS_FILE" ] && echo "sig" > "$(dirname "$ASTRID_FIXALL_CLAIMS_FILE")/permission-hinted"
exit 0
STUB
chmod +x "$TMP/bin/claude-hinted"
TEST_CLAUDE_BIN="$TMP/bin/claude-hinted" run 0 0
if [ ! -d "$TMP/run-state/active" ]; then ok
else bad "ADEV-484: a run that leaves permission-hinted still clears its state folder" "$(ls -A "$TMP/run-state/active")"; fi

# The exact wedge found on the Apple host: receipts done, keys gone, a stray file left.
mkdir -p "$TMP/run-state/active"
touch "$TMP/run-state/active/prs-done" "$TMP/run-state/active/claims-released"
echo "sig" > "$TMP/run-state/active/permission-hinted"
run 0 3
if ! echo "$OUT" | grep -q "could not recover"; then ok
else bad "ADEV-484: a folder with no keys left recovers instead of failing every tick" "$OUT"; fi
if [ ! -d "$TMP/run-state/active" ]; then ok
else bad "ADEV-484: …and the folder is cleared" "$(ls -A "$TMP/run-state/active")"; fi
not_called "--mark-seen" "ADEV-484: no keys means no wake to acknowledge"

# Tooling may live anywhere on the dedicated Apple machine, not beside this worktree.
mkdir -p "$TMP/shared-tooling"
ASTRID_WEB_DIR="$TMP/shared-tooling" run 0 3
called "shared tooling override is used from the iOS working-tree lock" "$TMP/shared-tooling/scripts/fixall-session.ts"

# Ready may be empty while inbox replies still wake the existing intake.
STUB_QUEUE_LINE="QUEUE: no Ready tasks; one inbox reply for claude" run 0 0
called "mailbox wake uses the same board-scoped Claude intake" "agent-queue-status.ts" "--agent claude" "--board ios" "--no-write-seen"
called "an inbox-only preflight wakes the agent" "claude -p /fixall"

# A surviving child owns the pending run, even if the wrapper is gone.
mkdir -p "$TMP/run-state/active"
echo "$$" > "$TMP/run-state/active/child.pid"
printf '%s\n' '["comment:still-running"]' > "$TMP/run-state/active/keys"
: > "$TMP/run-state/active/claims"
run 0 0
not_called "^claude " "a pending live agent prevents a duplicate run"
not_called "--mark-seen" "a live agent's wake keys remain unacknowledged"
rm -f "$TMP/run-state/active/child.pid"
run 0 3
called "recovery proceeds once the old child is gone" "--mark-seen" "--failed" '["comment:still-running"]'

mkdir -p "$TMP/run-state/active"
echo "$$" > "$TMP/run-state/active/child.pid"
echo "before this boot" > "$TMP/run-state/active/child.started"
printf '%s\n' '["comment:reused-pid"]' > "$TMP/run-state/active/keys"
: > "$TMP/run-state/active/claims"
run 0 3
called "a reused PID after reboot does not strand recovery" "--mark-seen" "--failed" '["comment:reused-pid"]'
not_called "^claude " "PID-reuse recovery does not launch an unnecessary agent"

# TERM must stop the whole workload before unlocking, not orphan a build/test process.
export SIGNAL_LAUNCHER_PID="$TMP/signal-launcher.pid"
export SIGNAL_DESCENDANT_PID="$TMP/signal-descendant.pid"
cat > "$TMP/bin/claude-signal" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "$PPID" > "$SIGNAL_LAUNCHER_PID"
trap 'exit 0' TERM
bash -c 'trap "" TERM; while :; do sleep 1; done' &
echo "$!" > "$SIGNAL_DESCENDANT_PID"
wait
STUB
chmod +x "$TMP/bin/claude-signal"
for SIGNAL_MODE in direct shim; do
rm -f "$SIGNAL_LAUNCHER_PID" "$SIGNAL_DESCENDANT_PID"
TEST_SHIM=0
[ "$SIGNAL_MODE" != shim ] || TEST_SHIM=1
TEST_CLAUDE_BIN="$TMP/bin/claude-signal" FIXALL_KILL_GRACE_SECONDS=1 run 0 0 &
SIGNAL_TEST_PID=$!
for attempt in $(seq 1 100); do
  [ -s "$SIGNAL_DESCENDANT_PID" ] && break
  sleep 0.05
done
if [ -s "$SIGNAL_DESCENDANT_PID" ]; then
  TARGET_PID=$(cat "$SIGNAL_LAUNCHER_PID")
  if [ "$SIGNAL_MODE" = shim ]; then
    TARGET_PID=$(ps -p "$TARGET_PID" -o ppid= | tr -d ' ')
  fi
  kill -TERM "$TARGET_PID"
else
  bad "signal regression agent started"
fi
wait "$SIGNAL_TEST_PID"
OUT=$(cat "$TMP/out.txt")
called "TERM records a failed wake, not a successful acknowledgement" "--mark-seen" "--failed"
DESCENDANT_STATE=$(ps -p "$(cat "$SIGNAL_DESCENDANT_PID")" -o stat= 2>/dev/null || true)
case "$DESCENDANT_STATE" in
  ""|*Z*) ok ;;
  *) bad "TERM stops even a descendant that ignores TERM" "$DESCENDANT_STATE" ;;
esac
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED — launcher interrupted'; then ok
else bad "TERM completes recovery and reports interruption" "$OUT"; fi
SEEN_LINE=$(grep -n -- "--mark-seen" "$CALLS" | tail -1 | cut -d: -f1)
UNLOCK_LINE=$(grep -n "fixall-session.ts release" "$CALLS" | tail -1 | cut -d: -f1)
if [ -n "$SEEN_LINE" ] && [ -n "$UNLOCK_LINE" ] && [ "$SEEN_LINE" -lt "$UNLOCK_LINE" ]; then ok
else bad "interruption keeps the tree lock until bookkeeping finishes" "$(cat "$CALLS")"; fi
done
unset TEST_SHIM

# Exercise the real one-minute watchdog, including its escalation grace. The agent
# exits 0 on TERM while its child ignores it: neither is a finished run, and stopping
# the watchdog too early orphans the child.
TEST_CLAUDE_BIN="$TMP/bin/claude-signal" FIXALL_KILL_GRACE_SECONDS=1 run 0 0
DESCENDANT_STATE=$(ps -p "$(cat "$SIGNAL_DESCENDANT_PID")" -o stat= 2>/dev/null || true)
case "$DESCENDANT_STATE" in
  ""|*Z*) ok ;;
  *) bad "watchdog finishes escalation before releasing the tree" "$DESCENDANT_STATE" ;;
esac
called "watchdog strikes the wake keys" "--mark-seen" "--failed"
if echo "$OUT" | tail -1 | grep -q '^RESULT: FAILED — killed after 1m'; then ok
else bad "watchdog timeout reports failure after descendant cleanup" "$OUT"; fi

# Abrupt wrapper death also leaves clean-start provenance for WIP recovery next tick.
mkdir -p "$TMP/sandbox-run-state/active"
printf '%s\n' '["comment:crashed"]' > "$TMP/sandbox-run-state/active/keys"
: > "$TMP/sandbox-run-state/active/claims"
: > "$TMP/sandbox-run-state/active/guard-clean"
dirty_sandbox
run_sandbox
if [ -z "$(sgit status --porcelain)" ] && [ "$(sgit branch --show-current)" = main ]; then ok
else bad "an interrupted clean-start run saves WIP before the dirty-tree guard" "$OUT"; fi
called "abrupt interruption strikes its saved exact key" "--mark-seen" "--failed" '["comment:crashed"]'
posted "abrupt interruption is reported on the board" "recovered an interrupted run"

# A failed push must retain the branch/journal and retry, not claim a clean handoff.
sgit remote set-url --push origin "$TMP/missing-origin"
run_sandbox "$TMP/bin/claude-leaves-mess"
if [ "$STATUS" != 0 ] && [ -d "$TMP/sandbox-run-state/active" ] \
   && [ "$(sgit branch --show-current)" != main ]; then ok
else bad "failed WIP push retains both branch and journal" "$OUT"; fi
not_called "--mark-seen" "failed WIP push does not acknowledge its wake"
sgit remote set-url --push origin "$SANDBOX/origin.git"
run_sandbox
if [ "$(sgit branch --show-current)" = main ] && [ ! -d "$TMP/sandbox-run-state/active" ]; then ok
else bad "next tick completes the failed WIP push before new work" "$OUT"; fi
called "failed WIP run is acknowledged as failed after recovery" "--mark-seen" "--failed"

# Once the checkout was restored, later human edits do not belong to that run.
STUB_PR_EXIT=1 run_sandbox
dirty_sandbox
run_sandbox
if [ -f "$SANDBOX/repo/work-in-progress.txt" ] && [ -n "$(sgit status --porcelain)" ] \
   && [ "$(sgit branch --show-current)" = main ]; then ok
else bad "bookkeeping retry does not scoop later human edits into WIP" "$OUT"; fi
not_called "^claude " "later human edits still trigger the dirty-tree guard"
clean_sandbox

# --- ADEV-249: a command outside the allowlist is asked on the task, not refused ----------
run 0 0
called "the run gets the PermissionRequest hook (ADEV-249)" "claude -p" "--settings" "permission-settings.json"
if [ ! -e "$TMP/run-state/active/permission-settings.json" ]; then ok
else bad "the hook's settings file is cleaned up with the run state"; fi
FIXALL_APPROVALS=0 run 0 0
called "FIXALL_APPROVALS=0 runs without the hook" "claude -p" "!--settings"

# --- ADEV-225: the run can reach astrid-web, where the claim and board helpers run ---------
run 0 0
called "the run gets astrid-web as an added directory (ADEV-225)" "claude -p" "--add-dir" "astrid-web"

# --- ADEV-328 stall: core worktrees are made mid-run, so their folder is added up front ------
called "no core checkout, no worktrees folder" "claude -p" "!astrid-core-worktrees"
mkdir -p "$TMP/workspace/astrid-core"
run 0 0
called "the run gets the core worktrees folder as an added directory" "claude -p" "--add-dir" "astrid-core-worktrees"
if [ -d "$TMP/workspace/astrid-core-worktrees" ]; then ok
else bad "the worktrees folder exists before the run starts"; fi
rm -rf "$TMP/workspace/astrid-core" "$TMP/workspace/astrid-core-worktrees"

# --- ADEV-354: every tick keeps the helpers' checkout current, before the queue is read --------
printf '#!/bin/sh\necho "web-tooling: fast-forwarded 3 commit(s)"\n' > "$TMP/bin/web-update"
chmod +x "$TMP/bin/web-update"
TEST_WEB_UPDATE="$TMP/bin/web-update" run 0 3
if echo "$OUT" | grep -q "web-tooling: fast-forwarded 3"; then ok
else bad "a quiet tick still runs the web tooling update" "$OUT"; fi

# --- 2026-12-05: a Node older than astrid-web/.nvmrc is said on the board, once per gap --------
echo "999" > "$ASTRID_WEB_DIR/.nvmrc"
rm -f "$TMP/node.state"
run 0 3
called "an old Node is said on the list chat" "post-list-message.ts" "older than the tooling wants"
run 0 3
not_called "post-list-message.ts" "…once, not every tick"
echo "1" > "$ASTRID_WEB_DIR/.nvmrc"
run 0 3
not_called "post-list-message.ts" "a current Node says nothing"
rm -f "$ASTRID_WEB_DIR/.nvmrc"

# --- ADEV-1719: the run uses the long-lived sign-in when one is saved, and never shows it --------
SECRET="sk-ant-oat01-TESTONLY_notARealValue-1234567890abcdefghij"
SIGN_IN="$SOURCE_DIR/fixall-sign-in.sh"
cat > "$TMP/bin/claude-sign-in" <<'STUB'
#!/bin/bash
echo "claude $*" >> "$CALLS"
echo "$$" > "$CLAUDE_PID_FILE"
printf '%s' "${CLAUDE_CODE_OAUTH_TOKEN:-none}" > "$SEEN_SIGN_IN"
printf '%s' "${CLAUDE_CONFIG_DIR:-default}" > "$SEEN_SIGN_IN.config"
exit "${STUB_CLAUDE_EXIT:-0}"
STUB
chmod +x "$TMP/bin/claude-sign-in"
export SEEN_SIGN_IN="$TMP/seen-sign-in"
seen_is() { # seen_is <what> <want>
  if [ "$(cat "$SEEN_SIGN_IN" 2>/dev/null)" = "$2" ]; then ok; else bad "$1" "saw a different sign-in than expected"; fi; }
hidden() { if printf '%s' "$2" | grep -qF "$SECRET"; then bad "$1"; else ok; fi; }
save() { CLAUDE_BIN="$TMP/bin/claude-sign-in" FIXALL_SIGN_IN_DIR="$SIGN_IN_DIR" "$SIGN_IN" save 2>&1; }

TEST_CLAUDE_BIN="$TMP/bin/claude-sign-in" run 0 0
seen_is "with nothing saved the run keeps the sign-in the Mac has" none

: > "$CALLS"
SAVED=$(printf '%s\n' "$SECRET" | save); SAVE_STATUS=$?
if [ "$SAVE_STATUS" = 0 ]; then ok; else bad "a good value is saved" "$SAVED"; fi
hidden "saving does not print it" "$SAVED"
if [ "$(stat -f %Lp "$SIGN_IN_DIR/token" 2>/dev/null)" = 600 ]; then ok; else bad "only its owner can read the saved file"; fi
seen_is "it is tried before it is saved" "$SECRET"
if [ "$(cat "$SEEN_SIGN_IN.config")" != default ]; then ok
else bad "it is tried apart from the Mac's own sign-in, which would hide a bad one"; fi

TEST_CLAUDE_BIN="$TMP/bin/claude-sign-in" run 0 0
seen_is "the run uses the saved one" "$SECRET"
hidden "it is not in the log" "$OUT"
hidden "it is not in any command line" "$(cat "$CALLS")"
not_called "post-list-message.ts" "a fresh one says nothing on the board"

chmod 644 "$SIGN_IN_DIR/token"
TEST_CLAUDE_BIN="$TMP/bin/claude-sign-in" run 0 0
seen_is "a file other accounts can read is not used" none
if echo "$OUT" | grep -q "other accounts"; then ok; else bad "…and the log says why" "$OUT"; fi
chmod 600 "$SIGN_IN_DIR/token"

# A terminal wraps the long value, so a copy of it can hold line breaks.
WRAPPED=$(printf '%s\n%s\n' "${SECRET:0:30}" "${SECRET:30}" | save)
if [ "$(cat "$SIGN_IN_DIR/token")" = "$SECRET" ]; then ok; else bad "a value copied over two lines is joined" "$WRAPPED"; fi

WRONG=$(printf 'not-a-token\n' | save); WRONG_STATUS=$?
if [ "$WRONG_STATUS" != 0 ] && [ "$(cat "$SIGN_IN_DIR/token")" = "$SECRET" ]; then ok
else bad "something else is refused and the saved one kept" "$WRONG"; fi
REFUSED=$(printf '%s\n' "${SECRET}zz" | STUB_CLAUDE_EXIT=1 save); REFUSED_STATUS=$?
if [ "$REFUSED_STATUS" != 0 ] && [ "$(cat "$SIGN_IN_DIR/token")" = "$SECRET" ]; then ok
else bad "one Claude refuses is not saved" "$REFUSED"; fi
hidden "a refusal does not print it" "$REFUSED"

# It lasts a year. Said once on the board in the last month, and again only for the next one.
touch -t "$(date -v-340d +%Y%m%d%H%M)" "$SIGN_IN_DIR/token"
TEST_CLAUDE_BIN="$TMP/bin/claude-sign-in" run 0 0
called "a sign-in near its end is said on the list chat" "post-list-message.ts" "fixall:sign-in"
TEST_CLAUDE_BIN="$TMP/bin/claude-sign-in" run 0 0
not_called "post-list-message.ts" "…once, not every run"
rm -rf "$SIGN_IN_DIR"

echo ""
if [ "$FAIL" = 0 ]; then echo "✓ fixall-loop: $PASS checks passed"; exit 0; fi
echo "✗ fixall-loop: $FAIL failed, $PASS passed"; exit 1
