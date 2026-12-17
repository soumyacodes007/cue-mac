#!/usr/bin/env bash
# Builds build/Cue.app from the Swift package.
#   UNIVERSAL=1        also build for Intel Macs
#   SIGN_IDENTITY=...  sign with a Developer ID (hardened runtime); ad-hoc otherwise
#   ./Scripts/build-app.sh --install   copy to /Applications and open it
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
ARCH_FLAGS=(--arch arm64)
[[ "${UNIVERSAL:-}" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)

swift build -c "$CONFIG" "${ARCH_FLAGS[@]}" --product Cue
BIN="$(swift build -c "$CONFIG" "${ARCH_FLAGS[@]}" --show-bin-path)/Cue"

APP="build/Cue.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Cue"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# AppIcon.icns from the 1024 px master.
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements Resources/Cue.entitlements --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Cue 2>/dev/null || true
  rm -rf /Applications/Cue.app
  cp -R "$APP" /Applications/Cue.app
  open /Applications/Cue.app
  echo "Installed /Applications/Cue.app"
fi
