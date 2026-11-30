#!/bin/bash
# Work a spilled astrid-web task in a worktree a scheduled /fixall run can reach (ADEV-489).
#
#   scripts/web/worktree.sh start  <slug>             # fresh origin/main -> branch agent/claude-code/<slug>
#   scripts/web/worktree.sh path   <slug>             # where it is (edit files there)
#   scripts/web/worktree.sh run    <slug> npm ci      # npm, npx, git or gh, run inside it
#   scripts/web/worktree.sh gate   <slug>             # astrid-web's predeploy
#   scripts/web/worktree.sh finish <slug>             # remove the worktree (and its branch, once pushed)
#
# The astrid-web twin of scripts/core/worktree.sh, for the same reason: the run may only edit
# inside the folders it was started with, so every worktree lives under ../astrid-web-worktrees,
# which scripts/fixall-loop.sh adds before the run, and every command in one goes through this
# allowlisted entry point. Jon approved the folder and the rule on ADEV-489 (2026-11-30).
#
# Not web's own `npm run work:start`: that makes ../www-task-<slug> (a folder the run was not
# started with), opens an editor, and copies .env.local, which points at the shared database.
# A spilled task needs none of that.
#
# Env: ASTRID_WEB_DIR (default ../astrid-web), ASTRID_WEB_WORKTREES (default <web>-worktrees).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WEB="${ASTRID_WEB_DIR:-$(dirname "$ROOT")/astrid-web}"
TREES="${ASTRID_WEB_WORKTREES:-${WEB%/}-worktrees}"

usage() { sed -n '4,8p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "RESULT: FAILED — $*" >&2; exit 1; }

ACTION="${1:-}"; SLUG="${2:-}"
[ -n "$ACTION" ] && [ -n "$SLUG" ] || usage
# Capitals are allowed: web's branches are named <KEY>-<slug>, as in ADEV-476-thing.
[[ "$SLUG" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || fail "a slug is letters, digits and dashes (got '$SLUG')"
shift 2
TREE="$TREES/$SLUG"
BRANCH="agent/claude-code/$SLUG"

[ -d "$WEB/.git" ] || [ -f "$WEB/.git" ] || fail "no astrid-web checkout at $WEB (set ASTRID_WEB_DIR)"
need_tree() { [ -d "$TREE" ] || fail "no worktree for '$SLUG' — run: scripts/web/worktree.sh start $SLUG"; }

case "$ACTION" in
  start)
    [ -e "$TREE" ] && fail "$TREE already exists — finish it first, or pick another slug"
    mkdir -p "$TREES" || fail "could not create $TREES"
    # Never check out or edit the shared checkout: the loops run their tooling from it.
    git -C "$WEB" fetch -q origin || fail "could not fetch astrid-web's origin"
    git -C "$WEB" worktree add -q --no-track "$TREE" -b "$BRANCH" origin/main || fail "could not add the worktree"
    echo "RESULT: OK — $TREE on $BRANCH at $(git -C "$TREE" log -1 --format='%h %s')"
    ;;
  path)
    need_tree
    echo "$TREE"
    ;;
  run)
    need_tree
    case "${1:-}" in
      npm|npx|git|gh) ;;
      *) fail "run takes npm, npx, git or gh (got '${1:-nothing}')" ;;
    esac
    cd "$TREE" && exec "$@"
    ;;
  gate)
    need_tree
    [ -d "$TREE/node_modules" ] || fail "install first: scripts/web/worktree.sh run $SLUG npm ci"
    cd "$TREE" || fail "could not enter $TREE"
    npm run predeploy || fail "web gate: \`npm run predeploy\` (in $TREE)"
    echo "RESULT: OK — web gate green in $TREE"
    ;;
  finish)
    need_tree
    git -C "$WEB" worktree remove "$TREE" || fail "worktree has uncommitted changes — commit or discard them, then finish"
    # Only a branch some remote already has: an unpushed one may hold the only copy of the work.
    if [ -n "$(git -C "$WEB" branch -r --contains "$BRANCH" 2>/dev/null)" ]; then
      git -C "$WEB" branch -q -D "$BRANCH"
      echo "RESULT: OK — removed $TREE and $BRANCH"
    else
      echo "RESULT: OK — removed $TREE; kept $BRANCH, which no remote has"
    fi
    ;;
  *) usage ;;
esac
