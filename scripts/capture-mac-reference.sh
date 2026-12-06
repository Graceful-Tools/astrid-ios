#!/bin/bash
# Mac reference screenshots for the Windows design-parity work (ADEV-556).
#
# Runs `MacReferenceCaptureUITests` under the per-run UI-test account (run-mac-tests.sh --ui
# mints it and deletes it afterwards), then exports the screenshots from the result bundle to
# test-results/mac-reference/<name>.png, downscaled under 4 MB (the attachment limit).
#
# Usage: npm run capture:mac-reference

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUT="$PROJECT_DIR/test-results/mac-reference"

MAC_UI_ONLY="Astrid MacUITests/MacReferenceCaptureUITests" "$SCRIPT_DIR/run-mac-tests.sh" --ui
RUN_EXIT=$?

RESULT="$(ls -td "$PROJECT_DIR"/test-results/mac-ui-*.xcresult 2>/dev/null | head -1)"
if [[ -z "$RESULT" ]]; then
    echo "RESULT: FAILED — no Mac UI result bundle (run exit $RUN_EXIT)"
    exit 1
fi

rm -rf "$OUT" "$OUT.raw"
mkdir -p "$OUT" "$OUT.raw"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT.raw" >/dev/null

# manifest.json maps each exported file to the attachment's name.
node -e '
const fs = require("fs"), path = require("path");
const [raw, out] = process.argv.slice(1);
const manifest = JSON.parse(fs.readFileSync(path.join(raw, "manifest.json"), "utf8"));
for (const test of manifest) for (const a of test.attachments || []) {
  const name = (a.suggestedHumanReadableName || "").replace(/_\d+_[0-9A-F-]{36}/i, "");
  const base = name.replace(/\.(png|txt)$/i, "");
  if (!base.startsWith("mac-")) continue;
  const ext = path.extname(a.exportedFileName) || ".png";
  fs.copyFileSync(path.join(raw, a.exportedFileName), path.join(out, base + ext));
}
' "$OUT.raw" "$OUT"
rm -rf "$OUT.raw"

# Under 4 MB each: halve a Retina capture until it fits.
for png in "$OUT"/*.png; do
    [[ -e "$png" ]] || continue
    while [[ $(stat -f%z "$png") -gt 4000000 ]]; do
        width=$(sips -g pixelWidth "$png" | awk '/pixelWidth/ {print $2}')
        sips --resampleWidth $((width * 3 / 4)) "$png" >/dev/null
    done
done

count=$(ls "$OUT"/mac-*.png 2>/dev/null | grep -vc missing)
missing=$(ls "$OUT"/mac-missing-*.png 2>/dev/null | wc -l | tr -d ' ')
echo "Captures in $OUT"
if [[ "$count" -gt 0 ]]; then
    echo "RESULT: OK — $count screenshots, $missing missing (run exit $RUN_EXIT)"
else
    echo "RESULT: FAILED — no screenshots (run exit $RUN_EXIT)"
    exit 1
fi
