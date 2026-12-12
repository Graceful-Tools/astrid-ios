#!/bin/bash
# Reply on a pull-request review thread, the one gh api write scheduled runs make.
#
#   scripts/reply-pr-comment.sh <astrid-web|astrid-ios|astrid-core> <pr number> <comment id> <body>
#
# The allowlist covers this script, not `gh api`: a bare `gh api` rule would also allow
# `-X PUT …/merge` and deletes. Runs asked twice on ADEV-838 for these replies (2026-12-12).
set -euo pipefail
repo="${1:-}"; pr="${2:-}"; comment="${3:-}"; body="${4:-}"
case "$repo" in astrid-web|astrid-ios|astrid-core) ;; *) echo "repo must be astrid-web, astrid-ios or astrid-core" >&2; exit 2 ;; esac
[[ "$pr" =~ ^[0-9]+$ && "$comment" =~ ^[0-9]+$ ]] || { echo "pr and comment id must be numbers" >&2; exit 2; }
[ -n "$body" ] || { echo "body is empty" >&2; exit 2; }
exec gh api "repos/Graceful-Tools/$repo/pulls/$pr/comments/$comment/replies" -f body="$body" --jq .html_url
