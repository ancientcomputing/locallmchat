#!/usr/bin/env bash
set -euo pipefail

# release-macos.sh — the macOS release of LocalLM Chat: the app, signed with Developer ID (hardened runtime,
# App Sandbox off so Settings can offer "Allow external programs"), notarized and stapled, in a signed,
# notarized drag-to-Applications DMG with its checksum. Laid out like LocalLM Lab's release-macos.sh.
#
#   VERSION=1.0.0 scripts/release-macos.sh
#
#   VERSION           required; stamped into the app's Info.plist (CFBundleShortVersionString, CFBundleVersion)
#   APP_IDENTITY      required: your "Developer ID Application" codesign identity, by name or SHA-1 (SIGN_IDENTITY
#                     also works). `security find-identity -v -p codesigning` lists them
#   KEYCHAIN_PROFILE  required unless both NOTARIZE_* are 0: a notarytool keychain profile (NOTARY_PROFILE also
#                     works). Create it once with `xcrun notarytool store-credentials`; no credentials live here
#   TEAM_ID           passed to notarytool when set
#   NOTARIZE_APP      1 (default) | 0 — notarize and staple the app
#   NOTARIZE_DMG      1 (default) | 0 — notarize and staple the DMG
#                     With both 0, nothing is sent to Apple; Gatekeeper refuses the result until it's notarized.
#   DEVELOPER_DIR     Xcode to build with (default: xcode-select's)
#
# Settings you use every time can go in release.local.env next to Package.swift (git ignores it), as
# `APP_IDENTITY=…` lines; the environment wins over it.
#
# Output, in dist/:
#   LocalLM Chat.app                      notarized and stapled
#   LocalLM-Chat-<VERSION>-arm64.dmg      signed, notarized and stapled
#   LocalLM-Chat-<VERSION>-arm64.dmg.sha256
#
# It builds from scratch with packaging/build-and-sign.sh (CONFIG=release SANDBOX=0 HARDENED=1), which
# also compiles the app icon and refuses a release binary that still contains development hooks. The Mac App
# Store build is separate (sandboxed). Quit LocalLM Chat first: the build replaces dist/LocalLM Chat.app.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="LocalLM Chat"
VERSION="${VERSION:-}"
LOCAL_ENV="$REPO_ROOT/release.local.env"
if [[ -f "$LOCAL_ENV" ]]; then
  while IFS='=' read -r key value; do
    if [[ "$key" =~ ^(APP_IDENTITY|KEYCHAIN_PROFILE|TEAM_ID)$ && -z "${!key:-}" ]]; then printf -v "$key" '%s' "$value"; fi
  done < <(grep -E '^[A-Z_]+=' "$LOCAL_ENV")
fi
APP_IDENTITY="${APP_IDENTITY:-${SIGN_IDENTITY:-}}"
KEYCHAIN_PROFILE="${KEYCHAIN_PROFILE:-${NOTARY_PROFILE:-}}"
TEAM_ID="${TEAM_ID:-}"
NOTARIZE_APP="${NOTARIZE_APP:-1}"
NOTARIZE_DMG="${NOTARIZE_DMG:-1}"
[[ -n "$APP_IDENTITY" ]] || { echo "Set APP_IDENTITY to your Developer ID Application identity (or put it in release.local.env)." >&2; exit 1; }
[[ -n "$KEYCHAIN_PROFILE" || ( "$NOTARIZE_APP" == 0 && "$NOTARIZE_DMG" == 0 ) ]] \
  || { echo "Set KEYCHAIN_PROFILE to your notarytool keychain profile, or NOTARIZE_APP=0 NOTARIZE_DMG=0." >&2; exit 1; }
DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
export DEVELOPER_DIR

DIST_DIR="$REPO_ROOT/dist"
BUILD_DIR="$REPO_ROOT/build/macos-release"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
APP_ZIP="$BUILD_DIR/${APP_NAME}-${VERSION}.zip"
DMG_STAGE_DIR="$BUILD_DIR/dmg-stage"
# No space in the DMG's name: GitHub turns one into a dot when it's uploaded, and the .sha256 file then names a file
# that isn't there.
DMG_PATH="$DIST_DIR/${APP_NAME// /-}-${VERSION}-arm64.dmg"

step() { printf '\n== %s\n' "$*"; }

require_command() {
  command -v "$1" >/dev/null 2>&1 || { echo "$1 is required" >&2; exit 1; }
}

# Notarizes $1; on a rejection, prints Apple's log and stops.
notarize_and_wait() {
  local artifact="$1" out id status
  echo "Submitting for notarization: $artifact"
  local args=(--keychain-profile "$KEYCHAIN_PROFILE" --wait --output-format json)
  [[ -n "$TEAM_ID" ]] && args+=(--team-id "$TEAM_ID")
  out="$(xcrun notarytool submit "$artifact" "${args[@]}")"
  id="$(python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$out")"
  status="$(python3 -I -c 'import json,sys; print(json.load(sys.stdin)["status"])' <<<"$out")"
  echo "Notarization $id: $status"
  if [[ "$status" != "Accepted" ]]; then
    xcrun notarytool log "$id" --keychain-profile "$KEYCHAIN_PROFILE" || true
    exit 1
  fi
}

[[ -n "$VERSION" ]] || { echo "Set VERSION=x.y.z" >&2; exit 1; }

for c in swift codesign ditto hdiutil shasum spctl xcrun python3; do require_command "$c"; done

if ! security find-identity -v -p codesigning | grep -F "$APP_IDENTITY" >/dev/null 2>&1; then
  echo "APP_IDENTITY is not installed or is not valid for codesigning: $APP_IDENTITY" >&2
  security find-identity -v -p codesigning || true
  exit 1
fi

if [[ "$NOTARIZE_APP" == "1" || "$NOTARIZE_DMG" == "1" ]] \
   && ! xcrun notarytool history --keychain-profile "$KEYCHAIN_PROFILE" >/dev/null 2>&1; then
  echo "KEYCHAIN_PROFILE is not usable: $KEYCHAIN_PROFILE" >&2
  echo "Create it with: xcrun notarytool store-credentials $KEYCHAIN_PROFILE (or unlock the login keychain)" >&2
  exit 1
fi

if pgrep -f "$APP_DIR/Contents/MacOS/" >/dev/null 2>&1; then
  echo "LocalLM Chat is running from $APP_DIR: quit it first (the build replaces it)" >&2
  exit 1
fi

step "Cleaning release artifacts"
rm -rf "$BUILD_DIR" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

step "Building and signing $APP_NAME $VERSION (Developer ID, hardened runtime, no App Sandbox)"
CONFIG=release SANDBOX=0 HARDENED=1 VERSION="$VERSION" APP_IDENTITY="$APP_IDENTITY" \
  "$REPO_ROOT/packaging/build-and-sign.sh"

step "Checking the app"
codesign -d --verbose=2 "$APP_DIR" 2>&1 | grep -E "Authority=Developer ID Application" >/dev/null \
  || { echo "The app isn't signed with a Developer ID identity." >&2; exit 1; }
codesign -d --verbose=2 "$APP_DIR" 2>&1 | grep -E "flags=.*runtime" >/dev/null \
  || { echo "The app isn't signed with the hardened runtime." >&2; exit 1; }
if codesign -d --entitlements - "$APP_DIR" 2>/dev/null | grep -q "app-sandbox"; then
  echo "The DMG release must not be sandboxed." >&2; exit 1
fi
built="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
[[ "$built" == "$VERSION" ]] || { echo "The app's version is $built, not $VERSION." >&2; exit 1; }
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
for f in LICENSE NOTICE THIRD-PARTY-NOTICES.txt; do
  [[ -s "$APP_DIR/Contents/Resources/$f" ]] || { echo "The app has no $f: a copy you give out needs it." >&2; exit 1; }
done

if [[ "$NOTARIZE_APP" == "1" ]]; then
  step "Notarizing and stapling the app"
  ditto -c -k --keepParent "$APP_DIR" "$APP_ZIP"
  notarize_and_wait "$APP_ZIP"
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
  spctl -a -vv --type execute "$APP_DIR"
else
  step "Skipping app notarization (NOTARIZE_APP=$NOTARIZE_APP)"
fi

step "Creating the drag-to-Applications DMG"
rm -rf "$DMG_STAGE_DIR"
mkdir -p "$DMG_STAGE_DIR"
ditto "$APP_DIR" "$DMG_STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE_DIR/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE_DIR" -fs HFS+ -format UDZO -ov "$DMG_PATH" >/dev/null
codesign --force --timestamp --sign "$APP_IDENTITY" "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"

if [[ "$NOTARIZE_DMG" == "1" ]]; then
  step "Notarizing and stapling the DMG"
  notarize_and_wait "$DMG_PATH"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  step "Gatekeeper"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG_PATH"
else
  step "Skipping DMG notarization (NOTARIZE_DMG=$NOTARIZE_DMG): Gatekeeper refuses it until it's notarized"
fi

# A bare filename, so `shasum -a 256 -c <file>.sha256` works from the folder the DMG is downloaded to.
( cd "$DIST_DIR" && shasum -a 256 "$(basename "$DMG_PATH")" > "$(basename "$DMG_PATH").sha256" )

step "Release artifacts"
echo "$APP_DIR"
echo "$DMG_PATH"
echo "$DMG_PATH.sha256"
