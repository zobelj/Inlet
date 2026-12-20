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
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# mediaremote-adapter (Vendor/): system-wide Now Playing for any app. Apple's
# /usr/bin/perl loads this framework, since perl may still use MediaRemote.
MRA=Vendor/mediaremote-adapter
MRA_FW="$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
mkdir -p "$MRA_FW/Versions/A/Resources"
MRA_SOURCES=()
for f in env get globals keys now_playing repeat seek send shuffle speed stream commands test; do
  MRA_SOURCES+=("$MRA/src/adapter/$f.m")
done
MRA_SOURCES+=("$MRA/src/private/MediaRemote.m" "$MRA/src/utility/Debounce.m" "$MRA/src/utility/helpers.m")
clang -dynamiclib -O2 -fobjc-arc -fvisibility=default -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 \
  -I"$MRA/include" -I"$MRA/src" \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
  -o "$MRA_FW/Versions/A/MediaRemoteAdapter" "${MRA_SOURCES[@]}"
cat > "$MRA_FW/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.inlet.MediaRemoteAdapter</string>
  <key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>0.9.1</string>
  <key>CFBundleVersion</key><string>0.9.1</string>
</dict></plist>
PLIST
ln -s A "$MRA_FW/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$MRA_FW/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$MRA_FW/Resources"
cp "$MRA/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/mediaremote-adapter.pl"
cp "$MRA/LICENSE" "$APP/Contents/Resources/mediaremote-adapter-LICENSE.txt"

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
sign "$MRA_FW"
sign "$APP"

echo "Built $APP ($VERSION, build $BUILD)"
