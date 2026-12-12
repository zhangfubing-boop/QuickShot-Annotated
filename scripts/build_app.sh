#!/bin/bash
# Builds "QuickShot 标注版.app" from the SwiftPM package.
# Deliberately separate from the stable QuickShot build: different bundle id,
# different app name, different output directory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCT="QuickShot"
APP_NAME="QuickShot 标注版"
BUNDLE_ID="com.fubing.quickshot.annotated.v2"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"

echo "==> Compiling (release)"
cd "$ROOT"
swift build -c release --disable-sandbox --product "$PRODUCT"

BIN_PATH="$ROOT/.build/release/$PRODUCT"
if [ ! -f "$BIN_PATH" ]; then
  echo "!! binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling bundle"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$PRODUCT"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_DIR"
codesign --verify --verbose=1 "$APP_DIR"

echo "==> Done: $APP_DIR"
