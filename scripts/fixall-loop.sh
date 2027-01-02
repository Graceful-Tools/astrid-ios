#!/bin/zsh -l
#
# fixall-loop.sh — one scheduled, unattended pass of /fixall.
#
# launchd calls this every half hour through scripts/run-fixall-loop.mjs (the node
# shim exists for a TCC reason — read the top of that file before "simplifying" it).
# You can also run it by hand to test the guards:
#
#   npm run fixall:loop
#
# The last line is always exactly one RESULT: line, like monkey-weekly.sh and the
# weekly deep review, so a scheduler or a person skimming the log can tell what
# happened without reading it.
#
#   RESULT: OK      — a run happened
#   RESULT: SKIPPED — deliberately did nothing, and why
#   RESULT: FAILED  — tried and could not
#
# WHY A SKIP IS THE COMMON CASE. Every half hour is often, and most ticks have
# nothing to do or land while someone is already working the tree. A skip is the
# healthy outcome, not an error, so it exits 0 and says so in one line.
#
# Environment:
#   FIXALL_MODEL        model for the unattended run (default: opus)
#   FIXALL_MAX_TASKS    Ready tasks one run may claim and build side by side (default: 3)
#   FIXALL_MAX_MINUTES  watchdog, kills a wedged run (default: 120, 180 for a batch)
#   FIXALL_SOFT_MINUTES after this the run takes no new work, only finishes its gate and lands
#                       (default: 90, 120 for a batch; kept before the watchdog). `npm run fixall:clock` reads it
#   FIXALL_MAX_USD      hard spend cap for one run (default: $10 a task; empty = no cap)
#   FIXALL_GB_PER_TASK  free disk a task in the batch needs (default: 15); fewer tasks when short
#   FIXALL_FREE_GB      free disk to assume instead of asking df (testing only)
#   CLAUDE_BIN          path to the claude CLI (default: ~/.local/bin/claude)
#   FIXALL_SIGN_IN_DIR  where the long-lived Claude sign-in is saved (`npm run fixall:sign-in`;
#                       default: under ~/Library/Application Support/Astrid)
#   FIXALL_FORCE=1      skip the dirty-tree/branch guard (testing only)
#   FIXALL_TSX          path to tsx (default: astrid-web's). scripts/test-fixall-loop.sh
#                       points it at a stub so the test can run this loop for real without
#                       taking the working-tree lock or calling the board.
#   FIXALL_CAFFEINATE   caffeinate binary that holds the Mac awake for the run
#                       (default: caffeinate; empty = do not assert, as the test does)
#   FIXALL_STALL_STATE  where the consecutive-skip count lives (default: beside the log)
#   FIXALL_STALL_ALERT_AFTER  how many skips in a row before saying so (default: 15, about 90
#                       minutes of five-minute ticks)
#   FIXALL_HOUSEKEEPING_MINUTES  run the web tooling update, prod sync and build closer at most
#                       this often (default: 25; 0 = every tick). Ticks come every five minutes
#   FIXALL_HOUSEKEEPING_STATE  when they last ran (default: beside the log)
#   FIXALL_PROD_SYNC    the ios-prod/mac-prod sync run each tick (default:
#                       scripts/sync-prod-branches.sh; empty = skip, as the test does)
#   FIXALL_CLOSE_BUILT  closes Doing tasks whose TestFlight build is VALID (default:
#                       node scripts/close-built-tasks.mjs; empty = skip, as the test does)
#   FIXALL_WAKE_UNBLOCKED  moves Waiting tasks whose blockers are all done (and date passed) back
#                       to Ready (default: node scripts/wake-unblocked-tasks.mjs; empty = skip)
#   FIXALL_PARITY_NIGHTLY  the app-beside-web check, once a night (default:
#                       node scripts/parity-nightly.mjs --if-due; empty = skip, as the test does)
#   FIXALL_WEB_UPDATE   keeps the astrid-web tooling checkout on origin/main (default:
#                       scripts/update-web-tooling.sh; empty = skip, as the test does)
#   ASTRID_WEB_DIR      shared task tooling checkout (default: sibling astrid-web)
#   FIXALL_RUN_STATE    durable per-checkout run state (default: under ~/Library/Application
#                       Support/Astrid; never in node_modules or a temporary directory)
#   FIXALL_KILL_GRACE_SECONDS  grace before escalating a stopped process tree (default: 5)
#   FIXALL_LOOP_TREE    the loop's own worktree (default: astrid-ios-loop beside this checkout;
#                       empty = run in this checkout, the pre-ADEV-681 behaviour)
#   FIXALL_LOOP_BRANCH  the branch the loop tree lands work on (default: fixall-loop)

set -u
export PATH="/opt/homebrew/bin:$PATH"

REPO="${0:A:h:h}"
WEB="${ASTRID_WEB_DIR:-$REPO/../astrid-web}"
export ASTRID_WEB_DIR="$WEB"

# ── ADEV-681: work in the loop's own worktree, never the interactive checkout ──
# launchd starts this script in ~/mycode/astrid-ios, which is also where people work. From
# 2026-12-06 21:30 to 12-07 05:00 an interactive session that ended on adev-604-deciding-names,
# with uncommitted Info.plist edits, made 16 ticks skip on "HEAD is on …, not main" while three
# tasks sat Ready. So the loop works in a sibling worktree (a sibling, so every `../astrid-web`
# in the allowlist and the docs still resolves) and execs that tree's copy of itself. The
# interactive checkout is never switched, committed or stashed by the loop.
#
# The tree's branch is NOT main: git refuses to check one branch out in two trees, and the
# interactive checkout usually sits on main. Inside the loop tree "main" means $LOOP_BRANCH,
# exported as ASTRID_FIXALL_MAIN_BRANCH so the session and `npm run land` use it too.
LOOP_BRANCH="${FIXALL_LOOP_BRANCH:-fixall-loop}"
MAIN_BRANCH=main
if [ "${FIXALL_IN_LOOP_TREE:-0}" = "1" ]; then
  MAIN_BRANCH="$LOOP_BRANCH"
else
  LOOP_TREE="${FIXALL_LOOP_TREE-${REPO:h}/astrid-ios-loop}"
  # An interrupted run in THIS checkout is recovered here first (its WIP save acts on this
  # tree); the next tick moves to the loop tree.
  OWN_ACTIVE="$HOME/Library/Application Support/Astrid/fixall-ios/$(printf '%s' "$REPO" | cksum | awk '{print $1}')/active"
  if [ -n "$LOOP_TREE" ] && [ -z "${FIXALL_RUN_STATE:-}" ] && [ -d "$OWN_ACTIVE" ]; then
    echo "  recovering this checkout's interrupted run before moving to $LOOP_TREE"
    LOOP_TREE=""
  fi
  if [ -n "$LOOP_TREE" ]; then
    LOOP_TREE="${LOOP_TREE:a}"
    lgit() { git -C "$LOOP_TREE" -c core.fsmonitor=false "$@"; }
    GIT_TERMINAL_PROMPT=0 git -C "$REPO" -c core.fsmonitor=false fetch -q origin main 2>/dev/null
    if [ ! -e "$LOOP_TREE/.git" ]; then
      git -C "$REPO" worktree prune 2>/dev/null
      if git -C "$REPO" show-ref -q --verify "refs/heads/$LOOP_BRANCH"; then
        git -C "$REPO" worktree add -q "$LOOP_TREE" "$LOOP_BRANCH" 2>&1
      else
        git -C "$REPO" worktree add -q --no-track -b "$LOOP_BRANCH" "$LOOP_TREE" origin/main 2>&1
      fi || { echo "RESULT: FAILED — could not create the loop worktree $LOOP_TREE ($LOOP_BRANCH)"; exit 1; }
      echo "  made the loop worktree $LOOP_TREE on $LOOP_BRANCH"
    fi
    # Bring a clean loop tree up to origin/main BEFORE running its copy of this script, so an
    # old branch never runs a loop that predates this block. A dirty or parked tree is left for
    # its own guards to report.
    if [ "$(lgit symbolic-ref -q --short HEAD)" = "$LOOP_BRANCH" ] && [ -z "$(lgit status --porcelain 2>/dev/null)" ]; then
      lgit merge -q --ff-only origin/main 2>/dev/null
    fi
    [ -x "$LOOP_TREE/scripts/fixall-loop.sh" ] \
      || { echo "RESULT: FAILED — no scripts/fixall-loop.sh in the loop worktree $LOOP_TREE"; exit 1; }
    FIXALL_IN_LOOP_TREE=1 exec "$LOOP_TREE/scripts/fixall-loop.sh" "$@"
  fi
fi
export ASTRID_FIXALL_MAIN_BRANCH="$MAIN_BRANCH"

TSX="${FIXALL_TSX:-$WEB/node_modules/.bin/tsx}"
CLAUDE="${CLAUDE_BIN:-$HOME/.local/bin/claude}"
MODEL="${FIXALL_MODEL:-opus}"
# 75, not 50: on 2026-09-27 astrid-web's loop, capped at ONE task, still hit a 50m
# watchdog. A killed run is now saved and harmless, but a task that never fits
# would be killed on every attempt.
# 120, not 75: on 2026-11-16 a one-task iOS run was killed twice inside predeploy
# (build, partner-brand audit, ~2,400 unit tests), which alone can take over an hour,
# and the second kill handed the finished task back to the Inbox.
# A batch (Jon, 2026-12-20): up to FIXALL_MAX_TASKS Ready tasks a run, each built by its own
# subagent in its own worktree, then ONE merged gate and ONE land. One task a run was about one
# task every 1-2 hours while five waited, and the gate (predeploy, ~1 hour) was most of every run;
# the 2026-12-19 interactive batch did four in two hours the same way. The bounds below grow with
# the batch: one gate still fits, and the spend cap stays $10 a task.
MAX_TASKS="${FIXALL_MAX_TASKS:-3}"
if [[ "$MAX_TASKS" != <-> ]] || [ "$MAX_TASKS" -lt 1 ]; then MAX_TASKS=1; fi
if [ "$MAX_TASKS" -gt 1 ]; then
  MAX_MINUTES="${FIXALL_MAX_MINUTES:-180}"
  SOFT_MINUTES="${FIXALL_SOFT_MINUTES:-120}"
else
  MAX_MINUTES="${FIXALL_MAX_MINUTES:-120}"
  # ADEV-855: after this many minutes the run takes no new work; it finishes its gate and lands.
  SOFT_MINUTES="${FIXALL_SOFT_MINUTES:-90}"
fi
MAX_USD="${FIXALL_MAX_USD-$((10 * MAX_TASKS))}"
IOS_LIST_ID="aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36"
# Home board first, then the web board's work when this Mac is idle (ADEV-469, web ADEV-452/481).
# The server decides when web work is offered: only when the iOS queue and its attention are
# empty, the web task has waited long enough, and its needs fit these capabilities. iOS work
# always comes first. FIXALL_SPILL=0 keeps the loop on the iOS board alone.
WEB_LIST_ID="a623f322-4c3c-49b5-8a94-d2d9f00c82ba"
SPILL_CAPABILITIES="xcode,node,cargo"
SPILL_ARGS=()
if [ "${FIXALL_SPILL:-1}" != "0" ]; then
  SPILL_ARGS=(--spill-list "$WEB_LIST_ID" --capabilities "$SPILL_CAPABILITIES")
  # The session asks get_agent_queue the same question (fixall.md reads these).
  export ASTRID_FIXALL_SPILL_LIST_IDS="$WEB_LIST_ID"
  export ASTRID_FIXALL_CAPABILITIES="$SPILL_CAPABILITIES"
fi
STALL_STATE="${FIXALL_STALL_STATE:-$HOME/Library/Logs/astrid-fixall-stall.state}"
# 15, not 3: ticks come every five minutes since 2026-12-20, and three of them is a quarter hour,
# not the hour and a half the alert was tuned for.
STALL_ALERT_AFTER="${FIXALL_STALL_ALERT_AFTER:-15}"
PROD_SYNC="${FIXALL_PROD_SYNC-$REPO/scripts/sync-prod-branches.sh}"
CLOSE_BUILT="${FIXALL_CLOSE_BUILT-node $REPO/scripts/close-built-tasks.mjs}"
WAKE_UNBLOCKED="${FIXALL_WAKE_UNBLOCKED-node $REPO/scripts/wake-unblocked-tasks.mjs}"
PARITY_NIGHTLY="${FIXALL_PARITY_NIGHTLY-node $REPO/scripts/parity-nightly.mjs --if-due}"
WEB_UPDATE="${FIXALL_WEB_UPDATE-$REPO/scripts/update-web-tooling.sh}"
RUN_STATE="${FIXALL_RUN_STATE:-$HOME/Library/Application Support/Astrid/fixall-ios/$(printf '%s' "$REPO" | cksum | awk '{print $1}')}"
ACTIVE_RUN="$RUN_STATE/active"
KILL_GRACE="${FIXALL_KILL_GRACE_SECONDS:-5}"
if [[ "$MAX_MINUTES" != <-> ]] || [ "$MAX_MINUTES" -eq 0 ] || [[ "$KILL_GRACE" != <-> ]] \
   || [[ "$SOFT_MINUTES" != <-> ]]; then
  echo "RESULT: FAILED — watchdog and soft-deadline minutes must be positive and kill grace must be nonnegative integers"
  exit 1
fi

echo "──────── fixall loop $(date '+%Y-%m-%d %H:%M:%S') ────────"

cd "$REPO" || { echo "RESULT: FAILED — cannot enter $REPO"; exit 1; }
if [ ! -d "$WEB" ]; then
  echo "RESULT: FAILED — no shared tooling checkout at $WEB (set ASTRID_WEB_DIR)"
  exit 1
fi

# Post run-level news where Jon actually reads it. Per-task detail is already on
# the tasks as comments; this is only for the things no task owns — a crash, a
# wedged run — which is exactly the case where the agent cannot report for itself.
post_to_list() {
  [ -x "$TSX" ] || return 0
  ( cd "$WEB" && "$TSX" scripts/post-list-message.ts "$IOS_LIST_ID" "$1" ) \
    >/dev/null 2>&1 || echo "  (could not post to list chat)"
}

# ── The stall alarm ──────────────────────────────────────────────────────────
# The tree guards below are RIGHT to refuse once. What they must not do is refuse
# silently and indefinitely: on 2026-09-22 a run left four files uncommitted on a
# branch, and guard 2 then skipped 25 consecutive ticks across 12 hours with the
# queue non-empty the whole time. The only trace was a line in a log nobody reads
# unless they already suspect a problem, so Jon found out by asking (AITD-426).
#
# The skip is not the defect. The silence is. So: count consecutive skips and, on
# the Nth, say so ONCE — once per stall, not once per tick, because at two ticks
# an hour a per-tick alert is just a slower way of being ignored. Any tick that
# gets past the guards clears the count, so the next stall is heard too.
#
# State is one line: <count> <alerted 0|1> <first-skip ISO8601>.
stall_field() {  # stall_field <1-based field>  → value, or 0/empty
  [ -f "$STALL_STATE" ] || { echo ""; return 0; }
  awk -v f="$1" 'NR==1 { print $f }' "$STALL_STATE" 2>/dev/null
}

clear_stall() { rm -f "$STALL_STATE" 2>/dev/null; return 0; }

# Every exit path out of the guards goes through here, so a new guard cannot be
# added without deciding what its stall looks like.
skip_and_maybe_alert() {  # skip_and_maybe_alert <one-line reason> <detail block>
  local reason="$1" detail="${2:-}"
  local count alerted since
  count=$(stall_field 1); count=$(( ${count:-0} + 1 ))
  alerted=$(stall_field 2); alerted=${alerted:-0}
  since=$(stall_field 3)
  [ -n "$since" ] || since=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

  if [ "$count" -ge "$STALL_ALERT_AFTER" ] && [ "$alerted" != "1" ]; then
    # Only now — once per stall — is it worth an HTTP request to say whether
    # anything is actually piling up behind the stall. That is what makes this
    # worth interrupting someone for, rather than a tidy-up note.
    local queue
    queue=$( cd "$WEB" && "$TSX" scripts/agent-queue-status.ts \
               --agent claude --list "$IOS_LIST_ID" --include-unassigned --no-write-seen 2>&1 \
             | grep -E '^QUEUE:' | head -1 )
    [ -n "$queue" ] || queue="QUEUE: could not tell"
    post_to_list "## Scheduled /fixall has been skipping

$reason

It has skipped **$count ticks in a row**, first at \`$since\`. That guard is doing its job, but it will keep refusing until what is in its way is cleared, so this says so once rather than waiting to be asked.

$detail

$queue

Log: \`~/Library/Logs/astrid-fixall.log\`"
    alerted=1
  fi

  echo "$count $alerted $since" > "$STALL_STATE" 2>/dev/null
  echo "RESULT: SKIPPED — $reason"
}

# ── Housekeeping every ~25 minutes, not every tick ────────────────────────────
# Ticks come every five minutes (2026-12-20), so a task that reaches Ready is started within
# five minutes rather than thirty. The web tooling update, prod sync and build closer below
# read GitHub and App Store Connect, and twice an hour was always enough for them, so they keep
# that pace. The Waiting-task wake runs every tick: a woken task should be worked at once.
HOUSEKEEPING_MINUTES="${FIXALL_HOUSEKEEPING_MINUTES:-25}"
[[ "$HOUSEKEEPING_MINUTES" == <-> ]] || HOUSEKEEPING_MINUTES=25
HOUSEKEEPING_STATE="${FIXALL_HOUSEKEEPING_STATE:-$HOME/Library/Logs/astrid-fixall-housekeeping.state}"
HOUSEKEEPING_DUE=1
LAST_HOUSEKEEPING=$(cat "$HOUSEKEEPING_STATE" 2>/dev/null)
if [ "$HOUSEKEEPING_MINUTES" -gt 0 ] && [[ "$LAST_HOUSEKEEPING" == <-> ]] \
   && [ $(( $(date +%s) - LAST_HOUSEKEEPING )) -lt $((HOUSEKEEPING_MINUTES * 60)) ]; then
  HOUSEKEEPING_DUE=0
fi
if [ "$HOUSEKEEPING_DUE" -eq 1 ] && [ -n "$WEB_UPDATE$PROD_SYNC$CLOSE_BUILT" ]; then
  date +%s > "$HOUSEKEEPING_STATE" 2>/dev/null || true
fi
if [ "$HOUSEKEEPING_DUE" -eq 0 ]; then
  WEB_UPDATE="" PROD_SYNC="" CLOSE_BUILT=""
fi

# ── Before anything uses them: keep the helpers' checkout current ────────────
# Every helper below runs from astrid-web, and nothing moved that checkout: on 2026-11-27 it was
# twelve days and 1,394 commits behind what was deployed (ADEV-354). The script fast-forwards a
# clean checkout that no live session is using, says nothing when it is already current, and
# puts it back if the update does not build. Never fatal to the loop.
if [ -n "$WEB_UPDATE" ] && [ -x "$WEB_UPDATE" ]; then
  "$WEB_UPDATE" 2>&1 | sed 's/^/  /'
fi

# ── Node older than the tooling wants ────────────────────────────────────────
# On 2026-12-05 the second-Mac bootstrap failed on "node 25 is older than .nvmrc (26)", and it was
# found only because someone ran the bootstrap by hand. Said on the board once per version gap;
# never fatal, since most helpers still run.
NODE_STATE="${FIXALL_NODE_STATE:-$HOME/Library/Logs/astrid-fixall-node.state}"
NODE_WANT=$(tr -dc '0-9.' < "$WEB/.nvmrc" 2>/dev/null | cut -d. -f1)
NODE_HAVE=$(node --version 2>/dev/null | tr -d v | cut -d. -f1)
if [[ "$NODE_WANT" == <-> ]] && [[ "$NODE_HAVE" == <-> ]] && [ "$NODE_HAVE" -lt "$NODE_WANT" ]; then
  echo "  node: $NODE_HAVE is older than astrid-web/.nvmrc ($NODE_WANT)"
  if [ "$(cat "$NODE_STATE" 2>/dev/null)" != "$NODE_HAVE<$NODE_WANT" ]; then
    post_to_list "**This Mac's Node is older than the tooling wants** — node $NODE_HAVE, astrid-web/.nvmrc says $NODE_WANT. The loops keep running, but helpers may start failing. Fix: \`brew upgrade node\` on the AstridBot Mac."
    printf '%s\n' "$NODE_HAVE<$NODE_WANT" > "$NODE_STATE" 2>/dev/null || true
  fi
else
  rm -f "$NODE_STATE" 2>/dev/null
fi

# ── Before the guards: keep ios-prod / mac-prod on what the App Store serves ──
# (AITD-434 / AITD-435.) Every tick, even one that skips below: it moves refs on the remote and
# never touches the working tree, so a busy or dirty checkout is no reason to let the branches
# fall behind a release. A tick with no new release pushes nothing. Never fatal to the loop.
if [ -n "$PROD_SYNC" ] && [ -x "$PROD_SYNC" ]; then
  "$PROD_SYNC" 2>&1 | sed 's/^/  prod: /'
fi

# ── Before the guards: close the tasks whose build is ready ──────────────────
# A task stays in Doing until a VALID TestFlight build carries its fix, and closing it used to
# be a step inside a session — which the empty-queue skip below never starts. So on a quiet
# board nothing came back for them and Doing filled up (Jon, 2026-09-27). Every tick, like the
# prod sync: it reads the board and App Store Connect and never touches the working tree.
# Never fatal to the loop.
if [ -n "$CLOSE_BUILT" ]; then
  ${=CLOSE_BUILT} 2>&1 | sed 's/^/  /'
fi

# ── And wake the Waiting tasks whose wait is over ────────────────────────────
# Waiting means waiting on a date or on tasks. The server is meant to move such a task back to
# Ready when that is over, but one sat in Waiting after all its blockers were done (Jon,
# 2026-12-02: "Make sure the fixall promotes all tasks to ready if all of what they are waiting
# on is complete"), and the server's settle job ships as a dry run. So every tick, before the
# queue check, so a woken task is worked this tick. Board reads and status writes only, through
# the OAuth API (never the database). Never fatal to the loop.
if [ -n "$WAKE_UNBLOCKED" ]; then
  ${=WAKE_UNBLOCKED} 2>&1 | sed 's/^/  /'
fi

# ── Guard 1: one session per working tree ────────────────────────────────────
# Cheap by design: no Claude session is started just to discover the tree is
# busy. Also backs off correctly when Jon is running /fixall interactively.
#
# Run it FROM the iOS checkout. The lock keys on `git rev-parse
# --absolute-git-dir` of the cwd, so a `cd ../astrid-web` first would lock the
# WEB tree, leave this one unguarded, and exit 0 as though it had worked.
if [ ! -x "$TSX" ]; then
  echo "RESULT: FAILED — no tsx at $TSX (astrid-web checkout missing or not installed)"
  exit 1
fi

# ── Guard 0: one unattended run per MACHINE (ADEV-471, web ADEV-450) ────────
# The tree lock below is per checkout, so this Mac could run the iOS loop, the weekly monkey
# and a web-board run at once, in three checkouts. That load is what took predeploy from
# ~135s to 776–1200s. The machine lock is taken first, before any queue is read; exit 2 is
# another unattended run on this host, a healthy skip. Interactive sessions never take it.
"$TSX" "$WEB/scripts/fixall-session.ts" acquire --machine --pid $$ --harness claude-code
MACHINE_STATUS=$?
if [ "$MACHINE_STATUS" -eq 2 ]; then
  echo "RESULT: SKIPPED — another unattended run holds this machine"
  exit 0
elif [ "$MACHINE_STATUS" -ne 0 ]; then
  echo "RESULT: FAILED — could not take the machine lock (exit $MACHINE_STATUS)"
  exit 1
fi
release_machine() {
  "$TSX" "$WEB/scripts/fixall-session.ts" release --machine --pid $$ >/dev/null 2>&1
}
trap release_machine EXIT

"$TSX" "$WEB/scripts/fixall-session.ts" acquire --pid $$ --harness claude-code --scheduled
LOCK_STATUS=$?
if [ "$LOCK_STATUS" -eq 2 ]; then
  echo "RESULT: SKIPPED — another live session holds this checkout"
  exit 0
elif [ "$LOCK_STATUS" -ne 0 ]; then
  echo "RESULT: FAILED — could not take the working-tree lock (exit $LOCK_STATUS)"
  exit 1
fi

release_lock() {
  # The lease sidecar, if this run started one, stops with the run (ADEV-470).
  [ -z "${HEARTBEAT_PID:-}" ] || kill ${=HEARTBEAT_PID} 2>/dev/null
  "$TSX" "$WEB/scripts/fixall-session.ts" release --pid $$ >/dev/null 2>&1
  release_machine
}
trap release_lock EXIT

# One pending run per locked checkout. Each successful phase gets its own receipt, so
# repairing a failed acknowledgement never re-runs an agent or re-releases its claims.
finalize_run() {
  local result
  if [ ! -f "$ACTIVE_RUN/prs-done" ]; then
    local pr_out
    pr_out=$( cd "$WEB" && "$TSX" scripts/open-fixall-prs.ts --claims-file "$ACTIVE_RUN/claims" --repo "$REPO" 2>&1 )
    result=$?
    [ -n "$pr_out" ] && echo "$pr_out"
    # 3 = the run's work is pushed but a PR could not be opened (expired gh login, no commits
    # between branches). That needs a human, not a retry: retrying it every tick wedged the
    # worker in recovery and kept the run's claims in Doing (AITD-559). 1 = a crash, retried.
    if [ "$result" -eq 3 ]; then
      post_to_list "**Scheduled /fixall finished work but could not open its PR** — open it by hand so it gets reviewed:

$(echo "$pr_out" | grep 'PR: FAILED')"
    elif [ "$result" -ne 0 ]; then
      return "$result"
    fi
    touch "$ACTIVE_RUN/prs-done" || return 1
  fi
  if [ ! -f "$ACTIVE_RUN/claims-released" ]; then
    # Name the branch the work was saved on (AITD-572). The release otherwise finds a task's
    # work by the task id in branch names, which a wip/fixall-ios-* branch does not carry, so
    # it pointed the next run at an old merged branch while the real WIP went unmentioned.
    local -a saved_args
    saved_args=()
    [ ! -s "$ACTIVE_RUN/saved-branch" ] || saved_args=(--saved-branch "$(cat "$ACTIVE_RUN/saved-branch")")
    ( cd "$WEB" && "$TSX" scripts/release-stuck-doing.ts --agent claude --claims-file "$ACTIVE_RUN/claims" --repo "$REPO" \
        "${saved_args[@]}" )
    result=$?
    [ "$result" -eq 0 ] || return "$result"
    touch "$ACTIVE_RUN/claims-released" || return 1
  fi
  if [ ! -f "$ACTIVE_RUN/wake-recorded" ]; then
    local keys="" outcome=failed
    # No keys file means there is no wake left to record: it was recorded and the folder's
    # removal failed after, or the run never took one. Failing here wedged every later tick
    # (ADEV-484); an unreadable keys file that IS there still fails.
    if [ -e "$ACTIVE_RUN/keys" ]; then
      keys=$(cat "$ACTIVE_RUN/keys") || return 1
    fi
    [ ! -f "$ACTIVE_RUN/outcome" ] || outcome=$(cat "$ACTIVE_RUN/outcome")
    local -a failed_args
    failed_args=()
    [ "$outcome" = "finished" ] || failed_args=(--failed)
    if [ -n "$keys" ]; then
      ( cd "$WEB" && "$TSX" scripts/agent-queue-status.ts --agent claude --list "$IOS_LIST_ID" \
          --mark-seen "${failed_args[@]}" --seen-keys "$keys" ) || return 1
    fi
    touch "$ACTIVE_RUN/wake-recorded" || return 1
  fi
  rm -f "$ACTIVE_RUN/claims" "$ACTIVE_RUN/keys" "$ACTIVE_RUN/outcome" "$ACTIVE_RUN/run.out" \
    "$ACTIVE_RUN/child.pid" "$ACTIVE_RUN/child.started" "$ACTIVE_RUN/guard-clean" "$ACTIVE_RUN/prs-done" \
    "$ACTIVE_RUN/claims-released" "$ACTIVE_RUN/wake-recorded" "$ACTIVE_RUN/watchdog-fired" \
    "$ACTIVE_RUN/saved-branch" "$ACTIVE_RUN/permission-settings.json" "$ACTIVE_RUN/heartbeat.log" \
    "$ACTIVE_RUN/permission-hinted" || return 1
  # Every phase is done, so anything else in the folder is the run's own debris (a helper's
  # scratch file). It must not keep the folder alive: a folder that outlives its run is
  # recovered on every later tick (ADEV-484, the permission hook's permission-hinted).
  find "$ACTIVE_RUN" -mindepth 1 -maxdepth 1 -type f -delete || return 1
  rmdir "$ACTIVE_RUN"
}

# This runs only for a checkout proven clean before the agent started. Never put WIP
# on main; retain it on its own branch before allowing the next tick to claim work.
restore_checkout() {
  local end_branch dirty_after
  end_branch=$(git rev-parse --abbrev-ref HEAD) || return 1
  dirty_after=$(git status --porcelain) || return 1
  if [ -n "$dirty_after" ]; then
    LEFT_DIRTY="$dirty_after"
    if [ "$end_branch" = "$MAIN_BRANCH" ] || [ "$end_branch" = "main" ] || [ "$end_branch" = "HEAD" ]; then
      end_branch="wip/fixall-ios-$(date +%Y%m%d-%H%M%S)-$$"
      git checkout -q -b "$end_branch" || return 1
    fi
    git add -A && git commit -q --no-verify -m "wip: scheduled /fixall run ended mid-task — UNFINISHED, UNVERIFIED

Saved by scripts/fixall-loop.sh so the checkout can return to $MAIN_BRANCH.
The build and tests have not been run on this. Continue from here; do not ship it." || return 1
    SAVED_BRANCH="$end_branch"
    echo "  run left uncommitted changes — saved as a WIP commit on $end_branch"
  fi
  if [ "$end_branch" != "$MAIN_BRANCH" ]; then
    git push -q -u origin "$end_branch" || return 1
    echo "  run left $end_branch — pushed it to origin for review"
    # Journaled, not a variable: when this runs during recovery the release may still fail
    # and be retried by a later process, which must name the same branch (AITD-572).
    printf '%s\n' "$end_branch" > "$ACTIVE_RUN/saved-branch" || return 1
    git checkout -q "$MAIN_BRANCH" || return 1
    echo "  returned to $MAIN_BRANCH from $end_branch"
  fi
  rm -f "$ACTIVE_RUN/guard-clean"
}

LEFT_DIRTY=""
SAVED_BRANCH=""
if [ -d "$ACTIVE_RUN" ]; then
  OLD_CHILD=$(cat "$ACTIVE_RUN/child.pid" 2>/dev/null)
  OLD_STARTED=$(cat "$ACTIVE_RUN/child.started" 2>/dev/null)
  if [[ "$OLD_CHILD" == <-> ]] && kill -0 "$OLD_CHILD" 2>/dev/null \
     && { [ -z "$OLD_STARTED" ] || [ "$OLD_STARTED" = "$(ps -p "$OLD_CHILD" -o lstart= 2>/dev/null)" ]; }; then
    echo "RESULT: SKIPPED — previous agent process $OLD_CHILD is still alive; retaining its recovery state"
    exit 0
  fi
  echo "  recovering interrupted /fixall bookkeeping from $ACTIVE_RUN"
  if { [ -f "$ACTIVE_RUN/guard-clean" ] && ! restore_checkout; } || ! finalize_run; then
    post_to_list "**Scheduled /fixall recovery failed** — work and wake keys are retained in \`$ACTIVE_RUN\`. No new agent was started. Check the Apple host log before retrying."
    echo "RESULT: FAILED — could not recover the previous run; durable state retained"
    exit 1
  fi
  post_to_list "**Scheduled /fixall recovered an interrupted run** — unfinished claims and wake keys were reconciled before checking for new work.${SAVED_BRANCH:+ Unverified work was saved on \`$SAVED_BRANCH\`.}"
fi

# The lock is held by THIS script, whose pid the agent cannot see. Inside
# `claude -p`, $PPID is the claude process — a different LIVE pid — so the
# agent's own `acquire` would return 2 and it would stop before reading the
# queue. fixall.md checks this variable and skips the acquire when it is set.
export ASTRID_FIXALL_LOCK_HELD=1
# Up to MAX_TASKS Ready tasks per run, built side by side and gated once (fixall.md →
# *A batch run*). Not the whole queue: that would not fit the watchdog; the next tick takes
# the rest. Each task in flight needs its own DerivedData and simulator clone, and four of them
# filled this disk on 2026-12-19 (117 MB free, ENOSPC mid-build). So before the run, prune
# Astrid DerivedData and worktree build folders older than a day when the disk is short, then
# take only as many tasks as the free space holds, never fewer than one.
GB_PER_TASK="${FIXALL_GB_PER_TASK:-15}"
[[ "$GB_PER_TASK" == <-> ]] && [ "$GB_PER_TASK" -gt 0 ] || GB_PER_TASK=15
free_gb() {
  if [ -n "${FIXALL_FREE_GB:-}" ]; then echo "$FIXALL_FREE_GB"; return; fi
  df -k "$REPO" 2>/dev/null | awk 'NR==2 { printf "%d", $4 / 1048576 }'
}
FREE_GB=$(free_gb)
if [[ "$FREE_GB" == <-> ]] && [ "$FREE_GB" -lt $((GB_PER_TASK * MAX_TASKS)) ] && [ -z "${FIXALL_FREE_GB:-}" ]; then
  echo "  disk: ${FREE_GB} GB free, short of ${MAX_TASKS} x ${GB_PER_TASK} GB; pruning build folders older than a day"
  find "$HOME/Library/Developer/Xcode/DerivedData" -maxdepth 1 -name 'Astrid*' -mtime +1 \
    -exec rm -rf {} + 2>/dev/null
  find "${REPO:h}/astrid-ios-worktrees" -maxdepth 1 -name 'dd-*' -mtime +1 \
    -exec rm -rf {} + 2>/dev/null
  FREE_GB=$(free_gb)
fi
if [[ "$FREE_GB" == <-> ]]; then
  FITS=$((FREE_GB / GB_PER_TASK))
  [ "$FITS" -lt 1 ] && FITS=1
  if [ "$FITS" -lt "$MAX_TASKS" ]; then
    echo "  disk: ${FREE_GB} GB free holds ${FITS} task(s), not ${MAX_TASKS}"
    MAX_TASKS=$FITS
  fi
fi
export ASTRID_FIXALL_MAX_TASKS="$MAX_TASKS"

# ── Guard 1b: stand down while someone is working ────────────────────────────
# The lock above is per WORKING TREE; contention is per MACHINE. On 2026-10-11 a
# session worked astrid-web while this loop ran a simulator suite and the web
# loop ran predeploy: the 5-minute load average peaked over 890, and two web
# runs that day went red on test timeouts in files that pass alone, filing
# failure tasks for nothing. A simulator suite buries this Mac for the web
# loop's predeploy just as thoroughly as the other way round (AITD-489, after
# astrid-web's AWTD-1212).
#
# So an interactive `fixall-session.ts acquire` in EITHER repo stands both loops
# down, for as long as that session lives, and `npm run fixall:pause` in
# astrid-web covers the work no session knows about — plain Xcode, a manual
# build. `--scheduled` above is what keeps the two loops from pausing each
# other: they register as lock holders without publishing a pause.
#
# An unreadable pause state RUNS the tick and says so. Until the astrid-web
# change lands this script is simply absent, which is that case: the loop goes
# on exactly as it does today rather than stalling on a missing file.
YIELD_OUT=$("$TSX" "$WEB/scripts/fixall-pause.ts" yield --self-pid $$ 2>&1)
YIELD_STATUS=$?
if [ "$YIELD_STATUS" -eq 2 ]; then
  # Through the stall tracker, so a pause nobody lifts is announced on the board
  # like any other long skip rather than skipping every tick in silence.
  skip_and_maybe_alert "$YIELD_OUT" \
    "Standing down is deliberate while someone is working this Mac. If nobody is, \`npm run fixall:pause -- status\` in astrid-web says what is holding it, and \`npm run fixall:resume\` lifts an explicit pause."
  exit 0
elif [ "$YIELD_STATUS" -ne 0 ]; then
  echo "  ⚠️  could not read the pause state, running anyway: $YIELD_OUT"
fi

# ── Guard 2: never clobber work in progress ──────────────────────────────────
# /fixstuff takes no lock, so an interactive session editing files here is
# invisible to guard 1. This is the only thing between a 30-minute tick and
# uncommitted work.
GUARDS_CONFIRMED_CLEAN=0
if [ "${FIXALL_FORCE:-0}" != "1" ]; then
  BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
  DIRTY=$(git status --porcelain 2>/dev/null)
  if [ -n "$DIRTY" ]; then
    skip_and_maybe_alert "working tree is dirty, leaving it alone" \
      "On branch \`$BRANCH\`, uncommitted:

\`\`\`
$(echo "$DIRTY" | head -20)
\`\`\`"
    exit 0
  fi
  if [ "$BRANCH" != "$MAIN_BRANCH" ]; then
    skip_and_maybe_alert "HEAD is on $BRANCH, not $MAIN_BRANCH" \
      "The tree (\`$REPO\`) is clean but parked on \`$BRANCH\`. Merging it to \`$MAIN_BRANCH\` (or checking \`$MAIN_BRANCH\` out) starts the ticks again."
    exit 0
  fi
  GUARDS_CONFIRMED_CLEAN=1
fi

# Got past them: whatever the last stall was, it is over.
clear_stall

# ── Run what is merged, not what someone last pulled by hand ─────────────────
# Nothing else updates this checkout. On 2026-09-27 a merged loop fix sat unused
# in astrid-ios until a human pulled it. The guards above have just confirmed a
# clean tree on main, so a fast-forward cannot clobber anything. If the loop
# script itself changed, exec the new version: same pid, so the lock is simply
# reacquired, and FIXALL_SELF_UPDATED stops it updating twice. A failed fetch
# (offline, auth) degrades to running the current checkout — it must not become
# a loop that never runs. fsmonitor off: a stuck daemon hung a pull here.
if [ "$GUARDS_CONFIRMED_CLEAN" -eq 1 ] && [ "${FIXALL_SELF_UPDATED:-0}" != "1" ]; then
  BEFORE=$(git rev-parse HEAD)
  if GIT_TERMINAL_PROMPT=0 git -c core.fsmonitor=false fetch -q origin main 2>/dev/null \
     && git -c core.fsmonitor=false merge -q --ff-only origin/main 2>/dev/null; then
    AFTER=$(git rev-parse HEAD)
    if [ "$BEFORE" != "$AFTER" ]; then
      echo "  updated $MAIN_BRANCH $(git rev-parse --short "$BEFORE") → $(git rev-parse --short "$AFTER")"
      if ! git diff --quiet "$BEFORE" "$AFTER" -- scripts/fixall-loop.sh; then
        echo "  the loop changed — restarting on the new version"
        FIXALL_SELF_UPDATED=1 exec "$0" "$@"
      fi
    fi
  else
    echo "  ⚠️  could not fast-forward main to origin/main — running on $(git rev-parse --short HEAD)"
  fi
fi

# ── Doing must not be a dead end ─────────────────────────────────────────────
# The queue never takes Doing, so a claim whose session died used to sit there forever
# (astrid-web, 2026-09-28). This tick used to sweep the board for claims idle 180 minutes
# (release-stuck-doing.ts --list). That sweep was keyed by mailbox and board, so a second
# device on the iOS board could release this Mac's live task. Claims now carry a 15-minute
# lease (web ADEV-449): the run below renews it with the heartbeat sidecar, and a run that
# dies stops renewing, so its task returns to Ready by lease expiry on the server. What
# stays here is the release of THIS run's own claims after it (finalize_run), ADEV-470.

# ── Once a night: the app beside the web ─────────────────────────────────────
# (ADEV-1018.) Its own script says whether it is due (first tick between 02:00 and 06:00) and
# prints nothing when it is not. Here, because it drives the simulators and the screen: under the
# machine lock, with nobody working this Mac, in a clean tree on what is merged. Before the queue
# check, so a night with nothing queued still gets one. It stops itself after 90 minutes. Never
# fatal to the loop.
if [ -n "$PARITY_NIGHTLY" ] && [ "$GUARDS_CONFIRMED_CLEAN" -eq 1 ]; then
  ${=PARITY_NIGHTLY} 2>&1 | sed 's/^/  parity: /'
fi

# ── Guard 3: is there actually any work? ─────────────────────────────────────
# THE expensive question, asked the cheap way. Without this a quiet tick still
# boots a whole session — CLAUDE.md, fixall.md, the MCP tool schemas — to call
# get_agent_queue once and find `empty: true`. At two ticks an hour that is most
# of a day's tokens spent learning there was nothing to do. GET
# /api/v1/agent-queue is the same question for one HTTP request.
#
# The seen-file write is the SECOND phase of waking. This preflight runs with
# --no-write-seen and hands its keys back on a KEYS: line; the run's outcome
# records them. A run that crashes, is watchdog-killed, or exhausts its budget
# must not mute the items that woke it on the first failure — otherwise "one run
# per item" becomes "one attempt ever" — but it gets a strike (--mark-seen
# --failed), and a key out of strikes is muted like a finished one, so a run that
# keeps dying on the same item cannot wake a session every tick forever. The
# strike limit lives in astrid-web/scripts/lib/wake-keys.ts; this loop only
# passes flags.
#
# Exit 1 means "could not tell" (network, auth) and must NOT be read as empty:
# a queue we cannot see is a reason to run and let the agent report properly,
# not a reason to skip quietly forever.
#
# `--board ios` names the board the queue is read for. It used to run the client lane sweep
# (ready-tasks.ts) first and count its RECHECK/REVIEW items as work; since astrid-web PR #740
# (2026-11-12, AITD-632) the server's settle job wakes and parks Waiting tasks itself, and the
# sweep and those sections are gone. Kept for parity with web's runner (`--board web`).
QUEUE_OUT=$( cd "$WEB" && "$TSX" scripts/agent-queue-status.ts --agent claude --list "$IOS_LIST_ID" --board ios --include-unassigned "${SPILL_ARGS[@]}" --no-write-seen 2>&1 )
QUEUE_STATUS=$?
QUEUE_LINES=$(echo "$QUEUE_OUT" | grep -E '^(QUEUE|LANES|SEEN):')
QUEUE_KEYS=$(echo "$QUEUE_OUT" | sed -n 's/^KEYS: //p' | head -1)
echo "${QUEUE_LINES:-QUEUE: no verdict}" | sed 's/^/  /'
if [ "$QUEUE_STATUS" -eq 3 ]; then
  echo "RESULT: SKIPPED — nothing queued for claude"
  exit 0
fi

if [ ! -x "$CLAUDE" ]; then
  echo "RESULT: FAILED — no claude CLI at $CLAUDE (set CLAUDE_BIN)"
  exit 1
fi

# ── The run ──────────────────────────────────────────────────────────────────
# Two bounds, because a run goes wrong in two different ways.
#
# The watchdog catches one that HANGS. launchd will not start a second copy of a
# label while the first is alive, so one wedged run silently swallows every
# later tick until someone notices. macOS ships no `timeout`, hence the subshell.
#
# The budget catches one that stays BUSY — a task it cannot finish, retried
# until the clock runs out — which the watchdog would not stop for the whole window.
# --max-budget-usd only works with -p, which is the mode this always runs in.
BUDGET_ARGS=()
[ -n "$MAX_USD" ] && BUDGET_ARGS=(--max-budget-usd "$MAX_USD")

# Keep claims, output and exact wake keys through wrapper crashes/reboots. A missing
# outcome is a failed run; only verified completion may turn it into "finished".
umask 077
if ! mkdir -p "$RUN_STATE" || ! mkdir "$ACTIVE_RUN" \
   || ! printf '%s\n' "${QUEUE_KEYS:-}" > "$ACTIVE_RUN/keys" \
   || ! touch "$ACTIVE_RUN/claims" \
   || { [ "$GUARDS_CONFIRMED_CLEAN" -eq 1 ] && ! touch "$ACTIVE_RUN/guard-clean"; }; then
  echo "RESULT: FAILED — cannot prepare durable run state at $ACTIVE_RUN"
  exit 1
fi
RUN_OUT="$ACTIVE_RUN/run.out"
CLAIMS_FILE="$ACTIVE_RUN/claims"
export ASTRID_FIXALL_CLAIMS_FILE="$CLAIMS_FILE"

# Snapshot the tree before sending TERM: children may be reparented when their
# parent exits. Escalation targets only these specific pids, never process names.
stop_run() {
  local -a pids
  pids=("${(@f)$(process_tree "$CLAUDE_PID")}")
  local pid
  for pid in "${pids[@]}"; do kill -TERM "$pid" 2>/dev/null || true; done
  sleep "$KILL_GRACE"
  for pid in "${pids[@]}"; do kill -KILL "$pid" 2>/dev/null || true; done
}

process_tree() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do process_tree "$child"; done
  echo "$1"
}

INTERRUPTED=0
CLAUDE_PID=""
interrupt_run() {
  INTERRUPTED=1
  [ -z "$CLAUDE_PID" ] || stop_run
}

# A command the allowlist does not cover is ASKED, not refused (ADEV-249): Claude Code's
# PermissionRequest hook posts it as a decision on the claimed task — Allow once / Allow for
# this task / Deny — and waits for the answer, tapped on the phone, web or Mac. No answer in
# FIXALL_APPROVAL_WAIT_SECONDS (2 min) denies it: the task stays handed back on its card and the run
# takes the next Ready task (Jon, 2026-12-19: never block on him).
# Only this run gets the hook; interactive sessions keep their own prompts.
# FIXALL_APPROVALS=0 turns it off (every such request is refused, as before).
SETTINGS_ARGS=()
if [ "${FIXALL_APPROVALS:-1}" != "0" ]; then
  APPROVAL_WAIT="${FIXALL_APPROVAL_WAIT_SECONDS:-120}"
  export FIXALL_APPROVAL_WAIT_SECONDS="$APPROVAL_WAIT"
  if printf '{"hooks":{"PermissionRequest":[{"matcher":"*","hooks":[{"type":"command","command":"node \\"%s/scripts/fixall-permission-hook.mjs\\"","timeout":%d}]}]}}\n' \
       "$REPO" "$((APPROVAL_WAIT + 120))" > "$ACTIVE_RUN/permission-settings.json"; then
    SETTINGS_ARGS=(--settings "$ACTIVE_RUN/permission-settings.json")
  fi
fi

# The board helpers live in astrid-web and run from there (`cd ../astrid-web && npx tsx
# scripts/claim-fixall-task.ts …`: loadScriptEnv() reads its .env.local), and core work happens
# in astrid-core. Without these directories the session may only `cd` inside astrid-ios, so every
# scheduled run since d7a183f9 stopped before its claim (ADEV-224, ADEV-225). Adding a directory
# lets the session reach it; which commands may run there is still .claude/settings.json's call.
#
# Core WORK happens in worktrees, never in that shared checkout, and a worktree made mid-run is
# not a directory the session was started with: every edit and `cd` in it was an approval request
# (ADEV-328 waited 13 hours on the first). So they all live under one folder, created here and
# added before the run starts; scripts/core/worktree.sh makes them there.
CORE_DIR="${ASTRID_CORE_DIR:-$REPO/../astrid-core}"
CORE_TREES="${ASTRID_CORE_WORKTREES:-${CORE_DIR%/}-worktrees}"
[ -d "$CORE_DIR" ] && mkdir -p "$CORE_TREES" 2>/dev/null
# A spilled web task gets the same (ADEV-489): scripts/web/worktree.sh makes its worktree here.
WEB_TREES="${ASTRID_WEB_WORKTREES:-${WEB%/}-worktrees}"
[ -d "$WEB" ] && mkdir -p "$WEB_TREES" 2>/dev/null
# This repo's own worktrees, too: a run writing a commit message there asked first (ADEV-711).
IOS_TREES="${ASTRID_IOS_WORKTREES:-${REPO:h}/astrid-ios-worktrees}"
mkdir -p "$IOS_TREES" 2>/dev/null
ADD_DIR_ARGS=()
for dir in "$WEB" "$CORE_DIR" "$CORE_TREES" "$WEB_TREES" "$IOS_TREES"; do
  [ -d "$dir" ] && ADD_DIR_ARGS+=(--add-dir "${dir:A}")
done

# Claims carry a 15-minute lease (web ADEV-449). This sidecar renews the leases for as long as
# this script lives, so a task that takes longer than the lease is not handed to another
# device mid-run, and a killed run's task comes back by lease expiry. Started BEFORE the
# session claims anything: it renews only leases taken after it started (ADEV-470). Same
# sidecar as astrid-web's scripts/fixall-mac-loop.sh; it exits with --until-pid.
( cd "$WEB" && exec "$TSX" scripts/heartbeat-held-claims.ts --loop --agent claude \
    --list "$IOS_LIST_ID" --until-pid $$ ) > "$ACTIVE_RUN/heartbeat.log" 2>&1 &
HEARTBEAT_PID=$!
# A spilled web task's lease is on the web board, so it is renewed there too (ADEV-469).
if [ "${#SPILL_ARGS[@]}" -gt 0 ]; then
  ( cd "$WEB" && exec "$TSX" scripts/heartbeat-held-claims.ts --loop --agent claude \
      --list "$WEB_LIST_ID" --until-pid $$ ) >> "$ACTIVE_RUN/heartbeat.log" 2>&1 &
  HEARTBEAT_PID="$HEARTBEAT_PID $!"
fi

# ADEV-855: tell the run its clock. On 2026-12-10 the watchdog killed a run partway through its
# own predeploy; it had no way to know it was near the end. Past the soft deadline the run takes
# no new work and only finishes the gate it is in and lands (`npm run fixall:clock`). The soft
# deadline is always before the watchdog: when FIXALL_SOFT_MINUTES does not fit, it is 3/4 of it.
RUN_STARTED_AT=$(date +%s)
HARD_SECONDS=$((MAX_MINUTES * 60))
SOFT_SECONDS=$((SOFT_MINUTES * 60))
if [ "$SOFT_SECONDS" -ge "$HARD_SECONDS" ]; then SOFT_SECONDS=$((HARD_SECONDS * 3 / 4)); fi
export ASTRID_FIXALL_STARTED_AT="$RUN_STARTED_AT"
export ASTRID_FIXALL_SOFT_DEADLINE=$((RUN_STARTED_AT + SOFT_SECONDS))
export ASTRID_FIXALL_HARD_DEADLINE=$((RUN_STARTED_AT + HARD_SECONDS))

# ADEV-1719: the long-lived sign-in, when one is saved, for this one process. Nothing saved, or a
# loop tree from before the file existed, is the Mac's own sign-in, as it always was.
CLAUDE_SIGN_IN=""; CLAUDE_SIGN_IN_NOTE=""
if [ -r "$REPO/scripts/lib/claude-sign-in.sh" ]; then
  source "$REPO/scripts/lib/claude-sign-in.sh"
  if claude_sign_in_load; then
    DAYS_LEFT=$(claude_sign_in_days_left)
    if [ "$DAYS_LEFT" -le "$CLAUDE_SIGN_IN_WARN_DAYS" ] && [ ! -e "$CLAUDE_SIGN_IN_DIR/warned" ]; then
      post_to_list "**The scheduled runs' Claude sign-in ends in about $DAYS_LEFT days.** In Terminal on this Mac, run \`claude setup-token\`, then \`npm run fixall:sign-in\` in the astrid-ios folder."
      touch "$CLAUDE_SIGN_IN_DIR/warned"
    fi
  elif [ -n "$CLAUDE_SIGN_IN_NOTE" ]; then
    echo "  ⚠️  $CLAUDE_SIGN_IN_NOTE"
  fi
fi

echo "→ /fixall ($MODEL, watchdog ${MAX_MINUTES}m, new work until $((SOFT_SECONDS / 60))m${MAX_USD:+, cap \$$MAX_USD})"
trap interrupt_run INT TERM
(
  [ -z "$CLAUDE_SIGN_IN" ] || export CLAUDE_CODE_OAUTH_TOKEN="$CLAUDE_SIGN_IN"
  exec "$CLAUDE" -p "/fixall" \
    --model "$MODEL" \
    --permission-mode "${FIXALL_PERMISSION_MODE:-acceptEdits}" \
    "${SETTINGS_ARGS[@]}" \
    "${ADD_DIR_ARGS[@]}" \
    "${BUDGET_ARGS[@]}"
) > "$RUN_OUT" 2>&1 &
CLAUDE_PID=$!
if ! printf '%s\n' "$CLAUDE_PID" > "$ACTIVE_RUN/child.pid" \
   || ! ps -p "$CLAUDE_PID" -o lstart= > "$ACTIVE_RUN/child.started"; then
  # A very short run may have already exited before ps; that is not a write failure.
  if kill -0 "$CLAUDE_PID" 2>/dev/null; then
    interrupt_run
  fi
fi

# A run may last MAX_MINUTES and this loop's runs include xcodebuild simulator
# suites, so it is the most sleep-exposed unattended run on this Mac: idle sleep
# inside that window kills it mid-task (AITD-488, after the web board's
# AWTD-1207, where whole hours of ticks went missing to sleep).
#
# `-w "$CLAUDE_PID"`, NOT `caffeinate "$CLAUDE"`. As a wrapper, caffeinate would
# be the child this script waits on, and the watchdog's kill would land on
# caffeinate while the real run carried on — the wedged run the watchdog exists
# to stop, since launchd starts no second copy of a live label. Asserting
# against the run's pid keeps one process to kill, and the assertion ends with
# the run on its own. No -d: the display may sleep, nobody is watching.
# FIXALL_CAFFEINATE is the test seam, like FIXALL_TSX: a login shell runs
# path_helper, which reorders PATH and puts /usr/bin ahead of anything the
# caller prepended, so a stub cannot be reached by PATH alone. Empty = skip.
CAFFEINATE_BIN="${FIXALL_CAFFEINATE-caffeinate}"
CAFFEINATE_PID=""
if [ -n "$CAFFEINATE_BIN" ] && command -v "$CAFFEINATE_BIN" >/dev/null 2>&1; then
  "$CAFFEINATE_BIN" -i -m -w "$CLAUDE_PID" &
  CAFFEINATE_PID=$!
elif [ -n "$CAFFEINATE_BIN" ]; then
  echo "  ⚠️  no caffeinate at $CAFFEINATE_BIN — idle sleep may kill this run"
fi

watch_run() {
  sleep $((MAX_MINUTES * 60)) &
  local sleeper=$!
  trap 'kill "$sleeper" 2>/dev/null; exit 0' TERM INT
  wait "$sleeper"
  touch "$ACTIVE_RUN/watchdog-fired"
  stop_run
}
watch_run &
WATCHDOG_PID=$!

wait "$CLAUDE_PID"
STATUS=$?
[ "$INTERRUPTED" -eq 0 ] || { wait "$CLAUDE_PID" 2>/dev/null; STATUS=143; }
trap 'exit 143' INT TERM
if [ -n "$CAFFEINATE_PID" ]; then
  kill "$CAFFEINATE_PID" 2>/dev/null || true
fi
# The session is over: stop renewing before its claims are released below (ADEV-470).
[ -z "$HEARTBEAT_PID" ] || kill ${=HEARTBEAT_PID} 2>/dev/null || true
HEARTBEAT_PID=""
if [ ! -f "$ACTIVE_RUN/watchdog-fired" ]; then
  kill "$WATCHDOG_PID" 2>/dev/null
fi
wait "$WATCHDOG_PID" 2>/dev/null
if [ -f "$ACTIVE_RUN/watchdog-fired" ] && [ "$STATUS" -lt 128 ]; then
  STATUS=143
fi
cat "$RUN_OUT" 2>/dev/null
RUN_VERDICT=$(grep -E '^RESULT: ' "$RUN_OUT" 2>/dev/null | tail -1)

# The other half of AITD-426. `claude -p` exiting 0 is not enough: the 17:30 run
# exited 0 with four files still uncommitted, so this recorded OK, the wake keys
# were marked seen rather than struck, and the stall was left to be INFERRED from
# the next tick's skip 30 minutes later. A run that hands back a dirty tree has
# not finished, and saying so here makes it visible at the moment it happens.
#
# Only when the guards confirmed the tree was clean going in — under FIXALL_FORCE
# it may have been dirty all along, and blaming the run for that would be a lie.
#
# And the tree is then PUT BACK, whatever the exit. Reporting the mess was half a
# fix: the next tick still skipped on it until a human came. astrid-web's loop
# wedged that way twice on 2026-09-27 (AWTD-1024, AWTD-1025 — the second killed by
# the watchdog mid-task). So uncommitted work is saved as a WIP commit on the task
# branch — or a wip/ branch, never main — marked UNFINISHED so nobody ships it;
# any branch the run is left on is pushed so the work is reviewable; and HEAD goes
# back to main so the next tick can run. --no-verify because the work is by
# definition unverified. Same guard as above: under FIXALL_FORCE the tree may have
# held someone's work before the run, and that is not the loop's to commit.
LEFT_DIRTY=""
SAVED_BRANCH=""
RESTORE_FAILED=0
if [ "$GUARDS_CONFIRMED_CLEAN" -eq 1 ]; then
  if ! restore_checkout; then
    RESTORE_FAILED=1
    [ "$STATUS" -ne 0 ] || STATUS=92
  fi
  [ -z "$LEFT_DIRTY" ] || [ "$STATUS" -ne 0 ] || STATUS=90
fi

# A run that SAYS it failed has failed, whatever it exits (AITD-440). On
# 2026-09-27 08:30 the astrid MCP server timed out at session start; the session
# wrote "RESULT: FAILED — … never read the queue" and `claude -p` exited 0 anyway,
# so this loop printed RESULT: OK under it, marked the wake keys seen instead of
# striking them, and told the board nothing. Only the LAST RESULT: line counts —
# fixall.md makes it the run's closing verdict. After the dirty-tree check, so
# a run that did both is reported as the stall it causes.
REPORTED_FAILED=""
if [ "$STATUS" -eq 0 ] && [[ "$RUN_VERDICT" == "RESULT: FAILED"* ]]; then
  REPORTED_FAILED="${RUN_VERDICT#RESULT: FAILED}"
  REPORTED_FAILED="${REPORTED_FAILED# — }"
  [ -n "$REPORTED_FAILED" ] || REPORTED_FAILED="no reason given"
  STATUS=91
fi

# Record completion before any bookkeeping: after a reboot the same outcome and
# exact keys must be used. If recovery fails, do not acknowledge anything yet.
OUTCOME=failed
[ "$STATUS" -ne 0 ] || OUTCOME=finished
if ! printf '%s\n' "$OUTCOME" > "$ACTIVE_RUN/outcome" \
   || [ "$RESTORE_FAILED" -ne 0 ] || ! finalize_run; then
  post_to_list "**Scheduled /fixall bookkeeping failed** — its claims, output and wake keys remain in \`$ACTIVE_RUN\`. The next tick retries recovery before starting any new agent; no successful wake acknowledgement was recorded."
  echo "RESULT: FAILED — post-run recovery incomplete; durable state retained"
  exit 1
fi

if [ "$STATUS" -eq 0 ]; then
  echo "RESULT: OK — run finished (see the tasks for what changed)"
  exit 0
fi

# A run that died cannot write its own completion comment, and this is precisely
# the outcome worth hearing about, so the wrapper says it on the board itself.
if [ -n "$LEFT_DIRTY" ] && [ "$STATUS" -eq 90 ]; then
  REASON="run left the tree dirty"
  post_to_list "## Scheduled /fixall left work uncommitted

The run exited cleanly but handed back a dirty tree, which is not a finished run (AITD-426). ${SAVED_BRANCH:+The work is saved as an unverified WIP commit on \`$SAVED_BRANCH\` and the loop is back on main — pick the task up from that branch.}

Uncommitted at the end of the run:

\`\`\`
$(echo "$LEFT_DIRTY" | head -20)
\`\`\`

Log: \`~/Library/Logs/astrid-fixall.log\`"
  echo "RESULT: FAILED — $REASON"
  exit 1
fi

if [ -n "$REPORTED_FAILED" ]; then
  post_to_list "**Scheduled /fixall did not finish** — the run reported FAILED although it exited 0:

> $REPORTED_FAILED

Its wake items got a strike rather than being marked seen, so the next tick tries again. Log: \`~/Library/Logs/astrid-fixall.log\`"
  echo "RESULT: FAILED — run reported: $REPORTED_FAILED"
  exit 1
fi

if [ "$INTERRUPTED" -ne 0 ]; then
  REASON="launcher interrupted (signal $((STATUS - 128)))"
elif [ "$STATUS" -ge 128 ]; then
  REASON="killed after ${MAX_MINUTES}m watchdog timeout (signal $((STATUS - 128)))"
else
  REASON="claude exited $STATUS"
fi
if [ -n "$SAVED_BRANCH" ]; then
  SAVED_NOTE="Its unfinished work is saved on \`$SAVED_BRANCH\` (WIP, unverified)."
else
  SAVED_NOTE="Nothing was pushed by this run."
fi
post_to_list "**Scheduled /fixall did not finish** — $REASON. $SAVED_NOTE Log: ~/Library/Logs/astrid-fixall.log"
echo "RESULT: FAILED — $REASON"
exit 1
