#!/bin/bash
#
# test-uitest-session.sh — the per-run test-account mint must work where there is no .env.local.
#
# ADEV-117: once the self-hosted runner came back, the Mac UI job died before a single test with
# `uitest-session.sh: line 52: env_flag[@]: unbound variable`. CI has no astrid-web/.env.local
# (its secrets arrive as environment), so `env_flag` stayed an empty array, and macOS's
# /bin/bash 3.2 treats "${empty[@]}" as unbound under `set -u` — which run-mac-tests.sh sets.
# Every local run has the file, so no local gate ever took that branch.
#
# Runs the real helper under /bin/bash with `set -u`, against a fake npx.
set -u
cd "$(dirname "$0")/.."
REPO="$PWD"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/uitest-session.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/web"
cat > "$tmp/bin/npx" <<'EOF'
#!/bin/bash
echo "npx $*"
EOF
chmod +x "$tmp/bin/npx"

run_mint() {
  PATH="$tmp/bin:$PATH" /bin/bash -c '
    set -euo pipefail
    PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"
    source "$1/scripts/lib/uitest-session.sh"
    uitest_account --run gha-1-1
  ' _ "$REPO" "$tmp/web" 2>&1
}

fail=0

out="$(run_mint)"; status=$?
if [ "$status" -ne 0 ] || [[ "$out" != "npx tsx scripts/uitest-account.ts --run gha-1-1" ]]; then
  echo "✗ without .env.local (CI) the mint must run tsx with no --env-file; got ($status): $out"
  fail=1
fi

touch "$tmp/web/.env.local"
out="$(run_mint)"; status=$?
if [ "$status" -ne 0 ] || [[ "$out" != "npx tsx --env-file=.env.local scripts/uitest-account.ts --run gha-1-1" ]]; then
  echo "✗ with .env.local the mint must pass --env-file; got ($status): $out"
  fail=1
fi

# ADEV-984: `ASTRID_KEYBOARD_CHECK=1` (scripts/keyboard-check.sh) writes `keyboardCheck`, and
# nothing else does — WebKeyboardCheckUITests skips in every run without it.
write_session() {
  PATH="$tmp/bin:$PATH" ASTRID_UITEST_COOKIE="name=value" /bin/bash -c '
    set -euo pipefail
    PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"; SESSION_PLIST="$3"
    source "$1/scripts/lib/uitest-session.sh"
    write_uitest_session >/dev/null
  ' _ "$REPO" "$tmp/web" "$tmp/session.plist" 2>&1
}
read_keyboard_check() {
  plutil -extract keyboardCheck raw -o - "$tmp/session.plist" 2>/dev/null || echo absent
}

out="$(ASTRID_KEYBOARD_CHECK=1 write_session)"; status=$?
if [ "$status" -ne 0 ] || [[ "$(read_keyboard_check)" != "true" ]]; then
  echo "✗ ASTRID_KEYBOARD_CHECK=1 must write keyboardCheck=true; got ($status): $out / $(read_keyboard_check)"
  fail=1
fi
out="$(ASTRID_KEYBOARD_CHECK= write_session)"; status=$?
if [ "$status" -ne 0 ] || [[ "$(read_keyboard_check)" != "absent" ]]; then
  echo "✗ without ASTRID_KEYBOARD_CHECK the session must carry no keyboardCheck; got ($status): $(read_keyboard_check)"
  fail=1
fi

# ADEV-1018: the same for `ASTRID_PARITY_CHECK=1` (scripts/parity-check.sh) and `parityCheck`.
read_parity_check() {
  plutil -extract parityCheck raw -o - "$tmp/session.plist" 2>/dev/null || echo absent
}
out="$(ASTRID_PARITY_CHECK=1 write_session)"; status=$?
if [ "$status" -ne 0 ] || [[ "$(read_parity_check)" != "true" ]] || [[ "$(read_keyboard_check)" != "absent" ]]; then
  echo "✗ ASTRID_PARITY_CHECK=1 must write parityCheck=true and no keyboardCheck; got ($status): $out / $(read_parity_check) / $(read_keyboard_check)"
  fail=1
fi
out="$(ASTRID_PARITY_CHECK= write_session)"; status=$?
if [ "$status" -ne 0 ] || [[ "$(read_parity_check)" != "absent" ]]; then
  echo "✗ without ASTRID_PARITY_CHECK the session must carry no parityCheck; got ($status): $(read_parity_check)"
  fail=1
fi

# ADEV-1140: stdout carries the mint's one JSON document. astrid-web's logger writes to stdout
# unless LOG_TO_STDERR=1, and it warns when a stale run cannot be deleted, so that warning would
# make a good mint unreadable. This fake logs the way the real one does.
cat > "$tmp/bin/npx" <<'EOF'
#!/bin/bash
if [ "${LOG_TO_STDERR:-}" = 1 ]; then echo "WARN: Could not reap stale UI-test run" >&2
else echo "WARN: Could not reap stale UI-test run"; fi
echo '{"cookie":"name=minted","fixtures":{"a":1}}'
EOF
rm -f "$tmp/session.plist"
out="$(PATH="$tmp/bin:$PATH" ASTRID_UITEST_COOKIE= /bin/bash -c '
  set -euo pipefail
  PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"; SESSION_PLIST="$3"
  source "$1/scripts/lib/uitest-session.sh"
  write_uitest_session
' _ "$REPO" "$tmp/web" "$tmp/session.plist" 2>&1)"; status=$?
if [ "$status" -ne 0 ] || [[ "$(plutil -extract sessionCookie raw -o - "$tmp/session.plist" 2>/dev/null)" != "name=minted" ]]; then
  echo "✗ a warning from the mint must not spoil its JSON; got ($status): $out"
  fail=1
fi

# ADEV-1643: a run gets a second account, which owns the project a list test needs somebody else to
# own. The capture runs do not, and both accounts are deleted at the end.
cat > "$tmp/bin/npx" <<EOF
#!/bin/bash
echo "\$*" >> "$tmp/npx.log"
echo '{"cookie":"name='"\${@: -1}"'","fixtures":{"a":1}}'
EOF
mint_and_clean() {
  : > "$tmp/npx.log"
  PATH="$tmp/bin:$PATH" ASTRID_UITEST_COOKIE= ASTRID_UITEST_RUN_ID=run1 /bin/bash -c '
    set -euo pipefail
    PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"; SESSION_PLIST="$3"
    source "$1/scripts/lib/uitest-session.sh"
    write_uitest_session >/dev/null
    plutil -extract neighbourCookie raw -o - "$SESSION_PLIST" 2>/dev/null || echo absent
    cleanup_uitest_session
  ' _ "$REPO" "$tmp/web" "$tmp/session.plist" 2>&1
}
out="$(ASTRID_PARITY_CHECK= ASTRID_KEYBOARD_CHECK= mint_and_clean)"; status=$?
if [ "$status" -ne 0 ] || [[ "$out" != "name=run1-b" ]] \
  || ! grep -q -- "--delete-run run1-b" "$tmp/npx.log" || ! grep -q -- "--delete-run run1$" "$tmp/npx.log"; then
  echo "✗ ADEV-1643: a run must mint a second account and delete both; got ($status): $out / $(cat "$tmp/npx.log")"
  fail=1
fi
out="$(ASTRID_PARITY_CHECK=1 mint_and_clean)"; status=$?
if [ "$status" -ne 0 ] || [[ "$out" != "absent" ]] || grep -q "run1-b" "$tmp/npx.log"; then
  echo "✗ ADEV-1643: a parity run must mint one account; got ($status): $out"
  fail=1
fi

# ADEV-1140: from 2026-12-06 to 12-23 every CI mint failed and the log never said why. The helper
# printed the last 5 lines of the error, and Prisma's name, code and message come first.
cat > "$tmp/bin/npx" <<'EOF'
#!/bin/bash
echo "uitest-account failed: PrismaClientKnownRequestError: MINT-REASON" >&2
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "  detail $i" >&2; done
echo "}" >&2
exit 1
EOF
out="$(PATH="$tmp/bin:$PATH" ASTRID_UITEST_COOKIE= /bin/bash -c '
  set -euo pipefail
  PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"; SESSION_PLIST="$3"
  source "$1/scripts/lib/uitest-session.sh"
  write_uitest_session
' _ "$REPO" "$tmp/web" "$tmp/session.plist" 2>&1)"; status=$?
if [ "$status" -ne 1 ] || [[ "$out" != *"MINT-REASON"* ]]; then
  echo "✗ a failed mint must stop the run and print why; got ($status): $out"
  fail=1
fi

# ADEV-1390: the monkey runs offline without a session, so a failed mint must return to it, still
# saying why. It minted by its own older route, which this Mac has no credentials for any more, so
# every run was offline.
out="$(PATH="$tmp/bin:$PATH" ASTRID_UITEST_COOKIE= /bin/bash -c '
  set -euo pipefail
  PROJECT_DIR="$1"; ASTRID_WEB_DIR="$2"; SESSION_PLIST="$3"
  source "$1/scripts/lib/uitest-session.sh"
  ASTRID_UITEST_SESSION_OPTIONAL=1 write_uitest_session || echo "WENT-ON"
' _ "$REPO" "$tmp/web" "$tmp/session.plist" 2>&1)"; status=$?
if [ "$status" -ne 0 ] || [[ "$out" != *"MINT-REASON"* || "$out" != *"WENT-ON"* ]] || [ -e "$tmp/session.plist" ]; then
  echo "✗ ADEV-1390: with an optional session a failed mint must return, not exit; got ($status): $out"
  fail=1
fi
if ! grep -q "lib/uitest-session.sh" scripts/monkey-test.sh || grep -q "uitest-account.ts" scripts/monkey-test.sh; then
  echo "✗ ADEV-1390: monkey-test.sh must mint through lib/uitest-session.sh, not a route of its own"
  fail=1
fi

[ "$fail" -eq 0 ] || exit 1
echo "✓ uitest-session: the mint runs with and without .env.local under set -u; keyboardCheck and parityCheck only when asked; a failed mint says why"
