#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$MACOS_DIR/.." && pwd)"

VERSION="${1:-v$(date +%Y.%m.%d)}"
DIST_DIR="$MACOS_DIR/dist"
APP_DIR="$MACOS_DIR/build/Fastmark.app"
ZIP_NAME="Fastmark-macOS-${VERSION}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

echo "=== Fastmark macOS Local CI ($VERSION) ==="

# 1. Build Release App Bundle
"$SCRIPT_DIR/build.sh" release

# 2. Verify code signature
echo "▶ Verifying code signature…"
codesign --verify --deep --strict "$APP_DIR"
echo "✓ Code signature valid"

# 3. Smoke-test launch against samples/demo.md
echo "▶ Running launch smoke test…"
"$APP_DIR/Contents/MacOS/Fastmark" "$REPO_ROOT/samples/demo.md" >/tmp/fastmark-ci.log 2>&1 &
PID=$!
sleep 2
if kill -0 "$PID" 2>/dev/null; then
    echo "✓ App launched cleanly (PID $PID)"
    kill "$PID"
    wait "$PID" 2>/dev/null || true
else
    echo "✗ App exited prematurely:"
    cat /tmp/fastmark-ci.log
    rm -f /tmp/fastmark-ci.log
    exit 1
fi
rm -f /tmp/fastmark-ci.log

# 4. Package release archive with Apple-native ditto
mkdir -p "$DIST_DIR"
rm -f "$ZIP_PATH"
echo "▶ Packaging ${ZIP_PATH}..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

ls -lh "$ZIP_PATH"
echo "✓ Local CI passed and packaged: $ZIP_PATH"
