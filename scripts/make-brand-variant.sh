#!/bin/bash

# Generate the files a brand needs to be built as its OWN app — a second App Store record,
# installed beside Astrid rather than instead of it.
#
#   ./scripts/make-brand-variant.sh whitelabel-partner             # profile in ../astrid-web/brands/
#   ./scripts/make-brand-variant.sh path/to/acme.brand.json        # any profile, no astrid-web needed
#   ./scripts/make-brand-variant.sh acme --team ABCDE12345 --bundle-id com.acme.tasks
#
# apply-brand.sh edits Astrid's own plists in place: right for a quick look, wrong for a
# second app, which needs its own bundle ID, App Group, keychain group and associated
# domains, and must not share Family's TestFlight builds. The "Whitelabel" build
# configuration in the Xcode project points at the files this writes under Brands/Whitelabel/:
#
#   Info-iOS.plist / Info-Mac.plist / Info-Share.plist   copies of Astrid's, plus the brand
#   Whitelabel-iOS / -Mac / -Mac-Direct / -Share .entitlements   copies, re-identified
#   AppIcon-Whitelabel and the character imageset         in PartnerArt-iOS / PartnerArt-Mac.xcassets
#   variant.json                                         the identity last written (below)
#
# and rewrites the Whitelabel build configurations in project.pbxproj (team, bundle IDs, Mac
# product name) — nothing outside them.
#
# The variant's identity (AITD-515) comes from, in increasing precedence:
#   1. the defaults below — Graceful Tools' own Whitelabel app
#   2. the profile's optional "ios" block:
#        "ios": { "bundleId": "com.acme.tasks", "appGroup": "group.com.acme.tasks",
#                 "keychainGroup": "com.acme.tasks", "developmentTeam": "ABCDE12345",
#                 "displayName": "Acme Tasks", "urlScheme": "acmetasks",
#                 "googleClientId": "123-abc.apps.googleusercontent.com",
#                 "appIcon": "acme-icon-1024.png", "characterImage": "acme-mascot.png",
#                 "copyright": "Copyright © 2026 Acme Inc." }
#   (appIcon and characterImage are paths relative to the profile; the character art otherwise
#   comes from NEXT_PUBLIC_BRAND_LOGO under astrid-web's public/.)
#   3. --bundle-id / --app-group / --keychain-group / --team / --display-name / --url-scheme
# The Share extension is <bundleId>.Share; keychainGroup defaults to bundleId.
#
# A RE-IDENTIFIED variant (any bundleId but Whitelabel's) is refused unless it names an
# ios.appIcon, art it names can be found, and it has a URL scheme of its own — otherwise it
# would ship Whitelabel's art or register astrid:// (ADEV-108). Its Mac About box reads
# ios.copyright, else "Copyright © <year> <brand name>. All rights reserved." The previous
# identity is read back from variant.json, which is how a second run finds what to replace.
#
# The URL scheme is the profile's NEXT_PUBLIC_BRAND_APP_URL_SCHEME (apply-brand registers it),
# which is what the deployment returns sign-in to; ios.urlScheme overrides it only for a server
# configured to match. googleClientId is the partner's iOS OAuth client; without one the
# variant registers no Google redirect and draws no Google button (AITD-617). The board-card drag type and the background sync task are re-identified
# as <bundleId>.board-card and <bundleId>.sync, so the two apps never share either (AITD-616).
#
# They are COPIES, so Astrid's files can move on without them. BrandVariantTests fails when a
# base plist gains a key the variant lacks — re-run this script and commit the result.
# scripts/test-make-brand-variant.sh is its self-test.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# shellcheck source=lib/find-web-repo.sh
source "$SCRIPT_DIR/lib/find-web-repo.sh"

PROFILE=""
OVERRIDES=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --bundle-id)      OVERRIDES+=("bundleId=$2"); shift 2 ;;
        --app-group)      OVERRIDES+=("appGroup=$2"); shift 2 ;;
        --keychain-group) OVERRIDES+=("keychainGroup=$2"); shift 2 ;;
        --team)           OVERRIDES+=("developmentTeam=$2"); shift 2 ;;
        --display-name)   OVERRIDES+=("displayName=$2"); shift 2 ;;
        --url-scheme)     OVERRIDES+=("urlScheme=$2"); shift 2 ;;
        --help)           sed -n '3,38p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*)               echo "Unknown option: $1"; exit 1 ;;
        *)                PROFILE="$1"; shift ;;
    esac
done
PROFILE="${PROFILE:-whitelabel-partner}"

# A path is used as given, so a third party needs no astrid-web checkout; a bare name is
# looked up in the sibling one, as before.
if [[ -f "$PROFILE" ]]; then
    PROFILE_PATH="$(cd "$(dirname "$PROFILE")" && pwd)/$(basename "$PROFILE")"
else
    WEB_REPO="$(find_web_repo "$PROJECT_DIR")" || {
        echo "No such profile file, and no astrid-web checkout beside $(basename "$PROJECT_DIR") to look '$PROFILE' up in."
        echo "Pass the profile's path: $0 path/to/$PROFILE.brand.json"
        exit 1
    }
    PROFILE_PATH="$WEB_REPO/brands/${PROFILE}.brand.json"
    [[ -f "$PROFILE_PATH" ]] || { echo "No such brand profile: $PROFILE_PATH"; exit 1; }
fi

OUT="$PROJECT_DIR/Brands/Whitelabel"
mkdir -p "$OUT"
cp "$PROJECT_DIR/Info.plist"                              "$OUT/Info-iOS.plist"
cp "$PROJECT_DIR/Astrid Mac/Info.plist"                   "$OUT/Info-Mac.plist"
cp "$PROJECT_DIR/Astrid/Info.plist"                       "$OUT/Info-Share.plist"
cp "$PROJECT_DIR/Astrid App/Astrid App.entitlements"      "$OUT/Whitelabel-iOS.entitlements"
cp "$PROJECT_DIR/Astrid Mac/Astrid Mac.entitlements"      "$OUT/Whitelabel-Mac.entitlements"
cp "$PROJECT_DIR/Astrid Mac/Astrid Mac Direct.entitlements" "$OUT/Whitelabel-Mac-Direct.entitlements"
cp "$PROJECT_DIR/Astrid/Astrid.entitlements"              "$OUT/Whitelabel-Share.entitlements"

# The brand's values and the partner domain, through the same code path as apply-brand.
BRAND_PLISTS="$OUT/Info-iOS.plist:$OUT/Info-Mac.plist" \
BRAND_ENTITLEMENTS="$OUT/Whitelabel-iOS.entitlements:$OUT/Whitelabel-Mac.entitlements:$OUT/Whitelabel-Mac-Direct.entitlements" \
    "$SCRIPT_DIR/apply-brand.sh" "$PROFILE_PATH" >/dev/null

PB=/usr/libexec/PlistBuddy
set_string() { $PB -c "Delete :$2" "$1" 2>/dev/null || true; $PB -c "Add :$2 string $3" "$1"; }

python3 - "$OUT" "$PROFILE_PATH" "$PROJECT_DIR/Astrid App.xcodeproj/project.pbxproj" ${OVERRIDES[@]+"${OVERRIDES[@]}"} > "$OUT/.identity" <<'PY'
import datetime, json, os, re, sys
out, profile_path, pbxproj = sys.argv[1:4]

# Today's Whitelabel app. A profile without an ios block, and no arguments, reproduces it.
DEFAULTS = {"bundleId": "Graceful-Tools-Inc.Whitelabel", "appGroup": "group.gracefultools.whitelabel",
            "developmentTeam": "34K3P7PD2W", "displayName": "Whitelabel"}
DEFAULT_COPYRIGHT = "Copyright © 2026 Graceful Tools LLC. All rights reserved."
SCHEME = r'[a-z][a-z0-9+.-]*'

profile = json.load(open(profile_path))
env = profile.get('env') or {}
ident = dict(DEFAULTS)
ident.update({k: str(v).strip() for k, v in (profile.get('ios') or {}).items() if str(v).strip()})
for arg in sys.argv[4:]:
    key, _, value = arg.partition('=')
    ident[key] = value
ident.setdefault('keychainGroup', ident['bundleId'])
copyright = ident.pop('copyright', '')   # the Mac About box, not identity (ADEV-108)
ident.pop('googleClientId', None)   # brand configuration, not identity: apply-brand writes it (AITD-617)
for art in ('appIcon', 'characterImage'):   # artwork, installed below (AITD-618)
    ident.pop(art, None)
scheme = (ident.pop('urlScheme', '') or '').strip().lower()
scheme = scheme[:-3] if scheme.endswith('://') else scheme
if scheme and not re.fullmatch(SCHEME, scheme):
    sys.exit('not a URL scheme: %r' % scheme)
name = (env.get('NEXT_PUBLIC_BRAND_NAME') or '').strip() or ident['displayName']

# A re-identified app is someone else's app (ADEV-108). Whatever it does not name would
# otherwise ship as Graceful Tools' Whitelabel app or as Astrid: refuse rather than warn,
# because a warning in a release log is read after the build is on a partner's phone.
reidentified = ident['bundleId'] != DEFAULTS['bundleId']
if reidentified:
    ios = profile.get('ios') or {}
    if not str(ios.get('appIcon') or '').strip():
        sys.exit('%s is its own app but the profile names no ios.appIcon: it would ship the '
                 'Whitelabel icon. Add a 1024x1024 PNG beside the profile.' % ident['bundleId'])
    profile_scheme = (env.get('NEXT_PUBLIC_BRAND_APP_URL_SCHEME') or '').strip().lower()
    profile_scheme = profile_scheme[:-3] if profile_scheme.endswith('://') else profile_scheme
    if not scheme and not re.fullmatch(SCHEME, profile_scheme):
        sys.exit('%s is its own app but the profile has no valid NEXT_PUBLIC_BRAND_APP_URL_SCHEME: '
                 'it would register astrid://, and sign-in returns to the server\'s scheme. Set the '
                 'deployment\'s value in the profile, or pass --url-scheme.' % ident['bundleId'])
copyright = copyright or ('Copyright © %d %s. All rights reserved.' % (datetime.date.today().year, name)
                          if reidentified else DEFAULT_COPYRIGHT)
ident['brandName'] = name
apple = env.get('NEXT_PUBLIC_BRAND_ENABLE_AUTH_APPLE', 'true').strip().lower() != 'false'

record = os.path.join(out, 'variant.json')
previous = dict(DEFAULTS, keychainGroup=DEFAULTS['bundleId'], brandName=DEFAULTS['displayName'])
if os.path.isfile(record):
    previous.update(json.load(open(record)))

def rewrite(path, fn):
    text = open(path, encoding='utf-8').read()
    new = fn(text)
    if new != text:
        open(path, 'w', encoding='utf-8').write(new)

def entitlements(text):
    text = text.replace('group.gracefultools.astrid', ident['appGroup'])
    text = text.replace('$(AppIdentifierPrefix)Graceful-Tools-Inc.Astrid-App', '$(AppIdentifierPrefix)' + ident['keychainGroup'])
    # Drop Astrid's own domains; the partner's were added by apply-brand.
    text = re.sub(r'\n\s*<string>(applinks|webcredentials):(www\.)?astrid\.cc</string>', '', text)
    if not apple:   # the partner turns Sign in with Apple off; the profile never asks for it
        text = re.sub(r'\n\s*<key>com\.apple\.developer\.applesignin</key>\s*<array>.*?</array>', '', text, flags=re.S)
    # Push is on for Astrid's App ID only. A variant that asked for it would fail to sign; without
    # it the app keeps its local alerts (ADEV-1745).
    text = re.sub(r'\n\s*<key>(com\.apple\.developer\.)?aps-environment</key>\s*<string>[^<]*</string>', '', text)
    return text

for e in ('Whitelabel-iOS.entitlements', 'Whitelabel-Mac.entitlements', 'Whitelabel-Mac-Direct.entitlements',
          'Whitelabel-Share.entitlements'):
    rewrite(os.path.join(out, e), entitlements)

# The permission prompts are the first words a partner's user reads, and Astrid's name them
# (AITD-512). Text-level, so the rest of each copy stays byte-for-byte Astrid's;
# BrandVariantTests compares them back after the same swap.
def plist(text):
    text = re.sub(r'(<key>NS\w*UsageDescription</key>\s*<string>)([^<]*)(</string>)',
                  lambda m: m.group(1) + m.group(2).replace('Astrid', name) + m.group(3), text)
    # The Share extension's name, shown under its icon in the share sheet.
    text = re.sub(r'(<key>CFBundleDisplayName</key>\s*<string>)Astrid', lambda m: m.group(1) + name, text)
    # The Mac Services item (AITD-513): its menu title, and the port AppKit delivers it to,
    # which is named after the app. NSMessage is the Swift selector and stays addToAstrid.
    text = re.sub(r'(<key>NSMenuItem</key>\s*<dict>\s*<key>default</key>\s*<string>)([^<]*)',
                  lambda m: m.group(1) + m.group(2).replace('Astrid', ident['displayName']), text)
    text = re.sub(r'(<key>NSPortName</key>\s*<string>)Astrid(</string>)',
                  lambda m: m.group(1) + ident['displayName'] + m.group(2), text)
    # System identifiers two installed apps must not share (AITD-616).
    text = text.replace('<string>cc.astrid.board-card</string>', '<string>%s.board-card</string>' % ident['bundleId'])
    text = text.replace('<string>cc.astrid.app.sync</string>', '<string>%s.sync</string>' % ident['bundleId'])
    if scheme:
        text = re.sub(r'(<key>CFBundleURLName</key>\s*<string>cc\.astrid\.app</string>\s*<key>CFBundleURLSchemes</key>\s*<array>\s*<string>)[^<]*',
                      lambda m: m.group(1) + scheme, text)
    # The app's own URL type is named for the app (ADEV-108). Last, because the scheme
    # rewrites above and apply-brand find Astrid's URL type by this name.
    text = re.sub(r'(<key>CFBundleURLName</key>\s*<string>)cc\.astrid\.app(</string>)',
                  lambda m: m.group(1) + ident['bundleId'] + m.group(2), text)
    return text

for p in ('Info-iOS.plist', 'Info-Mac.plist', 'Info-Share.plist'):
    rewrite(os.path.join(out, p), plist)

# The Whitelabel build configurations, and only those. Each value is replaced where it still
# holds the PREVIOUS identity, so an unrelated setting that happens to share a configuration
# (a test target's own bundle ID) is never touched.
def q(value):   # pbxproj quoting, as Xcode writes it: a hyphen or a space is quoted
    return value if re.fullmatch(r'[A-Za-z0-9_./]+', value) else '"%s"' % value

def configuration(m):
    body = m.group(0)
    body = re.sub(r'(PRODUCT_BUNDLE_IDENTIFIER = )"?%s(\.[A-Za-z0-9.-]+)?"?;' % re.escape(previous['bundleId']),
                  lambda b: b.group(1) + q(ident['bundleId'] + (b.group(2) or '')) + ';', body)
    body = body.replace('DEVELOPMENT_TEAM = %s;' % previous['developmentTeam'], 'DEVELOPMENT_TEAM = %s;' % ident['developmentTeam'])
    body = re.sub(r'(INFOPLIST_KEY_CFBundleDisplayName = )[^;]*;', lambda b: b.group(1) + q(ident['displayName']) + ';', body)
    body = body.replace('PRODUCT_NAME = %s;' % q(previous['displayName']), 'PRODUCT_NAME = %s;' % q(ident['displayName']))
    body = body.replace('/%s.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/%s"' % (previous['displayName'], previous['displayName']),
                        '/%s.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/%s"' % (ident['displayName'], ident['displayName']))
    # Only where Astrid sets one (the apps); the Share extension's stays empty.
    body = re.sub(r'(INFOPLIST_KEY_NSHumanReadableCopyright = )(?!"";)[^;]+;', lambda b: b.group(1) + q(copyright) + ';', body)
    body = re.sub(r'(INFOPLIST_KEY_NS\w*UsageDescription = ")%s ' % re.escape(previous['brandName']),
                  lambda b: b.group(1) + name + ' ', body)
    return body

rewrite(pbxproj, lambda s: re.sub(r'/\* Whitelabel \*/ = \{\s*isa = XCBuildConfiguration;.*?name = Whitelabel;',
                                  configuration, s, flags=re.S))

with open(record, 'w') as f:
    json.dump(ident, f, indent=2, sort_keys=True)
    f.write('\n')
# For the shell: the plist identity keys, which PlistBuddy writes exactly as before.
print(ident['displayName']); print(ident['appGroup']); print('' if apple else ' (apple sign-in removed)'); print(scheme)
PY

{ read -r DISPLAY_NAME; read -r APP_GROUP; read -r APPLE_NOTE; read -r URL_SCHEME; } < "$OUT/.identity"
rm -f "$OUT/.identity"

# Identity in the plists: name and App Group.
set_string "$OUT/Info-iOS.plist"   CFBundleDisplayName "$DISPLAY_NAME"
set_string "$OUT/Info-iOS.plist"   AppGroupIdentifier  "$APP_GROUP"
set_string "$OUT/Info-Share.plist" AppGroupIdentifier  "$APP_GROUP"
if [[ -n "$URL_SCHEME" ]]; then   # ios.urlScheme / --url-scheme beat the profile's scheme
    set_string "$OUT/Info-iOS.plist" BrandURLScheme "$URL_SCHEME"
    set_string "$OUT/Info-Mac.plist" BrandURLScheme "$URL_SCHEME"
fi

# Artwork (AITD-618). The partner's art lives in PartnerArt-iOS / PartnerArt-Mac.xcassets, which
# only the Whitelabel configurations compile; Astrid's lives in AstridArt-*, which they exclude
# (EXCLUDED_SOURCE_FILE_NAMES), so neither app carries the other's. Art the profile does not
# name, or that cannot be found, leaves the committed art as it is.
WEB_PUBLIC="$(find_web_repo "$PROJECT_DIR" 2>/dev/null)/public" || WEB_PUBLIC=""
python3 - "$PROJECT_DIR" "$PROFILE_PATH" "$OUT/variant.json" "$WEB_PUBLIC" <<'PY'
import json, os, shutil, subprocess, sys, tempfile
root, profile_path, record, web_public = sys.argv[1:5]
# Art a re-identified app names but that cannot be found is refused, not skipped: skipping
# keeps the Whitelabel app's art in someone else's app (ADEV-108).
reidentified = json.load(open(record))['bundleId'] != 'Graceful-Tools-Inc.Whitelabel'
profile = json.load(open(profile_path))
ios, env = profile.get('ios') or {}, profile.get('env') or {}
here = os.path.dirname(profile_path)
catalogs = [os.path.join(root, 'Astrid App', 'PartnerArt-iOS.xcassets'), os.path.join(root, 'Astrid Mac', 'PartnerArt-Mac.xcassets')]

def sips(*args):
    out = subprocess.run(['sips', *args], capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit('sips failed: ' + out.stderr.strip())
    return out.stdout

def found(path, what):
    if path and os.path.isfile(path):
        return path
    if path and reidentified:
        sys.exit(f"{what} {path} not found — refusing to ship the Whitelabel art in another app")
    if path:
        print(f"  ! {what} {path} not found — the committed art is unchanged")
    return None

# The app icon: one 1024-px PNG, every size the Whitelabel icon sets name.
icon = found(os.path.join(here, ios['appIcon']) if ios.get('appIcon') else None, 'ios.appIcon')
if icon:
    info = sips('-g', 'pixelWidth', '-g', 'pixelHeight', '-g', 'hasAlpha', icon)
    if 'pixelWidth: 1024' not in info or 'pixelHeight: 1024' not in info:
        sys.exit(f'ios.appIcon must be 1024x1024 pixels: {icon}')
    work = tempfile.mkdtemp()
    flat = os.path.join(work, 'flat.png')
    if 'hasAlpha: yes' in info:   # App Store Connect rejects an iOS icon with an alpha channel
        sips('-s', 'format', 'jpeg', '-s', 'formatOptions', 'best', icon, '--out', os.path.join(work, 'flat.jpg'))
        sips('-s', 'format', 'png', os.path.join(work, 'flat.jpg'), '--out', flat)
    else:
        shutil.copy(icon, flat)
    for catalog in catalogs:
        iconset = os.path.join(catalog, 'AppIcon-Whitelabel.appiconset')
        source = flat if catalog.endswith('iOS.xcassets') else icon    # the Mac icon may keep its alpha
        for image in json.load(open(os.path.join(iconset, 'Contents.json')))['images']:
            if 'filename' not in image:
                continue
            px = round(float(image['size'].split('x')[0]) * int(image['scale'].rstrip('x')))
            sips('-s', 'format', 'png', '-z', str(px), str(px), source, '--out', os.path.join(iconset, image['filename']))
    shutil.rmtree(work)
    print(f"  icon: {os.path.basename(icon)} → AppIcon-Whitelabel (iOS and Mac)")

# The character art, named after its file — the asset name Brand.characterImage resolves.
logo = env.get('NEXT_PUBLIC_BRAND_LOGO', '').strip()
if ios.get('characterImage'):
    art = found(os.path.join(here, ios['characterImage']), 'ios.characterImage')
elif logo and os.path.splitext(os.path.basename(logo))[0] != 'astrid-character':
    # Beside a profile in astrid-web's brands/, public/ is its sibling; a profile passed by
    # path from anywhere else falls back to the paired astrid-web checkout's public/.
    beside = os.path.join(here, '..', 'public', logo.lstrip('/'))
    paired = os.path.join(web_public, logo.lstrip('/')) if web_public.strip('/') else ''
    art = found(beside if os.path.isfile(beside) or not os.path.isfile(paired) else paired, 'NEXT_PUBLIC_BRAND_LOGO')
else:
    art = None
if art:
    stem, ext = os.path.splitext(os.path.basename(art))
    for catalog in catalogs:
        for entry in os.listdir(catalog):     # the previous partner's character goes
            if entry.endswith('.imageset') and entry != stem + '.imageset':
                shutil.rmtree(os.path.join(catalog, entry))
        imageset = os.path.join(catalog, stem + '.imageset')
        os.makedirs(imageset, exist_ok=True)
        shutil.copyfile(art, os.path.join(imageset, stem + ext))
        with open(os.path.join(imageset, 'Contents.json'), 'w') as f:
            f.write('{\n  "images" : [\n    {\n      "filename" : "%s",\n      "idiom" : "universal"\n    }\n  ],\n'
                    '  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n' % (stem + ext))
    print(f"  character: {stem} (iOS and Mac)")
PY

echo "  identity: $DISPLAY_NAME, $APP_GROUP$APPLE_NOTE"
echo "✓ Brands/Whitelabel regenerated from Astrid's files + $(basename "$PROFILE_PATH")"
