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
# 去掉本地符号表：release 二进制约 7.4 MB → 2.8 MB，运行时功能不变
if [ "$BUILD_CONFIG" = "release" ]; then
  strip -x "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || true
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 优先用稳定签名身份：ad-hoc 签名的授权记录绑定 cdhash，每次重建都会失效
IDENTITY="${PASTELITE_SIGN_IDENTITY:-PasteLite Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY" || security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  echo "▸ 签名：$IDENTITY"
  if ! codesign --force --deep --sign "$IDENTITY" "$APP" >/tmp/pastelite-sign.log 2>&1; then
    grep -v "replacing existing signature" /tmp/pastelite-sign.log || true
    echo "  签名失败，回退 ad-hoc"
    codesign --force --sign - "$APP" >/dev/null 2>&1 || true
  fi
else
  echo "▸ ad-hoc 签名（无稳定身份，重建后需重新授权辅助功能）"
  codesign --force --sign - "$APP" 2>&1 | grep -v "replacing existing signature" || true
fi

SIZE=$(du -sh "$APP" | cut -f1)
echo "✓ 已生成 ${APP} (${SIZE})"

if [ "${1:-}" = "--run" ]; then
  open "$APP"
fi
