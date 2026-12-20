#!/bin/bash
#
# test-keyboard-check.sh — the parts of `npm run keyboard:check` that run without a simulator
# (ADEV-984): the plan it prints, the destinations it picks, and that every refusal still ends on
# a single RESULT line. The run itself needs a Mac's simulators and a live server.
set -u
cd "$(dirname "$0")/.."
SCRIPT="./scripts/keyboard-check.sh"
fail=0

check() {
  local name="$1" expected_status="$2" pattern="$3"; shift 3
  local out status
  out="$(ASTRID_KEYBOARD_CHECK_IPHONE= ASTRID_KEYBOARD_CHECK_IPAD= "$SCRIPT" "$@" 2>&1)"; status=$?
  if [ "$status" -ne "$expected_status" ] || ! grep -qE "$pattern" <<<"$out"; then
    echo "✗ $name: expected exit $expected_status and /$pattern/; got ($status):"
    echo "$out" | sed 's/^/    /'
    fail=1
  fi
  if [ "$(grep -c '^RESULT: ' <<<"$out")" -ne 1 ]; then
    echo "✗ $name: must print exactly one RESULT line"
    fail=1
  fi
}

check "dry run plans both devices" 0 "ipad: platform=iOS Simulator,name=iPad Air 11-inch \(M4\)" --dry-run
check "dry run plans the iPhone" 0 "iphone: platform=iOS Simulator,name=iPhone 17" --dry-run
check "dry run defaults to production" 0 "Server: https://www.astrid.cc" --dry-run
check "--url is the server" 0 "Server: https://preview.example.test$" --dry-run --url https://preview.example.test/
check "an id= destination passes through" 0 "iphone: platform=iOS Simulator,id=ABC-123" --dry-run --only iphone --iphone id=ABC-123
check "--only ipad drops the iPhone" 0 "RESULT: OK" --dry-run --only ipad
out="$("$SCRIPT" --dry-run --only ipad 2>&1)"
if grep -q "iphone:" <<<"$out"; then echo "✗ --only ipad still planned the iPhone"; fail=1; fi
check "a URL that is not http(s) is refused" 2 "RESULT: FAILED — --url must be" --dry-run --url ftp://x
check "--only takes ipad or iphone" 2 "RESULT: FAILED — --only takes" --dry-run --only watch
check "an unknown option is refused" 2 "RESULT: FAILED — unknown option" --frobnicate

grep -q '"keyboard:check": "./scripts/keyboard-check.sh"' package.json \
  || { echo "✗ package.json has no keyboard:check script"; fail=1; }

[ "$fail" -eq 0 ] || exit 1
echo "✓ keyboard-check: plans iPad + iPhone, honours --url/--only/id=, refuses bad input on one RESULT line"
