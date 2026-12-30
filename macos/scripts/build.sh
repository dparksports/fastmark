#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_MODE="${1:-release}"

if [[ "$BUILD_MODE" == "release" ]]; then
    SWIFT_CONFIG="release"
else
    SWIFT_CONFIG="debug"
fi

echo "▶ Building pure-Swift FastmarkApp ($SWIFT_CONFIG)…"
(cd "$MACOS_DIR" && swift build -c "$SWIFT_CONFIG")

BIN_PATH="$MACOS_DIR/.build/$SWIFT_CONFIG/Fastmark"
APP_DIR="$MACOS_DIR/build/Fastmark.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Fastmark"
cp "$MACOS_DIR/Sources/FastmarkApp/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$MACOS_DIR/Sources/FastmarkApp/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

echo "✓ Built $APP_DIR"
