#!/bin/bash
# 构建并打包 PasteLite.app（不依赖 Xcode 工程）
# 用法：scripts/build-app.sh [--run]
#
# 环境变量：
#   PASTELITE_ARCHS          要合并的架构，如 "arm64 x86_64" → 通用二进制；留空只编本机架构
#   PASTELITE_OUT_DIR        输出目录（仓库内的相对路径，默认 build）
#   PASTELITE_SIGN_IDENTITY  签名身份（默认 PasteLite Dev，找不到就回退 ad-hoc 签名）
#   BUILD_CONFIG             debug / release（默认 release）
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PasteLite"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
OUT_DIR="${PASTELITE_OUT_DIR:-build}"
ARCHS="${PASTELITE_ARCHS:-}"
APP="$OUT_DIR/$APP_NAME.app"

# 输出目录只能是仓库内的相对路径：下面要 rm -rf，别让环境变量把它指到别处
case "$OUT_DIR" in
  ""|/*|..|../*|*/..|*/../*)
    echo "✗ PASTELITE_OUT_DIR 必须是仓库内的相对路径，而不是：$OUT_DIR" >&2
    exit 1
    ;;
esac

BUILD_LOG="$(mktemp -t pastelite-build)"
trap 'rm -f "$BUILD_LOG"' EXIT

# 只编一遍：成功时留关键行，失败时把完整日志打出来
build() {
  if ! swift build -c "$BUILD_CONFIG" "$@" > "$BUILD_LOG" 2>&1; then
    cat "$BUILD_LOG"
    return 1
  fi
  grep -E "error|warning: unre|Compiling|Build" "$BUILD_LOG" | grep -vE "^\[" || true
}

if [ -n "$ARCHS" ]; then
  # 通用二进制：逐个架构交叉编译再用 lipo 合并。
  # 不用 swift build --arch：它依赖 Xcode 的 xcbuild，只有 Command Line Tools 的环境跑不了。
  BIN_DIR="$OUT_DIR/universal"
  slices=()
  for arch in $ARCHS; do
    echo "▸ swift build -c $BUILD_CONFIG --triple $arch-apple-macosx"
    build --triple "$arch-apple-macosx"
    slices+=(".build/$arch-apple-macosx/$BUILD_CONFIG/$APP_NAME")
  done
  rm -rf "$BIN_DIR"
  mkdir -p "$BIN_DIR"
  lipo -create -output "$BIN_DIR/$APP_NAME" "${slices[@]}"
else
  echo "▸ swift build -c $BUILD_CONFIG"
  build
  BIN_DIR=".build/$BUILD_CONFIG"
fi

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
codesign --verify --strict "$APP"

SIZE=$(du -sh "$APP" | cut -f1)
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ARCH_LIST="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"
echo "✓ 已生成 ${APP} (${SIZE})，版本 ${VERSION}，架构 ${ARCH_LIST}"

if [ "${1:-}" = "--run" ]; then
  open "$APP"
fi
