#!/usr/bin/env bash
# Builds Inlet.app into ./build. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/Inlet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Inlet" "$APP/Contents/MacOS/Inlet"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# macOS ties permissions (Accessibility, Camera, Automation) to the signature.
# Ad-hoc signatures change every build, so permissions reset on each rebuild.
# Set SIGN_IDENTITY to a certificate name (see README) to keep them.
IDENTITY="${SIGN_IDENTITY:-"Inlet Local Signing"}"
if security find-identity -v -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "note: signing identity '$IDENTITY' not found; using ad-hoc signature (permissions reset each build)"
  codesign --force --sign - "$APP"
fi

echo "Built $APP"
