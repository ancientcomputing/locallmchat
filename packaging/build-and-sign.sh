#!/usr/bin/env bash
set -euo pipefail

# Builds and signs "LocalLM Chat.app" (unnotarized, local use). Works with either way of getting the SDK:
#   - binary (the published SDK release): Core and Inference are .frameworks next to the binary,
#     each carrying its own resource bundles (the MLX Metal shaders);
#   - source (path dependencies): Core and Inference are dynamic libraries next to the binary, and
#     the MLX runtime's resource bundles go in Contents/Resources, where SwiftPM's lookup finds them
#     (building the SDK from source needs the Metal Toolchain).
# Needs Xcode 27 (Swift 6.4).
#
#   APP_IDENTITY  codesigning identity (default: the first "Apple Development" identity; "-" = ad hoc)
#   CONFIG        debug | release | bench (default: release). Script mode (LOCALLMCHAT_SMOKE) and the other
#                 LOCALLMCHAT_* development hooks exist only in debug builds; a release binary that
#                 contains them is refused. bench: compiled as release (optimized, MLX's C++ included) with
#                 the development hooks, for runs that time the model (qualify/long-chat): a debug build
#                 decoded Inkling 2 Mini at 24 tokens a second where release does 73 (2026-11-30). Never shipped.
#   SANDBOX       1 (default) | 0 — 0 signs without App Sandbox, for development only: the app can
#                 then use an existing model cache (LOCALLMCHAT_MODEL_CACHE) instead of downloading
#   HARDENED      0 (default) | 1 — the hardened runtime and secure timestamps on every signature, as
#                 notarization needs; with SANDBOX=0 it signs with the DMG entitlements
#                 (packaging/make-dmg.sh sets both)
#   VERSION       the version to stamp into the built app's Info.plist (CFBundleShortVersionString and
#                 CFBundleVersion); default: packaging/Info.plist's (scripts/release-macos.sh sets it)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="LocalLM Chat"
BIN_NAME="LocalLMChat"
CONFIG="${CONFIG:-release}"
DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
export DEVELOPER_DIR
APP_IDENTITY="${APP_IDENTITY:-$(security find-identity -v -p codesigning | grep 'Apple Development' | head -1 | sed -E 's/.*"(.*)".*/\1/' || true)}"
APP_IDENTITY="${APP_IDENTITY:--}"

BUILD_DIR="$APP_ROOT/build"
APP_DIR="$APP_ROOT/dist/${APP_NAME}.app"

# The SDK from source compiles MLX's Metal shaders, which needs the Metal Toolchain.
if ! METAL="$(xcrun -f metal 2>/dev/null)" || [[ ! -x "$METAL" ]]; then
  echo "error: the Metal Toolchain isn't installed. Install it with:" >&2
  echo "  xcodebuild -downloadComponent MetalToolchain" >&2
  exit 1
fi

SWIFT_CONFIG="$CONFIG"
EXTRA_FLAGS=()
if [[ "$CONFIG" == "bench" ]]; then
  # Release optimization; DEBUG and SCRIPT_MODE as a debug build has them. Its own build folder, so it never mixes
  # with a release build's objects.
  SWIFT_CONFIG=release
  EXTRA_FLAGS=(-Xswiftc -DDEBUG -Xswiftc -DSCRIPT_MODE)
  BUILD_DIR="$BUILD_DIR/bench"
fi

# Every build starts from scratch: the build folder is deleted, and nothing comes from SwiftPM's shared cache
# (--disable-dependency-cache). An SDK release re-published under the same version has new checksums, and a
# build folder or shared cache that kept the old zip refuses it ("artifact of binary target … has changed
# checksum"); a cleared build folder alone isn't enough when the shared cache still has the old zip. The build
# cache also records the Metal Toolchain's path, which changes after a restart or an Xcode update.
rm -rf "$BUILD_DIR/swift"
SWIFT_FLAGS=(--package-path "$APP_ROOT" -c "$SWIFT_CONFIG" --arch arm64 --build-path "$BUILD_DIR/swift"
             --disable-dependency-cache)

rm -rf "$APP_DIR"
mkdir -p "$BUILD_DIR" "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

swift build "${SWIFT_FLAGS[@]}" ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
BIN_DIR="$(swift build "${SWIFT_FLAGS[@]}" ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)"

# A release build is what ships (DMG, Mac App Store): it must not contain script mode or the other
# development hooks, which are compiled only into debug builds (#if DEBUG). Refuse one that does.
if [[ "$CONFIG" == "release" ]]; then
  if LEAKED="$(strings - "$BIN_DIR/$BIN_NAME" | grep -oE 'LOCALLMCHAT_[A-Z_]+' | sort -u)" && [[ -n "$LEAKED" ]]; then
    echo "error: the release binary contains development hooks: $(echo $LEAKED)" >&2
    echo "  They belong behind #if DEBUG; build with CONFIG=debug for script runs." >&2
    exit 1
  fi
  echo "Release binary checked: no development hooks"
fi

cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
# The licenses go with every copy of the app. (LICENSE and NOTICE are in the public repo only.)
for f in "$APP_ROOT/LICENSE" "$APP_ROOT/NOTICE" "$SCRIPT_DIR/THIRD-PARTY-NOTICES.txt"; do
  [[ -f "$f" ]] && cp "$f" "$APP_DIR/Contents/Resources/"
done
if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP_DIR/Contents/Info.plist"
  echo "Version: $VERSION"
fi
# The app icon (Resources/app-icon.svg, rendered by generate_app_icon.py): actool compiles the asset
# catalog into Assets.car (CFBundleIconName, which System Settings' privacy panes read) and
# AppIcon.icns (CFBundleIconFile, for Finder and the Dock), as LocalLM Lab does.
xcrun actool --output-format human-readable-text --errors \
  --app-icon AppIcon \
  --output-partial-info-plist "$BUILD_DIR/icon-partial.plist" \
  --platform macosx --minimum-deployment-target 27.0 \
  --compile "$APP_DIR/Contents/Resources" \
  "$SCRIPT_DIR/Resources/Assets.xcassets" > /dev/null
cp "$BIN_DIR/$BIN_NAME" "$APP_DIR/Contents/MacOS/$BIN_NAME"
# A release binary must not carry this Mac's paths: drop the debug map (object file paths) and local symbols,
# then refuse one that still names the build folder or a home folder.
if [[ "$CONFIG" == "release" ]]; then
  strip -S -x "$APP_DIR/Contents/MacOS/$BIN_NAME"
  if LEFT="$(strings - "$APP_DIR/Contents/MacOS/$BIN_NAME" | grep -E "/Users/|$APP_ROOT" | head -5)" && [[ -n "$LEFT" ]]; then
    echo "error: the release binary still contains build paths:" >&2; echo "$LEFT" | sed 's/^/  /' >&2; exit 1
  fi
  echo "Release binary stripped: no build paths"
fi
shopt -s nullglob
for lib in "$BIN_DIR"/*.dylib; do cp "$lib" "$APP_DIR/Contents/MacOS/"; done
for bundle in "$BIN_DIR"/*.bundle; do cp -R "$bundle" "$APP_DIR/Contents/Resources/"; done
FRAMEWORKS=()
for fw in "$BIN_DIR"/LocalLMLabSDK*.framework; do
  name="$(basename "$fw")"
  cp -R "$fw" "$APP_DIR/Contents/MacOS/$name"
  # The published xcframework zips carry AppleDouble/xattr detritus that breaks signing.
  find "$APP_DIR/Contents/MacOS/$name" -name '._*' -delete
  xattr -cr "$APP_DIR/Contents/MacOS/$name"
  FRAMEWORKS+=("$APP_DIR/Contents/MacOS/$name")
done
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

echo "Signing as: $APP_IDENTITY"
SIGN=(codesign --force --sign "$APP_IDENTITY")
if [[ "${HARDENED:-0}" == "1" ]]; then
  SIGN+=(--options runtime --timestamp)
  echo "Hardened runtime, secure timestamps"
fi
ENT="$SCRIPT_DIR/LocalLMChat.entitlements"
if [[ "${SANDBOX:-1}" == "0" && "${HARDENED:-0}" == "1" ]]; then
  ENT="$SCRIPT_DIR/LocalLMChat-dmg.entitlements"
  echo "DMG build: App Sandbox OFF, hardened runtime ON"
elif [[ "${SANDBOX:-1}" == "0" ]]; then
  ENT="$BUILD_DIR/LocalLMChat-dev.entitlements"
  # Debug builds may be inspected (get-task-allow), so the soak run's `leaks` can read the app's memory
  # (qualify/soak.sh). Never in a release build.
  DEBUGGABLE=""
  [[ "$CONFIG" == "debug" || "$CONFIG" == "bench" ]] && DEBUGGABLE='<key>com.apple.security.get-task-allow</key><true/>'
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>%s</dict></plist>\n' "$DEBUGGABLE" > "$ENT"
  echo "Development build: App Sandbox OFF${DEBUGGABLE:+, debuggable}"
fi
for lib in "$APP_DIR"/Contents/MacOS/*.dylib; do "${SIGN[@]}" "$lib"; done
# Frameworks inside-out: nested bundles, the framework binary, then the framework.
for fw in ${FRAMEWORKS[@]+"${FRAMEWORKS[@]}"}; do  # (empty-array safe under set -u in bash 3.2)
  while IFS= read -r b; do "${SIGN[@]}" "$b"; done < <(find "$fw" -type d -name '*.bundle')
  "${SIGN[@]}" "$fw/$(basename "$fw" .framework)"
  "${SIGN[@]}" "$fw"
done
"${SIGN[@]}" --entitlements "$ENT" "$APP_DIR/Contents/MacOS/$BIN_NAME"
"${SIGN[@]}" --entitlements "$ENT" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
echo "$APP_DIR"
