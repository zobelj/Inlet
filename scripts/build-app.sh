#!/usr/bin/env bash
# Builds Inlet.app into ./build.
#
#   scripts/build-app.sh [debug|release]
#
# Environment:
#   SIGN_IDENTITY  Code-signing identity (default "Inlet Local Signing"; falls back to ad-hoc).
#   UNIVERSAL=1    Build a universal binary (Apple silicon + Intel).
#   MARKETING_VERSION / BUILD_NUMBER  Override VERSION file / commit-count build number.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
ARCH_FLAGS=()
[[ "${UNIVERSAL:-0}" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)

swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/Inlet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Inlet" "$APP/Contents/MacOS/Inlet"
cp Resources/Info.plist "$APP/Contents/Info.plist"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# Version: marketing version from VERSION, build number from the commit count
# (Sparkle compares build numbers, so they must only ever go up).
VERSION="${MARKETING_VERSION:-$(cat VERSION)}"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString $VERSION" \
  -c "Set :CFBundleVersion $BUILD" \
  "$APP/Contents/Info.plist"

# macOS ties permissions (Accessibility, Camera, Automation) to the signature.
# Ad-hoc signatures change every build, so permissions reset on each rebuild.
# Use a stable certificate (see README) to keep them.
IDENTITY="${SIGN_IDENTITY:-"Inlet Local Signing"}"
if ! security find-identity -v -p codesigning | grep -q "\"$IDENTITY\""; then
  echo "note: signing identity '$IDENTITY' not found; using ad-hoc signature (permissions reset each build)"
  IDENTITY="-"
fi
sign() { codesign --force --sign "$IDENTITY" "$@"; }

# Sign inside-out: Sparkle's helpers, then the framework, then the app.
FW="$APP/Contents/Frameworks/Sparkle.framework"
sign "$FW/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$FW/Versions/B/XPCServices/Downloader.xpc"
sign "$FW/Versions/B/Autoupdate"
sign "$FW/Versions/B/Updater.app"
sign "$FW"
sign "$APP"

echo "Built $APP ($VERSION, build $BUILD)"
