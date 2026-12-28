#!/bin/bash
#
# monkey-weekly.sh — the unattended weekly run: both platforms, then a digest.
#
# Kept separate from monkey-test.sh so the interactive script stays a single-purpose thing you
# can point at one platform. This one is what a scheduler calls.
#
#   ./scripts/monkey-weekly.sh                 # both platforms, 200 actions each
#   ./scripts/monkey-weekly.sh --actions 500
#
# To schedule it, render and install the launchd job — the installer fills in this
# checkout's path, so there is nothing to edit by hand:
#   ./scripts/launchd/install.sh cc.astrid.monkey.weekly
#
# The digest lands in build/monkey/weekly-<date>.md and the last line is RESULT:, so a scheduler
# (or a person skimming) can tell what happened without reading the logs.
#
# The result goes to the board, not just a file (AITD-530): the RESULT line and each platform's
# "after dropping noise" block are posted to the iOS list's Astrid chat, the same channel /fixall
# reports to, and a platform that did not survive files an Astrid task (one per platform; a
# repeat while it is still open is refused by the filer). A HARNESS result — locked screen —
# posts but files nothing: it is a fact about the machine, not the app. For four weeks the
# digests landed in build/monkey/ and nobody read them. ASTRID_MONKEY_NO_POST=1 keeps a run local.
#
# Each platform's last successful run is kept in build/monkey/last-success-<target>.txt (ADEV-447,
# AITD-295). A run that fails or cannot run says since when — "Mac monkey has not run successfully
# since …" — in the terminal, the digest, the board post and a macOS notification. The Mac half
# needs developer mode and automation mode (docs/XCODE_SETUP.md); when either lapsed it failed
# week after week and each digest read like a one-off.
#
# The seed varies by week ON PURPOSE. A fixed seed would walk the same path every time and stop
# finding anything new after the first run; the week number is written into the digest so any
# run can be replayed exactly with `--seed`.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"

# Record one platform's outcome in <dir>: a pass (rc 0) stamps last-success-<target>.txt and prints
# nothing; anything else — a failure or a HARNESS exit — prints the note naming the last success.
# `monkey-weekly.sh --record <ios|mac> <rc> <dir>` runs only this, for scripts/test-monkey-verdict.sh.
record_run() {
  local target="$1" rc="$2" dir="$3" name stamp
  local file="$dir/last-success-$target.txt"
  if [ "$rc" -eq 0 ]; then
    date -u +"%Y-%m-%dT%H:%M:%SZ" > "$file"
    return 0
  fi
  case "$target" in ios) name="iOS" ;; mac) name="Mac" ;; *) name="$target" ;; esac
  if [ -s "$file" ]; then
    stamp=$(cat "$file")
    echo "$name monkey has not run successfully since $stamp."
  else
    echo "$name monkey has not run successfully since this schedule began (no successful run recorded)."
  fi
}

if [ "${1:-}" = "--record" ]; then
  mkdir -p "${4:?dir}"
  record_run "${2:?target}" "${3:?rc}" "$4"
  exit 0
fi

ORIGINAL_ARGS=("$@")
ACTIONS=200
while [ $# -gt 0 ]; do
  case "$1" in
    --actions) ACTIONS="${2:-200}"; shift ;;
    *) echo "RESULT: FAILED — unknown option \"$1\""; exit 2 ;;
  esac
  shift
done

# One unattended run per machine (ADEV-471, web ADEV-450). The monkey is unattended and heavy
# (a simulator and a Mac UI run back to back), the same load the lock keeps from piling onto a
# scheduled /fixall run's predeploy. Being weekly, it WAITS for the lock rather than skipping at
# once: a skipped week is a week with no monkey. MONKEY_LOCK_WAIT_MINUTES bounds the wait.
TSX="${FIXALL_TSX:-${ASTRID_WEB_DIR:-$ROOT/../astrid-web}/node_modules/.bin/tsx}"
SESSION_SCRIPT="${ASTRID_WEB_DIR:-$ROOT/../astrid-web}/scripts/fixall-session.ts"
LOCK_WAIT_MINUTES="${MONKEY_LOCK_WAIT_MINUTES:-120}"
if [ -n "${MONKEY_TREE_UPDATED:-}" ] && [ -x "$TSX" ]; then
  # Re-started below on updated code: exec keeps the pid, so the lock is still this run's.
  trap '"$TSX" "$SESSION_SCRIPT" release --machine --pid $$ >/dev/null 2>&1' EXIT
elif [ -x "$TSX" ]; then
  waited=0
  while :; do
    set +e
    "$TSX" "$SESSION_SCRIPT" acquire --machine --pid $$ --harness monkey >/dev/null 2>&1
    lock=$?
    set -e
    [ "$lock" -eq 0 ] && break
    if [ "$lock" -ne 2 ]; then
      echo "RESULT: FAILED — could not take the machine lock (exit $lock)"
      exit 1
    fi
    if [ "$waited" -ge "$LOCK_WAIT_MINUTES" ]; then
      echo "RESULT: SKIPPED — another unattended run held this machine for ${LOCK_WAIT_MINUTES}m"
      exit 0
    fi
    sleep 60
    waited=$((waited + 1))
  done
  trap '"$TSX" "$SESSION_SCRIPT" release --machine --pid $$ >/dev/null 2>&1' EXIT
else
  echo "  ⚠️  no tsx at $TSX — running without the machine lock"
fi

# Test current code (ADEV-1390). The job used to run in the interactive checkout, which was 497
# commits behind main in 2026-W53, so it re-filed a false red that main had fixed a week before.
# Now the launchd job runs in the loop's tree, and a clean tree on its main branch is brought up to
# origin/main, after the lock, so no scheduled run is using it. Any other tree is left alone, and
# the digest and board post say how far behind it is.
tgit() { git -C "$ROOT" -c core.fsmonitor=false "$@"; }
if [ -z "${MONKEY_TREE_UPDATED:-}" ]; then
  GIT_TERMINAL_PROMPT=0 tgit fetch -q origin main 2>/dev/null \
    || echo "  ⚠️  could not fetch origin/main — running on what this checkout has"
  before=$(tgit rev-parse HEAD)
  case "$(tgit symbolic-ref -q --short HEAD || true)" in
    main|"${FIXALL_LOOP_BRANCH:-fixall-loop}")
      [ -n "$(tgit status --porcelain)" ] || tgit merge -q --ff-only origin/main 2>/dev/null || true ;;
  esac
  # Restart on the updated copy: bash has this file open and would finish on the old one.
  if [ "$(tgit rev-parse HEAD)" != "$before" ]; then
    MONKEY_TREE_UPDATED=1 exec "$ROOT/scripts/monkey-weekly.sh" ${ORIGINAL_ARGS[@]+"${ORIGINAL_ARGS[@]}"}
  fi
fi
CODE="Code: \`$(tgit rev-parse --short HEAD)\`"
BEHIND=$(tgit rev-list --count HEAD..origin/main 2>/dev/null || echo 0)
[ "$BEHIND" = 0 ] || CODE+=" — **$BEHIND commit(s) behind origin/main**, so this may report bugs already fixed"

WEEK=$(date +%Y-W%V)
SEED=$(date +%Y%V)          # same every day within a week, different next week
DIGEST="$ROOT/build/monkey/weekly-$WEEK.md"
mkdir -p "$ROOT/build/monkey"

{
  echo "# Monkey run — $WEEK"
  echo ""
  echo "Seed \`$SEED\`, $ACTIONS actions per platform. Replay any of this with:"
  echo '```'
  echo "./scripts/monkey-test.sh <ios|mac> --actions $ACTIONS --seed $SEED"
  echo '```'
  echo ""
  echo "$CODE"
  echo ""
} > "$DIGEST"

WEB="$ROOT/../astrid-web"
IOS_LIST_ID="aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36"
POST=""          # the board message, built per platform below

# Lines a person should read: the "after dropping noise" block plus the yes/no counts.
findings_excerpt() {
  # A run that stopped before its sweep has no findings file. That must not end this script under
  # `set -e`, before the other platform and the board post (ADEV-1390).
  sed -n '/after dropping known test-environment noise:/,$p' "$1" 2>/dev/null | head -20 | cut -c1-200 || true
}

OVERALL="ok"
for target in ios mac; do
  echo "=== $target ==="
  set +e
  ./scripts/monkey-test.sh "$target" --actions "$ACTIONS" --seed "$SEED" 2>&1 \
    | tee "$ROOT/build/monkey/weekly-run-$target.log" | tail -40
  rc=${PIPESTATUS[0]}
  set -e
  case "$rc" in
    0) status="Survived $ACTIONS random actions."
       # An iOS run that could not sign in survived only the signed-out app (ADEV-447).
       if grep -q "^RESULT: OK (OFFLINE" "$ROOT/build/monkey/weekly-run-$target.log" 2>/dev/null; then
         status="Survived $ACTIONS random actions **OFFLINE** — the signed-in paths were not stressed."
       fi ;;
    3) # The run's own RESULT line says why (locked screen, no simulator, developer mode off).
       why=$(grep -m1 "^RESULT: HARNESS — " "$ROOT/build/monkey/weekly-run-$target.log" 2>/dev/null | sed 's/^RESULT: HARNESS — //')
       status="**HARNESS** — could not run (${why:-locked screen?}); says nothing about the app."
       [ "$OVERALL" = "failed" ] || OVERALL="harness" ;;
    *) status="**FAILED** — see \`build/monkey/monkey-$target.log\`."
       OVERALL="failed" ;;
  esac

  since=$(record_run "$target" "$rc" "$ROOT/build/monkey")
  if [ -n "$since" ]; then
    status+=" **$since**"
    echo "WARNING: $since"
    osascript -e "display notification \"$since\" with title \"Astrid weekly monkey\"" >/dev/null 2>&1 || true
  fi

  # A HARNESS exit stops before the sweep, so its findings file is last week's: leave it out.
  excerpt=""
  [ "$rc" -eq 3 ] || excerpt=$(findings_excerpt "$ROOT/build/monkey/findings-$target.txt")
  POST+="## $target"$'\n'"$status"$'\n'
  [ -z "$excerpt" ] || POST+=$'```\n'"$excerpt"$'\n```\n'

  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ] && [ -z "${ASTRID_MONKEY_NO_POST:-}" ] && [ -d "$WEB" ]; then
    (cd "$WEB" && npx tsx scripts/file-ios-task.ts \
      "Weekly monkey: the $target app did not survive the random run" \
      "The weekly monkey ($WEEK, seed $SEED, $ACTIONS actions) reported FAILED on $target. Replay: \`./scripts/monkey-test.sh $target --actions $ACTIONS --seed $SEED\`. Log: \`build/monkey/monkey-$target.log\` on the Mac that ran it. $CODE."$'\n\n```\n'"$excerpt"$'\n```' \
      -p 2) || echo "  (could not file the task — see above)"
  fi

  {
    echo "## $target"
    echo ""
    echo "$status"
    echo ""
    echo '```'
    if [ "$rc" -eq 3 ]; then echo "(not run)"; else cat "$ROOT/build/monkey/findings-$target.txt" 2>/dev/null || echo "(no findings file)"; fi
    echo '```'
    echo ""
  } >> "$DIGEST"
done

echo ""
echo "Digest: $DIGEST"
case "$OVERALL" in
  ok)      RESULT="RESULT: OK — both platforms survived. Read $DIGEST for what the apps logged." ;;
  harness) RESULT="RESULT: HARNESS — a platform could not run (see $DIGEST for why); the rest survived." ;;
  *)       RESULT="RESULT: FAILED — at least one platform did not survive. Read $DIGEST." ;;
esac

if [ -z "${ASTRID_MONKEY_NO_POST:-}" ] && [ -d "$WEB" ]; then
  (cd "$WEB" && npx tsx scripts/post-list-message.ts "$IOS_LIST_ID" \
    "# Weekly monkey — $WEEK"$'\n'"${RESULT%% Read *}"$'\n\n'"Seed \`$SEED\`, $ACTIONS actions per platform. $CODE."$'\n\n'"$POST") \
    || echo "  (could not post to the board — see above)"
fi

echo "$RESULT"
