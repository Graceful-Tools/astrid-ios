# claude-sign-in.sh — the long-lived Claude Code sign-in for unattended runs (ADEV-1719).
#
# The sign-in `claude auth login` makes ends after some weeks, and every scheduled run fails from
# then on. `claude setup-token` makes one that lasts a year, for unattended jobs. It is saved with
# `npm run fixall:sign-in` in one file outside every repository, readable by its owner only, and a
# loop hands it to the `claude` process alone: never exported, never an argument, never printed.
# Claude Code does not pass it on to the commands it runs.
#
# Sourced by zsh and bash. Nothing saved, or a file others can read, means the Mac's own sign-in.

CLAUDE_SIGN_IN_DIR="${FIXALL_SIGN_IN_DIR:-$HOME/Library/Application Support/Astrid/claude-sign-in}"
CLAUDE_SIGN_IN_FILE="$CLAUDE_SIGN_IN_DIR/token"
CLAUDE_SIGN_IN_LASTS_DAYS=365
CLAUDE_SIGN_IN_WARN_DAYS=30

# Days until the saved one ends, counted from the day it was saved.
claude_sign_in_days_left() {
  echo $(( CLAUDE_SIGN_IN_LASTS_DAYS - ($(date +%s) - $(stat -f %m "$CLAUDE_SIGN_IN_FILE")) / 86400 ))
}

# Sets CLAUDE_SIGN_IN to the saved value, or to nothing with CLAUDE_SIGN_IN_NOTE saying why.
claude_sign_in_load() {
  CLAUDE_SIGN_IN=""; CLAUDE_SIGN_IN_NOTE=""
  [ -e "$CLAUDE_SIGN_IN_FILE" ] || return 1
  if [ "$(stat -f '%Lp %u' "$CLAUDE_SIGN_IN_FILE" 2>/dev/null)" != "600 $(id -u)" ]; then
    CLAUDE_SIGN_IN_NOTE="the saved Claude sign-in can be read by other accounts, so it is not used (save it again: npm run fixall:sign-in)"
    return 1
  fi
  CLAUDE_SIGN_IN=$(cat "$CLAUDE_SIGN_IN_FILE" 2>/dev/null)
  [ -n "$CLAUDE_SIGN_IN" ] && return 0
  CLAUDE_SIGN_IN_NOTE="the saved Claude sign-in is empty, so it is not used (save it again: npm run fixall:sign-in)"
  return 1
}
