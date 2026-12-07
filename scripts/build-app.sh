#!/bin/bash
# Builds Snip.app into ./dist (just the Command Line Tools, no Xcode).
#   scripts/build-app.sh            release build
#   scripts/build-app.sh --install  also copy to /Applications and launch it
#   SNIP_UNIVERSAL=1 scripts/build-app.sh   universal binary (Apple silicon + Intel), as releases use
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${SNIP_UNIVERSAL:-}" = "1" ]; then
  for ARCH in arm64 x86_64; do swift build -c release --arch "$ARCH"; done
  mkdir -p .build/universal
  BIN=.build/universal/Snip
  lipo -create -output "$BIN" \
    "$(swift build -c release --arch arm64 --show-bin-path)/Snip" \
    "$(swift build -c release --arch x86_64 --show-bin-path)/Snip"
  lipo -info "$BIN"
else
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/Snip"
fi

APP=dist/Snip.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Snip"

if [ ! -f Resources/AppIcon.icns ]; then
  mkdir -p Resources
  TMP=$(mktemp -d)
  swift scripts/make-icon.swift "$TMP/AppIcon.iconset"
  iconutil -c icns "$TMP/AppIcon.iconset" -o Resources/AppIcon.icns
  rm -rf "$TMP"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

VERSION=$(cat VERSION 2>/dev/null || echo 0.1.0)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Snip</string>
  <key>CFBundleDisplayName</key><string>Snip</string>
  <key>CFBundleIdentifier</key><string>app.snip.Snip</string>
  <key>CFBundleExecutable</key><string>Snip</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.snip.Snip</string>
    <key>CFBundleURLSchemes</key><array><string>snip</string></array>
  </dict></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
</dict></plist>
PLIST

# A stable signing identity keeps the Screen Recording permission across rebuilds;
# an ad-hoc signature changes every build and macOS asks again.
IDENTITY="${SNIP_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk '/"(Snip|TermDeck) Local"/ {print $2; exit}')
fi
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [ "${1:-}" = "--install" ]; then
  pkill -x Snip 2>/dev/null || true
  rm -rf /Applications/Snip.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Snip.app"
  open /Applications/Snip.app
fi
