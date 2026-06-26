#!/usr/bin/env bash
# Builds the Rize-clone executable directly with swiftc (the SwiftPM tooling is
# unavailable in this Command Line Tools install) and packages it into a signed
# .app bundle. No external dependencies are used.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Rize"
BUNDLE_ID="com.local.rizeclone"
CONFIG="${1:-release}"
OUT_DIR=".build"
APP_DIR="dist/${APP_NAME}.app"
CONTENTS="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RES_DIR="${CONTENTS}/Resources"

SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos14.0"

OPT="-O"
if [ "$CONFIG" = "debug" ]; then OPT="-Onone -g"; fi

echo "==> Compiling ($CONFIG) with swiftc..."
mkdir -p "$OUT_DIR"
# shellcheck disable=SC2046
swiftc $OPT \
  -swift-version 5 \
  -sdk "$SDK" \
  -target "$TARGET" \
  -framework AppKit \
  -framework SwiftUI \
  -framework IOKit \
  -framework ApplicationServices \
  -framework ServiceManagement \
  -framework Security \
  -lsqlite3 \
  $(find Sources/Rize -name '*.swift' | sort) \
  -o "${OUT_DIR}/${APP_NAME}"

echo "==> Assembling app bundle at ${APP_DIR}"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "${OUT_DIR}/${APP_NAME}" "${MACOS_DIR}/${APP_NAME}"

# App icon (generated if a source PNG exists).
if [ -f "Sources/${APP_NAME}/Resources/AppIcon.png" ] && command -v iconutil >/dev/null 2>&1; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  SRC="Sources/${APP_NAME}/Resources/AppIcon.png"
  for SIZE in 16 32 64 128 256 512 1024; do
    sips -z $SIZE $SIZE "$SRC" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null 2>&1 || true
  done
  iconutil -c icns "$ICONSET" -o "${RES_DIR}/AppIcon.icns" >/dev/null 2>&1 || true
fi

cat > "${CONTENTS}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleExecutable</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Rize reads the active tab URL from your browser to categorize your time.</string>
  <key>NSAppleScriptEnabled</key><true/>
</dict>
</plist>
PLIST

echo "APPL????" > "${CONTENTS}/PkgInfo"

echo "==> Ad-hoc signing..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Done: ${APP_DIR}"
