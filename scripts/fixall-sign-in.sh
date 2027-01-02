#!/bin/zsh
# fixall-sign-in.sh — save the long-lived Claude Code sign-in the scheduled runs use (ADEV-1719).
#
#   claude setup-token          # makes one, good for a year; copy what it prints
#   npm run fixall:sign-in      # asks for it, tries it, saves it
#   npm run fixall:sign-in -- status    # is one saved, and until when
#   npm run fixall:sign-in -- remove    # go back to the Mac's own sign-in
#
# The value is typed at a hidden prompt and never printed. See lib/claude-sign-in.sh.
set -u
umask 077
source "${0:A:h}/lib/claude-sign-in.sh"
CLAUDE="${CLAUDE_BIN:-$HOME/.local/bin/claude}"
fail() { print -r -- "RESULT: FAILED — $*"; exit 1; }

case "${1:-save}" in
  status)
    if claude_sign_in_load; then
      echo "RESULT: OK — saved, about $(claude_sign_in_days_left) days left"
    else
      echo "RESULT: OK — ${CLAUDE_SIGN_IN_NOTE:-none saved; the scheduled runs use this Mac's own sign-in}"
    fi
    exit 0 ;;
  remove)
    rm -f -- "$CLAUDE_SIGN_IN_FILE" "$CLAUDE_SIGN_IN_DIR/warned" || fail "could not remove it"
    echo "RESULT: OK — removed; the scheduled runs use this Mac's own sign-in"
    exit 0 ;;
  save) ;;
  *) fail "unknown command: $1 (save, status or remove)" ;;
esac

[ -x "$CLAUDE" ] || fail "no claude CLI at $CLAUDE (set CLAUDE_BIN)"
[ -t 0 ] && print -rn -- "Paste the token from 'claude setup-token' (it stays hidden), then press Return: "
value=""; line=""
read -rs value || [ -n "$value" ] || fail "nothing was entered"
# A terminal wraps the long value, so the copy can hold line breaks: take the lines that follow too.
while read -rs -t 1 line; do value+="$line"; done
value+="$line"
[ -t 0 ] && echo
value="${value//[[:space:]]/}"
[[ "$value" == sk-ant-oat* && ${#value} -ge 40 ]] || fail "that is not a token from 'claude setup-token' (it starts with sk-ant-oat). Nothing was changed"

echo "Trying it with one short question…"
# An empty settings folder: with the Mac's own sign-in in reach, a bad value could look good.
try=$(mktemp -d "${TMPDIR:-/tmp}/astrid-sign-in.XXXXXXXX") || fail "no temporary folder"
trap 'rm -rf -- "${try:?}"' EXIT
( cd "$try" && CLAUDE_CONFIG_DIR="$try" CLAUDE_CODE_OAUTH_TOKEN="$value" \
    "$CLAUDE" -p "Reply with OK." --model haiku ) </dev/null >/dev/null 2>&1 \
  || fail "Claude Code did not accept it. Nothing was changed. Run 'claude setup-token' again and copy all of it"

mkdir -p "$CLAUDE_SIGN_IN_DIR" && chmod 700 "$CLAUDE_SIGN_IN_DIR" || fail "could not make $CLAUDE_SIGN_IN_DIR"
new="$CLAUDE_SIGN_IN_FILE.new"
rm -f -- "$new"
print -r -- "$value" > "$new" && chmod 600 "$new" && mv -f -- "$new" "$CLAUDE_SIGN_IN_FILE" || fail "could not save it"
rm -f -- "$CLAUDE_SIGN_IN_DIR/warned"
echo "RESULT: OK — saved for the scheduled runs, good for about a year. The next run uses it"
