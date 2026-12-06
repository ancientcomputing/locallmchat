#!/usr/bin/env bash
set -euo pipefail

# Builds the DMG release of LocalLM Chat. The release is scripts/release-macos.sh; this runs it with the version
# in packaging/Info.plist and this script's older settings:
#
#   DMG_IDENTITY    → APP_IDENTITY       (required, or in release.local.env)
#   NOTARY_PROFILE  → KEYCHAIN_PROFILE   (required to notarize, or in release.local.env)
#   NOTARIZE=0      → NOTARIZE_APP=0 NOTARIZE_DMG=0: nothing is sent to Apple
#
# Output: dist/LocalLM Chat-<version>-arm64.dmg, its .sha256, and dist/LocalLM Chat.app.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NOTARIZE="${NOTARIZE:-1}"
export VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SCRIPT_DIR/Info.plist")}"
[[ -n "${DMG_IDENTITY:-}" ]] && export APP_IDENTITY="$DMG_IDENTITY"
[[ -n "${NOTARY_PROFILE:-}" ]] && export KEYCHAIN_PROFILE="$NOTARY_PROFILE"
export NOTARIZE_APP="${NOTARIZE_APP:-$NOTARIZE}" NOTARIZE_DMG="${NOTARIZE_DMG:-$NOTARIZE}"
exec "$SCRIPT_DIR/../scripts/release-macos.sh"
