#!/usr/bin/env bash
# Packages build/Inlet.app into a drag-to-Applications disk image.
#
#   scripts/make-dmg.sh <output.dmg>
#
# Environment:
#   SIGN_IDENTITY  Code-signing identity for the image (default "Inlet Local Signing";
#                  left unsigned if not found).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:?usage: scripts/make-dmg.sh <output.dmg>}"
APP="build/Inlet.app"
[[ -d "$APP" ]] || { echo "error: $APP not found; run scripts/build-app.sh first" >&2; exit 1; }

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Inlet.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$OUT"
hdiutil create -volname Inlet -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" > /dev/null

IDENTITY="${SIGN_IDENTITY:-"Inlet Local Signing"}"
if security find-identity -v -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$OUT"
else
  echo "note: signing identity '$IDENTITY' not found; disk image left unsigned"
fi

echo "Built $OUT"
