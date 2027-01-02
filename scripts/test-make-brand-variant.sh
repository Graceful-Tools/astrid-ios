#!/bin/bash
# Self-test for make-brand-variant.sh (AITD-515).
#
# The variant's identity — bundle ID, App Group, keychain group, team, name — used to be
# baked into the script, so a third party with their own Apple team had to hand-edit the
# pbxproj. This runs the script in a scratch copy of the repo, with NO astrid-web beside it
# (the profile is passed by path), and checks:
#
#   1. no `ios` block → the committed Whitelabel files come back byte-for-byte
#   2. an `ios` block → every identity value lands in the plists, entitlements and the
#      Whitelabel build configurations, and nothing outside them moves
#   3. arguments beat the profile
#   4. going back to the defaults restores the committed files (the previous identity is
#      recorded in Brands/Whitelabel/variant.json, so a second rewrite can find it)

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILURES=0

pass() { echo "  ✓ $1"; }
fail() { echo "  ✗ $1"; FAILURES=$((FAILURES + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

PARTNER="$(ls "$ROOT"/../astrid-web*/brands/whitelabel-partner.brand.json 2>/dev/null | head -1)"
if [[ -z "$PARTNER" ]]; then
    echo "No astrid-web checkout with brands/whitelabel-partner.brand.json beside this repo — skipping."
    exit 0
fi

WORK="$TMP/repo"
for f in Info.plist "Astrid Mac/Info.plist" "Astrid/Info.plist" \
         "Astrid App/Astrid App.entitlements" "Astrid Mac/Astrid Mac.entitlements" "Astrid/Astrid.entitlements" \
         "Astrid Mac/Astrid Mac Direct.entitlements" \
         "Astrid App.xcodeproj/project.pbxproj" \
         scripts/make-brand-variant.sh scripts/apply-brand.sh scripts/lib/find-web-repo.sh; do
    mkdir -p "$WORK/$(dirname "$f")"
    cp "$ROOT/$f" "$WORK/$f"
done
cp -R "$ROOT/Brands" "$WORK/Brands"
cp -R "$ROOT/Astrid App/PartnerArt-iOS.xcassets" "$WORK/Astrid App/"
cp -R "$ROOT/Astrid Mac/PartnerArt-Mac.xcassets" "$WORK/Astrid Mac/"
cp "$PARTNER" "$TMP/partner.brand.json"

# The partner profile plus an ios block — a third party's own identity, with its own icon
# (a re-identified variant without one is refused, ADEV-108).
cp "$ROOT/Astrid App/PartnerArt-iOS.xcassets/AppIcon-Whitelabel.appiconset/icon-1024x1024.png" "$TMP/acme-icon.png"
cp "$ROOT/Astrid App/PartnerArt-iOS.xcassets/whitelabel-logo.imageset/whitelabel-logo.png" "$TMP/acme-mascot.png"
python3 - "$PARTNER" "$TMP/acme.brand.json" <<'PY'
import json, sys
profile = json.load(open(sys.argv[1]))
profile["env"]["NEXT_PUBLIC_BRAND_NAME"] = "Acme"
profile["env"]["NEXT_PUBLIC_BRAND_APP_URL_SCHEME"] = "AcmeProfile"
profile["ios"] = {"bundleId": "com.acme.tasks", "appGroup": "group.com.acme.tasks",
                  "keychainGroup": "com.acme.shared", "developmentTeam": "ABCDE12345",
                  "displayName": "Acme Tasks", "googleClientId": "123456-abcdef.apps.googleusercontent.com",
                  "appIcon": "acme-icon.png", "characterImage": "acme-mascot.png"}
json.dump(profile, open(sys.argv[2], "w"), indent=2)
PY

# Every Whitelabel build configuration, and the project with them removed.
whitelabel_blocks() { python3 -c '
import re, sys
s = open(sys.argv[1]).read()
blocks = re.findall(r"/\* Whitelabel \*/ = \{\s*isa = XCBuildConfiguration;.*?name = Whitelabel;", s, re.S)
print("\n".join(blocks) if sys.argv[2] == "in" else re.sub(r"/\* Whitelabel \*/ = \{\s*isa = XCBuildConfiguration;.*?name = Whitelabel;", "", s, flags=re.S))
' "$1" "$2"; }

same_as_committed() {
    diff -r -x variant.json "$ROOT/Brands/Whitelabel" "$WORK/Brands/Whitelabel" >/dev/null &&
    cmp -s "$ROOT/Astrid App.xcodeproj/project.pbxproj" "$WORK/Astrid App.xcodeproj/project.pbxproj"
}

# ASTRID_WEB_DIR unset: the profile-by-path case must not find astrid-web through it.
run() { (cd "$TMP" && env -u ASTRID_WEB_DIR "$WORK/scripts/make-brand-variant.sh" "$@" >"$TMP/out.log" 2>&1) || { cat "$TMP/out.log"; return 1; }; }

echo "1. no ios block, profile by path, no astrid-web beside the repo"
check "runs" 'run "$TMP/partner.brand.json"'
check "reproduces the committed files" same_as_committed
check "no Google client of Astrid's, and none registered (AITD-617)" '! grep -rq 195880614240 "$WORK/Brands/Whitelabel"'

echo "2. an ios block"
check "runs" 'run "$TMP/acme.brand.json"'
PB="$WORK/Astrid App.xcodeproj/project.pbxproj"
IN="$(whitelabel_blocks "$PB" in)"
check "no Graceful Tools identity left in the Whitelabel configurations" \
      '! grep -qE "34K3P7PD2W|Graceful-Tools-Inc\.Whitelabel" <<< "$IN"'
check "team" 'grep -q "DEVELOPMENT_TEAM = ABCDE12345;" <<< "$IN"'
check "app and Share bundle IDs" \
      'grep -q "PRODUCT_BUNDLE_IDENTIFIER = com.acme.tasks;" <<< "$IN" && grep -q "PRODUCT_BUNDLE_IDENTIFIER = com.acme.tasks.Share;" <<< "$IN"'
check "Mac product name and test host" \
      'grep -q "PRODUCT_NAME = \"Acme Tasks\";" <<< "$IN" && grep -q "/Acme Tasks.app/\$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Acme Tasks\"" <<< "$IN"'
check "Mac permission prompts" 'grep -q "\"Acme links your lists" <<< "$IN"'
check "nothing outside the Whitelabel configurations moved" \
      '[[ "$(whitelabel_blocks "$PB" out)" == "$(whitelabel_blocks "$ROOT/Astrid App.xcodeproj/project.pbxproj" out)" ]]'
V="$WORK/Brands/Whitelabel"
check "display name and App Group" \
      '[[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$V/Info-iOS.plist")" == "Acme Tasks" ]] &&
       [[ "$(/usr/libexec/PlistBuddy -c "Print :AppGroupIdentifier" "$V/Info-iOS.plist")" == group.com.acme.tasks ]] &&
       [[ "$(/usr/libexec/PlistBuddy -c "Print :AppGroupIdentifier" "$V/Info-Share.plist")" == group.com.acme.tasks ]]'
check "entitlements carry the App Group and keychain group" \
      'grep -q "group.com.acme.tasks" "$V/Whitelabel-iOS.entitlements" && grep -q "group.com.acme.tasks" "$V/Whitelabel-Share.entitlements" &&
       grep -q "(AppIdentifierPrefix)com.acme.shared<" "$V/Whitelabel-iOS.entitlements" && ! grep -rq "gracefultools.whitelabel" "$V"'
check "no push entitlement: only Astrid's App ID has push on (ADEV-1745)" '! grep -rq "aps-environment" "$V"'
check "Services item is named for the app" \
      '[[ "$(/usr/libexec/PlistBuddy -c "Print :NSServices:0:NSPortName" "$V/Info-Mac.plist")" == "Acme Tasks" ]]'
check "permission prompts name the brand" 'grep -q "Acme uses your camera" "$V/Info-iOS.plist"'
scheme_of() { /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:0:CFBundleURLSchemes:0" "$1"; }
check "registers and answers the profile's URL scheme (AITD-616)" \
      '[[ "$(scheme_of "$V/Info-iOS.plist")" == acmeprofile ]] &&
       [[ "$(/usr/libexec/PlistBuddy -c "Print :BrandURLScheme" "$V/Info-iOS.plist")" == AcmeProfile ]]'
check "the partner's Google client and its redirect (AITD-617)" \
      '[[ "$(/usr/libexec/PlistBuddy -c "Print :BrandGoogleClientId" "$V/Info-iOS.plist")" == 123456-abcdef.apps.googleusercontent.com ]] &&
       grep -q "<string>com.googleusercontent.apps.123456-abcdef</string>" "$V/Info-iOS.plist" && ! grep -rq 195880614240 "$V"'
check "its own drag type and background task (AITD-616)" \
      'grep -q "<string>com.acme.tasks.board-card</string>" "$V/Info-iOS.plist" &&
       grep -q "<string>com.acme.tasks.board-card</string>" "$V/Info-Mac.plist" &&
       grep -q "<string>com.acme.tasks.sync</string>" "$V/Info-iOS.plist" &&
       ! grep -rq "cc.astrid.board-card\|cc.astrid.app.sync" "$V"'
check "its URL type is named for the app, not cc.astrid.app (ADEV-108)" \
      '[[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:0:CFBundleURLName" "$V/Info-iOS.plist")" == com.acme.tasks ]] &&
       ! grep -rq "<string>cc.astrid.app</string>" "$V"'
check "the Mac About box names the brand, not Graceful Tools (ADEV-108)" \
      'grep -q "INFOPLIST_KEY_NSHumanReadableCopyright = \"Copyright © [0-9]* Acme. All rights reserved.\";" <<< "$IN" &&
       ! grep -q "Graceful Tools" <<< "$IN"'

echo "3. arguments beat the profile"
check "runs" 'run "$TMP/acme.brand.json" --team ZZZZZ99999 --bundle-id com.acme.other --url-scheme acmetasks'
IN="$(whitelabel_blocks "$PB" in)"
check "argument URL scheme beats the profile's" \
      '[[ "$(scheme_of "$V/Info-iOS.plist")" == acmetasks ]] &&
       [[ "$(/usr/libexec/PlistBuddy -c "Print :BrandURLScheme" "$V/Info-Mac.plist")" == acmetasks ]]'
check "a scheme the system cannot register is refused" '! run "$TMP/acme.brand.json" --url-scheme "1 bad"' 
check "argument team and bundle ID" \
      'grep -q "DEVELOPMENT_TEAM = ZZZZZ99999;" <<< "$IN" && grep -q "PRODUCT_BUNDLE_IDENTIFIER = com.acme.other.Share;" <<< "$IN" && ! grep -q ABCDE12345 <<< "$IN"'

echo "4. artwork (AITD-618)"
cp "$ROOT/Astrid App/PartnerArt-iOS.xcassets/AppIcon-Whitelabel.appiconset/icon-1024x1024.png" "$TMP/acme-icon.png"
sips -s format png -z 512 512 "$TMP/acme-icon.png" --out "$TMP/small-icon.png" >/dev/null
cp "$ROOT/Astrid App/PartnerArt-iOS.xcassets/whitelabel-logo.imageset/whitelabel-logo.png" "$TMP/acme-mascot.png"
python3 - "$TMP/acme.brand.json" "$TMP/acme-art.brand.json" "$TMP/acme-small.brand.json" <<'PY'
import json, sys
profile = json.load(open(sys.argv[1]))
profile["ios"].update({"appIcon": "acme-icon.png", "characterImage": "acme-mascot.png"})
json.dump(profile, open(sys.argv[2], "w"), indent=2)
profile["ios"]["appIcon"] = "small-icon.png"
json.dump(profile, open(sys.argv[3], "w"), indent=2)
PY
check "runs" 'run "$TMP/acme-art.brand.json"'
ART_IOS="$WORK/Astrid App/PartnerArt-iOS.xcassets"; ART_MAC="$WORK/Astrid Mac/PartnerArt-Mac.xcassets"
px() { sips -g pixelWidth "$1" | awk '/pixelWidth/ {print $2}'; }
check "every icon size generated, iOS and Mac" \
      '[[ "$(px "$ART_IOS/AppIcon-Whitelabel.appiconset/icon-180x180.png")" == 180 ]] &&
       [[ "$(px "$ART_IOS/AppIcon-Whitelabel.appiconset/icon-40x40.png")" == 40 ]] &&
       [[ "$(px "$ART_MAC/AppIcon-Whitelabel.appiconset/mac-16.png")" == 16 ]] &&
       [[ "$(px "$ART_MAC/AppIcon-Whitelabel.appiconset/mac-1024.png")" == 1024 ]]'
check "the character imageset is named after its file, and the previous one is gone" \
      '[[ -f "$ART_IOS/acme-mascot.imageset/acme-mascot.png" && -f "$ART_MAC/acme-mascot.imageset/Contents.json" ]] &&
       [[ ! -e "$ART_IOS/whitelabel-logo.imageset" && ! -e "$ART_MAC/whitelabel-logo.imageset" ]]'
check "an icon that is not 1024 px is refused" '! run "$TMP/acme-small.brand.json"'

echo "5. a re-identified variant never ships the Whitelabel app's art or Astrid's scheme (ADEV-108)"
python3 - "$TMP/acme.brand.json" "$TMP" <<'PY'
import json, os, sys
base, tmp = sys.argv[1:3]
def variant(name, change):
    profile = json.load(open(base)); change(profile)
    json.dump(profile, open(os.path.join(tmp, name), "w"), indent=2)
variant("acme-noicon.brand.json", lambda p: p["ios"].pop("appIcon"))
variant("acme-noscheme.brand.json", lambda p: p["env"].pop("NEXT_PUBLIC_BRAND_APP_URL_SCHEME"))
variant("acme-lostart.brand.json", lambda p: p["ios"].update(characterImage="missing-mascot.png"))
variant("acme-copyright.brand.json", lambda p: p["ios"].update(copyright="© Acme Corp"))
PY
check "no ios.appIcon is refused, naming the key" \
      '! run "$TMP/acme-noicon.brand.json" && grep -q "ios.appIcon" "$TMP/out.log"'
check "no URL scheme is refused rather than registering astrid" \
      '! run "$TMP/acme-noscheme.brand.json" && grep -q "NEXT_PUBLIC_BRAND_APP_URL_SCHEME" "$TMP/out.log"'
check "...unless --url-scheme names one" 'run "$TMP/acme-noscheme.brand.json" --url-scheme acmetasks'
check "a character image that cannot be found is refused" \
      '! run "$TMP/acme-lostart.brand.json" && grep -q "missing-mascot.png" "$TMP/out.log"'
check "ios.copyright is the About box line" \
      'run "$TMP/acme-copyright.brand.json" &&
       grep -q "INFOPLIST_KEY_NSHumanReadableCopyright = \"© Acme Corp\";" <<< "$(whitelabel_blocks "$PB" in)"'

echo "6. back to the defaults"
check "runs" 'run "$TMP/partner.brand.json"'
check "reproduces the committed files" same_as_committed

echo ""
if [[ $FAILURES -eq 0 ]]; then echo "✓ make-brand-variant.sh self-test passed"; exit 0; fi
echo "✗ make-brand-variant.sh self-test: $FAILURES failure(s)"; exit 1
