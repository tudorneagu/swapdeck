#!/bin/bash
# Builds "build/Swapdeck.app". Needs Xcode or its command line tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v swift >/dev/null || { echo "swift not found: run  xcode-select --install" >&2; exit 1; }

echo "==> Compiling (release)"
swift build -c release

BIN="$(swift build -c release --show-bin-path)/Swapdeck"
APP="build/Swapdeck.app"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts"
cp "$BIN" "$APP/Contents/MacOS/Swapdeck"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp scripts/instance.sh scripts/sign-clone.sh native/launcher.c "$APP/Contents/Resources/scripts/"
chmod +x "$APP/Contents/Resources/scripts/"*.sh

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo
echo "Built: $APP"
echo "Try it:      open \"$APP\""
echo "Install it:  cp -R \"$APP\" ~/Applications/   (then open it from there)"
