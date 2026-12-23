#!/bin/bash
#
# appstore-release.sh — build the iOS or Mac app ON THIS MACHINE and (optionally) upload it to
# App Store Connect, without Xcode Cloud.
#
# Why this exists: Xcode Cloud is the normal path (push iosdev/macdev/main and a workflow builds),
# but it has a monthly compute allotment. When that runs out every run is created and immediately
# CANCELED, and there is no API for it. A local archive + upload is the way through.
#
# SAFE BY DEFAULT: without --upload this only builds. Nothing reaches Apple.
#
#   ./scripts/appstore-release.sh ios              # build + export only, no upload
#   ./scripts/appstore-release.sh ios --upload     # build, upload, wait for the build to go VALID
#   ./scripts/appstore-release.sh mac --upload
#   ./scripts/appstore-release.sh ios --brand whitelabel-partner   # a partner's app, build + sign only
#
# Options:
#   --upload        actually send the build to App Store Connect (otherwise: build only)
#   --skip-gate     don't run `npm run predeploy` first (it runs automatically before an upload)
#   --build N       pin the build number instead of asking App Store Connect for the next free one
#   --arch arm64    Mac only: skip the Intel slice (faster, but the result won't run on Intel Macs)
#   --no-wait       return as soon as the upload is accepted, without waiting for VALID
#   --brand P       build a PARTNER's app (AITD-619): runs make-brand-variant.sh P (a profile name in
#                   ../astrid-web/brands/ or a path), then archives the Whitelabel scheme, signed with
#                   the partner's App Store Connect key — ASC_ENV_FILE must name THEIR credentials,
#                   whose APPLE_APP_STORE_APP_ID is their app. It ends with the portal and server
#                   checklist a partner still has to work through. --upload is asked first, as ever.
#                   With --upload, predeploy gates the COMMITTED tree before the variant is written
#                   (ADEV-106). Run partner builds in their own worktree; never commit a client's
#                   variant to main.
#   --skip-aasa     with --brand: don't ask the partner's server whether its apple-app-site-association
#                   names the app (ADEV-107). Without it, a server that does not stops an --upload
#                   before archiving and warns on a build-only run.
#
# Every run ends with one line starting `RESULT:` saying exactly what happened.
#
# Signing is automatic: -allowProvisioningUpdates plus the App Store Connect API key, which stands
# in for the Xcode account the CLI does not have. ASC_ENV_FILE names a private credentials file
# outside the repository. The temporary key is mode-600 in a private external directory and is
# removed on exit. Nothing secret is printed.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd -P)"
source "$ROOT/scripts/lib/asc-key.sh"

# One heavy step at a time on this Mac, CI included (ADEV-1142). A wrong first argument is refused below.
source "$ROOT/scripts/lib/heavy-step.sh"
case "${1:-}" in ios|mac) heavy_step "release build $1" "$ROOT/scripts/appstore-release.sh" "$@" ;; esac

TARGET="${1:-}"; shift || true
UPLOAD=0; WAIT=1; SKIP_GATE=0; SKIP_AASA=0; BUILD_NUM=""; ARCH=""; BRAND=""
while [ $# -gt 0 ]; do
  case "$1" in
    --upload)    UPLOAD=1 ;;
    --dry-run)   UPLOAD=0 ;;          # the default; accepted so it can be stated explicitly
    --skip-gate) SKIP_GATE=1 ;;
    --skip-aasa) SKIP_AASA=1 ;;
    --no-wait)   WAIT=0 ;;
    --build)     BUILD_NUM="${2:-}"; shift ;;
    --arch)      ARCH="${2:-}"; shift ;;
    --brand)     BRAND="${2:-}"; shift
                 [ -n "$BRAND" ] || { echo "RESULT: FAILED — --brand needs a profile name or path."; exit 2; } ;;
    *) echo "RESULT: FAILED — unknown option \"$1\". Run: ./scripts/appstore-release.sh <ios|mac> [--upload]"; exit 2 ;;
  esac
  shift
done

case "$TARGET" in
  ios) SCHEME="Astrid App"; DESTINATION="generic/platform=iOS";   ARCHIVE_NAME="AstridiOS-AppStore" ;;
  mac) SCHEME="Astrid Mac"; DESTINATION="generic/platform=macOS"; ARCHIVE_NAME="AstridMac-AppStore" ;;
  *) echo "RESULT: FAILED — first argument must be ios or mac. Run: ./scripts/appstore-release.sh <ios|mac> [--upload]"; exit 2 ;;
esac

# A partner's app is the Whitelabel configuration, re-identified for that partner by
# make-brand-variant.sh. Its entitlements are the variant's copies.
APP_ENTITLEMENTS="$ROOT/Astrid App/Astrid App.entitlements"
SHARE_ENTITLEMENTS="$ROOT/Astrid/Astrid.entitlements"
if [ -n "$BRAND" ]; then
  case "$TARGET" in
    ios) SCHEME="Whitelabel App"; ARCHIVE_NAME="WhitelabeliOS-AppStore" ;;
    mac) SCHEME="Whitelabel Mac"; ARCHIVE_NAME="WhitelabelMac-AppStore" ;;
  esac
  APP_ENTITLEMENTS="$ROOT/Brands/Whitelabel/Whitelabel-iOS.entitlements"
  SHARE_ENTITLEMENTS="$ROOT/Brands/Whitelabel/Whitelabel-Share.entitlements"
fi

BUILD_DIR="$ROOT/build"
ARCHIVE="$BUILD_DIR/$ARCHIVE_NAME.xcarchive"
EXPORT_DIR="$BUILD_DIR/appstore-export-$TARGET${BRAND:+-brand}"
LOG="$BUILD_DIR/appstore-release-$TARGET${BRAND:+-brand}.log"

green() { printf "\033[0;32m%s\033[0m\n" "$1"; }
step()  { CURRENT_STEP="$1"; printf "\n\033[0;36m=== %s ===\033[0m\n" "$1"; }
CURRENT_STEP="starting up"

# Every exit path says what happened, in the same shape, so the outcome never has to be inferred
# from scrollback. The signing key is removed here too — success, failure or Ctrl-C alike.
KEY_FILE=""
KEY_DIR=""
RESULT_MESSAGE=""
finish() {
  local code=$?
  trap - EXIT INT TERM
  if ! asc_cleanup_key; then
    if [ "$code" -eq 0 ]; then
      code=1
      RESULT_MESSAGE="Could not remove the temporary App Store Connect key; see the error above."
    fi
  fi
  if [ "$code" -eq 0 ]; then
    [ -z "$RESULT_MESSAGE" ] || printf '\nRESULT: OK — %s\n' "$RESULT_MESSAGE"
  else
    [ -n "$RESULT_MESSAGE" ] || RESULT_MESSAGE="$SCHEME, during: $CURRENT_STEP. Full output: $LOG"
    printf '\nRESULT: FAILED — %s\n' "$RESULT_MESSAGE"
  fi
  exit "$code"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fail() { RESULT_MESSAGE="$1"; exit 1; }
done_ok() { RESULT_MESSAGE="$1"; }

# --- Credentials ------------------------------------------------------------------
step "Preflight"
asc_initialize || fail "could not securely load App Store Connect credentials."
export CHECK_VERSION_ENV_FILE="$ASC_ENV_FILE"
for n in APPLE_ASC_KEY_ID APPLE_ASC_ISSUER_ID APPLE_ASC_PRIVATE_KEY APPLE_APP_STORE_APP_ID; do
  grep -qE "^$n=." "$ASC_ENV_FILE" || fail "$n is missing from the credentials file."
done
asc_write_key || fail "could not securely prepare the App Store Connect key."
mkdir -p "$BUILD_DIR"
green "✓ App Store Connect API key loaded"

# --- Brand variant ----------------------------------------------------------------
# What make-brand-variant.sh writes. The repo's own checks (test-make-brand-variant.sh,
# BrandVariantTests) compare these against Graceful Tools' committed Whitelabel app, so a client's
# variant always fails them. A partner upload therefore gates the committed tree FIRST, then writes
# the variant (ADEV-106). Partner builds belong in their own worktree; never commit a client's
# variant to main.
VARIANT_PATHS=(Brands "Astrid App.xcodeproj" "Astrid App/PartnerArt-iOS.xcassets" "Astrid Mac/PartnerArt-Mac.xcassets")
if [ -n "$BRAND" ] && [ "$UPLOAD" = "1" ] && [ "$SKIP_GATE" = "0" ]; then
  step "Quality gate on the committed tree (npm run predeploy)"
  if ! git rev-parse --git-dir >/dev/null 2>&1 \
     || [ -n "$(git status --porcelain -- "${VARIANT_PATHS[@]}" 2>/dev/null)" ]; then
    fail "the variant files in this checkout are not the committed Whitelabel files, so the gate cannot pass. Restore them (git checkout -- Brands \"Astrid App.xcodeproj\" and the PartnerArt catalogs), or re-run with --skip-gate after gating a clean checkout."
  fi
  npm run predeploy || fail "predeploy did not pass on the committed tree. Fix the build/tests before uploading, or re-run with --skip-gate if you know why it is failing."
  green "✓ Gate passed"
fi
if [ -n "$BRAND" ]; then
  step "Brand variant ($BRAND)"
  ./scripts/make-brand-variant.sh "$BRAND" 2>&1 | tee "$BUILD_DIR/make-brand-variant.log" | sed 's/^/  /'
  [ "${PIPESTATUS[0]}" -eq 0 ] || fail "make-brand-variant.sh $BRAND failed — see $BUILD_DIR/make-brand-variant.log"
  if ! git diff --quiet -- Brands "Astrid App.xcodeproj" "Astrid App/PartnerArt-iOS.xcassets" "Astrid Mac/PartnerArt-Mac.xcassets" 2>/dev/null; then
    echo "  Note: this checkout now holds $BRAND's variant. Do not commit it to main — the repo's checks"
    echo "  expect the committed Whitelabel app. Restore with: git checkout -- ${VARIANT_PATHS[*]}"
  fi
fi

# --- Versions ---------------------------------------------------------------------
# Read from the scheme's own build settings. Grepping project.pbxproj returns whichever target
# comes first in the file (the iOS app), which silently mislabels a Mac build.
SETTINGS=$(xcodebuild -scheme "$SCHEME" -destination "$DESTINATION" -showBuildSettings 2>/dev/null)
# awk, not `echo | grep -m1`: grep exits at the first match and closes the pipe, which makes echo
# die of SIGPIPE and takes the whole script down under `set -o pipefail`.
setting() { awk -v k=" $1 = " 'index($0, k) { sub(/.* = /, ""); print; exit }' <<<"$SETTINGS"; }
VERSION=$(setting MARKETING_VERSION)
PROJECT_BUILD=$(setting CURRENT_PROJECT_VERSION)
TEAM_ID=$(setting DEVELOPMENT_TEAM)
[ -n "$VERSION" ] || fail "could not read $SCHEME build settings — is Xcode installed and the project intact?"

if [ -z "$BUILD_NUM" ]; then
  BUILD_NUM=$(node scripts/asc-appstore.mjs next "$TARGET" --floor "${PROJECT_BUILD:-0}") \
    || fail "could not reach App Store Connect to pick a build number. Check the network and the APPLE_ASC_* credentials."
fi
green "✓ $SCHEME $VERSION — build $BUILD_NUM"
if [ "$UPLOAD" = "1" ]; then echo "  Mode: UPLOAD (this build will be sent to Apple)"; else echo "  Mode: build only — nothing will be sent to Apple"; fi

# Once a version has been released, Apple CLOSES that version's train: it rejects every further
# upload under it, TestFlight included ("Invalid Pre-Release Train. The train version 'x.y.z' is
# closed for new build submissions"). Measured 2026-08-23 on both apps. So this is a hard stop for
# an upload, caught here rather than after twenty minutes of tests and archiving.
#
# The question itself lives in scripts/check-version.sh, which predeploy asks too (AITD-396) —
# one copy, so the local and the Xcode Cloud paths cannot drift apart again.
if ! ./scripts/check-version.sh "$TARGET" --version "$VERSION"; then
  if [ "$UPLOAD" = "1" ]; then
    fail "$SCHEME $VERSION has already been released and this upload would be rejected — see above for the fix."
  fi
  echo "  Note: building is fine. Uploading needs a higher MARKETING_VERSION."
fi

# --- The partner's server ---------------------------------------------------------
# The host is compiled into the app, and its apple-app-site-association decides whether the app's
# passkeys and links work. astrid-web fills it from BRAND_APPLE_APP_IDS; unset, it lists Astrid's
# apps instead and the partner's passkeys fail with no error anywhere (ADEV-107). Asked before the
# archive, so a wrong server costs seconds rather than a twenty-minute build.
if [ -n "$BRAND" ] && [ "$SKIP_AASA" = "0" ]; then
  step "The partner's apple-app-site-association"
  AASA_IDENTITY=$(python3 - "$ROOT/Brands/Whitelabel/variant.json" "$ROOT/Brands/Whitelabel/Info-iOS.plist" <<'PY'
import json, plistlib, sys
ident = json.load(open(sys.argv[1]))
info = plistlib.load(open(sys.argv[2], 'rb'))
print(info.get('BrandHost', 'astrid.cc'), f"{ident['developmentTeam']}.{ident['bundleId']}")
PY
) || fail "could not read the variant's host and app id from Brands/Whitelabel."
  read -r AASA_HOST AASA_APP_ID <<< "$AASA_IDENTITY"
  set +e
  node scripts/check-aasa.mjs --host "$AASA_HOST" --app-id "$AASA_APP_ID" --profile "$BRAND" | sed 's/^/  /'
  AASA_RC=${PIPESTATUS[0]}
  set -e
  if [ "$AASA_RC" -ne 0 ]; then
    [ "$UPLOAD" = "0" ] || fail "$AASA_HOST does not serve an apple-app-site-association naming $AASA_APP_ID, so the app's passkeys and links would not work (see above). Fix the deployment, or re-run with --skip-aasa if you know why."
    echo "  Warning: passkeys and links will fail in this build until the server names $AASA_APP_ID. --upload stops here."
  fi
fi

# --- Quality gate -----------------------------------------------------------------
# An upload can never be taken back, so it does not happen on untested code. Build-only runs skip
# this: the archive below compiles everything anyway.
# A partner build was gated above, before its variant was written.
if [ "$UPLOAD" = "1" ] && [ "$SKIP_GATE" = "0" ] && [ -z "$BRAND" ]; then
  step "Quality gate (npm run predeploy)"
  npm run predeploy || fail "predeploy did not pass. Fix the build/tests before uploading, or re-run with --skip-gate if you know why it is failing."
  green "✓ Gate passed"
fi

rm -rf "$ARCHIVE" "$EXPORT_DIR"

# --- Archive ----------------------------------------------------------------------
# CURRENT_PROJECT_VERSION is overridden on the command line rather than edited into
# project.pbxproj: Xcode Cloud assigns its own build numbers (the run number), so the checked-in
# value is not the source of truth and editing it would only dirty the repo.
ARCH_ARGS=()
if [ -n "$ARCH" ]; then
  ARCH_ARGS=(ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO)
  echo "  Building $ARCH only"
fi

step "Archiving $SCHEME (several minutes)"
# `set +e` around the pipeline rather than a trailing `|| true`: `||` runs its own command, which
# resets PIPESTATUS, and xcodebuild's exit status is the only reliable verdict here (`-quiet`
# suppresses the "** ARCHIVE SUCCEEDED **" marker on success, so grepping for it reports every
# good archive as a failure).
set +e
xcodebuild archive \
  -scheme "$SCHEME" \
  -destination "$DESTINATION" \
  -archivePath "$ARCHIVE" \
  -quiet \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY_FILE" \
  -authenticationKeyID "$KEY_ID" \
  -authenticationKeyIssuerID "$ISSUER" \
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CURRENT_PROJECT_VERSION="$BUILD_NUM" \
  "${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"}" 2>&1 | tee "$LOG" | grep -vE "^ +|^$"
ARCHIVE_RC=${PIPESTATUS[0]}
set -e
if [ "$ARCHIVE_RC" -ne 0 ] && grep -q "Authentication failed: Make sure a bearer token" "$LOG" \
   && grep -q 'Provisioning profile "iOS Team Provisioning Profile: \*"\|Provisioning profile "Mac Team Provisioning Profile: \*"' "$LOG"; then
  # Measured 2026-11-12 on the Whitelabel app: automatic signing wanted an Xcode-managed
  # "Team Provisioning Profile" for an App ID that had none yet, and the API key could not mint
  # one. Astrid's exist already, so its archive signs with the same key. The REST API can make
  # other profiles, but automatic signing only uses Xcode-managed ones.
  fail "$SCHEME could not be signed: this App ID has no Xcode-managed signing profile yet, and the App Store Connect key cannot create one. Once per App ID (app and .Share): open the project in Xcode signed in to team $TEAM_ID, pick the $SCHEME scheme, and let Signing & Capabilities create the profiles — or use an Admin-role key. Then re-run this."
fi
[ "$ARCHIVE_RC" -eq 0 ] || fail "the archive did not build. Search $LOG for 'error:'"
green "✓ Archived"

# --- Export -----------------------------------------------------------------------
cat > "$BUILD_DIR/ExportOptions-appstore-$TARGET.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
    <key>destination</key><string>export</string>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

step "Exporting signed package"
set +e
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions-appstore-$TARGET.plist" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY_FILE" \
  -authenticationKeyID "$KEY_ID" \
  -authenticationKeyIssuerID "$ISSUER" 2>&1 | tee -a "$LOG" | grep -vE "^ +|^$"
EXPORT_RC=${PIPESTATUS[0]}
set -e
[ "$EXPORT_RC" -eq 0 ] || fail "the export step failed. Search $LOG for 'error:'"

# --- Signed entitlements ---------------------------------------------------------
#
# Checked on the EXPORTED artifact, not the archive. `archive` signs with a development
# profile and `-exportArchive` RE-SIGNS with the distribution one, so the archive's copy
# of an extension can be carrying the team wildcard profile (`34K3P7PD2W.*`) — which by
# construction cannot hold an App Group. Only the export is the thing that ships.
#
# Why check at all: codesign silently DROPS an entitlement whose capability is not enabled
# on the App ID. It does not warn and it does not fail, so a target ships without an
# entitlement its .entitlements file plainly asks for and nothing says otherwise.
#
# That is what happened to the Share Extension (task a915a6b2). Commit b2677c2 fixed the
# App Group mismatch in the FILES; the extension's App ID still had no APP_GROUPS
# capability, so every build signed the appex with no `application-groups` at all.
# `containerURL(forSecurityApplicationGroupIdentifier:)` then returns nil and every
# ShareDataManager read and write quietly does nothing — the same silent failure b2677c2
# was meant to end. The task that filed it expected a SIGNING FAILURE to be the tell.
# There is none. This is the tell.
check_app_groups() {   # $1 = bundle inside the ipa, $2 = source .entitlements it was built from
  [ -e "$1" ] || fail "expected bundle $1 in the export, and it is not there."
  # NOT a silent skip: a missing entitlements file is exactly the shape of the bug this
  # guard exists for, and returning 0 here once turned a moved file into a green run.
  [ -f "$2" ] || fail "$2 does not exist, so $(basename "$1") could not be checked. If the file moved, update this script."

  local want signed missing=""
  want=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$2" 2>/dev/null \
         | sed -n 's/^ *\(group\..*\)$/\1/p')
  [ -n "$want" ] || return 0          # this bundle asks for no groups; nothing to drop

  signed=$(codesign -d --entitlements :- "$1" 2>/dev/null | plutil -p - 2>/dev/null || true)
  for group in $want; do
    case "$signed" in *"$group"*) ;; *) missing="$missing $group" ;; esac
  done

  if [ -n "$missing" ]; then
    fail "$(basename "$1") was signed WITHOUT App Group(s)$missing, which $2 asks for.
  codesign drops an entitlement the App ID has no capability for, without failing — so the
  build looks fine and the group container is unreachable at runtime.
  Fix: developer.apple.com -> Certificates, Identifiers & Profiles -> Identifiers -> the App ID
  for this bundle -> App Groups -> Configure -> tick$missing -> Save. Then re-run this script;
  -allowProvisioningUpdates regenerates the profile."
  fi
  green "✓ $(basename "$1") signed with:$(echo $want | tr '\n' ' ')"
}

if [ "$TARGET" = "ios" ]; then
  step "Verifying signed entitlements"
  UPLOAD_PACKAGE=$(find "$EXPORT_DIR" -maxdepth 1 -type f -name '*.ipa' -print | head -1)
  if [ -z "$UPLOAD_PACKAGE" ]; then
    fail "no .ipa in $EXPORT_DIR, so the signed entitlements could not be checked."
  fi

  VERIFY_DIR="$BUILD_DIR/.entitlement-check"
  rm -rf "$VERIFY_DIR"; mkdir -p "$VERIFY_DIR"
  unzip -q "$UPLOAD_PACKAGE" -d "$VERIFY_DIR" \
    || fail "could not unpack $UPLOAD_PACKAGE to check its entitlements."
  APP_BUNDLE=$(ls -d "$VERIFY_DIR"/Payload/*.app 2>/dev/null | head -1)
  check_app_groups "$APP_BUNDLE" "$APP_ENTITLEMENTS"
  for appex in "$APP_BUNDLE"/PlugIns/*.appex; do
    check_app_groups "$appex" "$SHARE_ENTITLEMENTS"
  done
  rm -rf "$VERIFY_DIR"
else
  UPLOAD_PACKAGE=$(find "$EXPORT_DIR" -maxdepth 1 -type f -name '*.pkg' -print | head -1)
  [ -n "$UPLOAD_PACKAGE" ] || fail "no .pkg in $EXPORT_DIR to upload."
fi


# What a partner still does outside this repository. Printed after every brand build, upload or
# not: the build proves the files; these are the accounts and the server.
brand_checklist() {
  python3 - "$ROOT/Brands/Whitelabel/variant.json" "$ROOT/Brands/Whitelabel/Info-iOS.plist" "$APP_ENTITLEMENTS" <<'PY'
import json, plistlib, sys
ident = json.load(open(sys.argv[1]))
info = plistlib.load(open(sys.argv[2], 'rb'))
entitlements = open(sys.argv[3]).read()
apple = 'com.apple.developer.applesignin' in entitlements
push = 'aps-environment' in entitlements
bundle, team, group = ident['bundleId'], ident['developmentTeam'], ident['appGroup']
host = info.get('BrandHost', 'astrid.cc')
google = info.get('BrandGoogleClientId')
print(f"""
  Left to do outside this repository, once per partner:
    Apple Developer (team {team}):
      [ ] the first signing of each new App ID (app, .Share, Mac): Xcode signed in to the team, or an Admin-role key
      [ ] App IDs {bundle} (iOS and Mac) and {bundle}.Share, with App Groups,
          Associated Domains{', Sign in with Apple' if apple else ''}{', Push Notifications' if push else ''} enabled
      [ ] App Group {group} on both App IDs — codesign drops it silently otherwise
    App Store Connect:
      [ ] an app record for {bundle}; its id is APPLE_APP_STORE_APP_ID in ASC_ENV_FILE
    The partner's deployment ({host}):
      [ ] BRAND_APPLE_APP_IDS includes {team}.{bundle} (apple-app-site-association: passkeys, links)
      [ ] {'APPLE_CLIENT_IDS includes ' + bundle + ' (Sign in with Apple tokens from the app)' if apple else 'Sign in with Apple: off for this brand (the profile disables it)'}
      [ ] {'GOOGLE_ALLOWED_AUDIENCES includes ' + google if google else 'Google sign-in: none configured (ios.googleClientId) — the app shows no Google button'}
      [ ] NEXT_PUBLIC_BRAND_APP_URL_SCHEME is {info.get('BrandURLScheme', 'astrid')}, the scheme the app registers""")
PY
}

if [ "$UPLOAD" = "0" ]; then
  [ -z "$BRAND" ] || brand_checklist
  done_ok "$SCHEME $VERSION built and signed as build $BUILD_NUM. Nothing was uploaded — re-run with --upload to send it to Apple. Artifact: $EXPORT_DIR"
  exit 0
fi

# Upload only after the exported artifact has passed local verification. Xcode's
# `destination=upload` consumes its temporary package, so verifying afterwards is impossible.
step "Uploading to App Store Connect"
set +e
xcrun altool --upload-app \
  -f "$UPLOAD_PACKAGE" \
  --apiKey "$KEY_ID" \
  --apiIssuer "$ISSUER" \
  --p8-file-path "$KEY_FILE" 2>&1 | tee -a "$LOG" | grep -vE "^ +|^$"
UPLOAD_RC=${PIPESTATUS[0]}
set -e
[ "$UPLOAD_RC" -eq 0 ] || fail "the upload step failed. Search $LOG for 'error:'"
green "✓ Upload accepted"

# A local upload has no Xcode Cloud run, so nothing else ties build $BUILD_NUM to a commit —
# and scripts/sync-prod-branches.sh needs exactly that when this build is released (AITD-434).
# Best effort: the build is uploaded either way. Not for a partner's app: those tags track
# Astrid's own releases, and a partner's build number would collide with them.
if [ -n "$BRAND" ]; then
  echo "  (a partner build: no $TARGET-build-$BUILD_NUM tag)"
elif git tag -f "$TARGET-build-$BUILD_NUM" HEAD >/dev/null 2>&1 \
   && git push -q -f origin "refs/tags/$TARGET-build-$BUILD_NUM" >/dev/null 2>&1; then
  green "✓ Tagged $TARGET-build-$BUILD_NUM at $(git rev-parse --short HEAD)"
else
  echo "  (could not push the $TARGET-build-$BUILD_NUM tag — ${TARGET}-prod will not find this build's commit)"
fi

# --- Verify -----------------------------------------------------------------------
# An accepted upload is not yet an installable build: App Store Connect processes it afterwards
# and can still reject it. Nothing is called shipped before it reads VALID.
if [ "$WAIT" = "0" ]; then
  done_ok "$SCHEME $VERSION uploaded as build $BUILD_NUM, still processing. Check it with: node scripts/asc-appstore.mjs status $TARGET $BUILD_NUM"
  exit 0
fi

[ -z "$BRAND" ] || brand_checklist
# Nothing heavy is left: let the next step start while Apple works.
node "$ROOT/scripts/heavy-step.mjs" release || true
step "Waiting for App Store Connect to process the build (usually 5-15 minutes)"
node scripts/asc-appstore.mjs wait "$TARGET" "$BUILD_NUM" --timeout-min 45 \
  || fail "$SCHEME build $BUILD_NUM was uploaded but did not become VALID. Apple emails the reason; App Store Connect > TestFlight shows it too."

# The wait above also confirms the build actually reached TestFlight — VALID alone does not mean
# a tester can install it. Internal testers are covered automatically (the internal group has
# access to all builds); external groups need a beta review submission, which Xcode Cloud builds
# do not get either.
done_ok "$SCHEME $VERSION is live as build $BUILD_NUM — VALID in App Store Connect and available to INTERNAL TestFlight testers now. External TestFlight groups need a beta review submission in App Store Connect. To put it on the App Store: App Store Connect > + Version, attach build $BUILD_NUM, add What's New, Submit for review."
