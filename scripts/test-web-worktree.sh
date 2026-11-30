#!/bin/bash
# test-web-worktree.sh — pins scripts/web/worktree.sh against a throwaway repository (ADEV-489).
#
# The astrid-web twin of test-core-worktree.sh: the worktree lands under the folder the loop adds
# before the run, `run` passes only npm, npx, git and gh, and nothing secret is copied in.
set -u
cd "$(dirname "$0")/.."
SCRIPT="$PWD/scripts/web/worktree.sh"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/astrid-web-worktree-test.XXXXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "✗ $1"; [ -n "${2:-}" ] && echo "    $2"; }
check() { if [ "$2" = "$3" ]; then ok; else bad "ADEV-489: $1" "expected '$3', got '$2'"; fi; }

# An "origin" with a predeploy script that says where it ran, and the shared checkout cloned from
# it, holding the secrets file the real one holds.
git init -q -b main "$TMP/origin"
echo '{"name":"w","scripts":{"predeploy":"git rev-parse --abbrev-ref HEAD > gate.out"}}' > "$TMP/origin/package.json"
printf 'gate.out\n.env.local\n' > "$TMP/origin/.gitignore"
git -C "$TMP/origin" add -A
git -C "$TMP/origin" -c user.name=t -c user.email=t@t commit -q -m first
git clone -q "$TMP/origin" "$TMP/astrid-web"
echo "SECRET=1" > "$TMP/astrid-web/.env.local"
export ASTRID_WEB_DIR="$TMP/astrid-web"
unset ASTRID_WEB_WORKTREES
TREES="$TMP/astrid-web-worktrees"

out=$("$SCRIPT" start ADEV-1-thing 2>&1); check "start succeeds" "$?" 0
case "$out" in "RESULT: OK — $TREES/ADEV-1-thing on agent/claude-code/ADEV-1-thing"*) ok ;; *) bad "start says where and on which branch" "$out" ;; esac
check "the worktree is under the one added folder" "$("$SCRIPT" path ADEV-1-thing)" "$TREES/ADEV-1-thing"
check "the shared checkout stays on its own branch" "$(git -C "$TMP/astrid-web" rev-parse --abbrev-ref HEAD)" main
[ ! -e "$TREES/ADEV-1-thing/.env.local" ] && ok || bad "start copies no .env.local"

check "run goes inside the worktree" "$("$SCRIPT" run ADEV-1-thing git rev-parse --abbrev-ref HEAD)" "agent/claude-code/ADEV-1-thing"
for word in rm sh bash env node cargo; do
  "$SCRIPT" run ADEV-1-thing "$word" -c true >/dev/null 2>&1; check "run refuses $word" "$?" 1
done
"$SCRIPT" start ADEV-1-thing >/dev/null 2>&1; check "start refuses a slug in use" "$?" 1
for slug in "Bad Slug" "../escape" "a/b" "-x"; do
  "$SCRIPT" start "$slug" >/dev/null 2>&1; check "start refuses the slug '$slug'" "$?" 1
done
"$SCRIPT" run nope git status >/dev/null 2>&1; check "run needs a started worktree" "$?" 1

out=$("$SCRIPT" gate ADEV-1-thing 2>&1); check "gate refuses before npm ci" "$?" 1
mkdir "$TREES/ADEV-1-thing/node_modules"; echo node_modules >> "$TMP/astrid-web/.git/info/exclude"
out=$("$SCRIPT" gate ADEV-1-thing 2>&1); check "gate succeeds" "$?" 0
check "gate runs the web predeploy in the worktree" "$(cat "$TREES/ADEV-1-thing/gate.out" 2>/dev/null)" "agent/claude-code/ADEV-1-thing"

# A commit no remote has stays reachable: finish removes the tree and keeps the branch.
git -C "$TREES/ADEV-1-thing" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
touch "$TREES/ADEV-1-thing/left.txt"
"$SCRIPT" finish ADEV-1-thing >/dev/null 2>&1; check "finish refuses uncommitted work" "$?" 1
rm "$TREES/ADEV-1-thing/left.txt"
"$SCRIPT" finish ADEV-1-thing >/dev/null 2>&1; check "finish succeeds when clean" "$?" 0
[ ! -e "$TREES/ADEV-1-thing" ] && ok || bad "finish removes the worktree"
check "finish keeps a branch that was never pushed" "$(git -C "$TMP/astrid-web" branch --list 'agent/*' --format='%(refname:short)')" "agent/claude-code/ADEV-1-thing"
"$SCRIPT" start adev-2 >/dev/null 2>&1
"$SCRIPT" finish adev-2 >/dev/null 2>&1
check "finish removes a branch the remote already has" "$(git -C "$TMP/astrid-web" branch --list 'agent/claude-code/adev-2')" ""

echo ""
if [ "$FAIL" = 0 ]; then echo "✓ web-worktree: $PASS checks passed"; exit 0; fi
echo "✗ web-worktree: $FAIL failed, $PASS passed"; exit 1
