#!/bin/bash
# 构建并打包 PasteLite.app（不依赖 Xcode 工程）
# 用法：scripts/build-app.sh [--run]
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PasteLite"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
OUT_DIR="build"
APP="$OUT_DIR/$APP_NAME.app"
BIN_DIR=".build/${BUILD_CONFIG}"

echo "▸ swift build -c $BUILD_CONFIG"
swift build -c "$BUILD_CONFIG" 2>&1 | grep -E "error|warning: unre|Compiling|Build" | grep -vE "^\[" || true
swift build -c "$BUILD_CONFIG"

# 图标：不存在时生成
if [ ! -f Resources/AppIcon.icns ]; then
  echo "▸ 生成应用图标"
  TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
  swift scripts/gen-icon.swift "$TMP_ICONSET"
  iconutil -c icns "$TMP_ICONSET" -o Resources/AppIcon.icns
fi

echo "▸ 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ ad-hoc 签名"
codesign --force --sign - "$APP" 2>&1 | grep -v "replacing existing signature" || true

SIZE=$(du -sh "$APP" | cut -f1)
echo "✓ 已生成 ${APP} (${SIZE})"

if [ "${1:-}" = "--run" ]; then
  open "$APP"
fi
