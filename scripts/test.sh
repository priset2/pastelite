#!/bin/bash
# 运行单元测试。Command Line Tools 环境下 swift-testing 需要显式指定框架搜索路径与 rpath；
# 选中的是 Xcode 时，工具链自带 Testing.framework，直接 swift test 即可。
set -euo pipefail
cd "$(dirname "$0")/.."
CLT_ROOT="/Library/Developer/CommandLineTools"
CLT_DEV="$CLT_ROOT/Library/Developer"
# 测试用的是随机名字的偏好设置域（UserDefaults(suiteName:)），系统会为每个域在用户的偏好设置里
# 落一个文件、永不清理，跑一次留几个。所以跑完统一删掉；只认这两种测试专用的前缀
cleanup_test_defaults() {
  # `defaults delete` 认不出这些域（它们不是应用的域），直接删文件；只认这两种测试专用的前缀
  for file in "$HOME"/Library/Preferences/PasteLiteTests-*.plist \
              "$HOME"/Library/Preferences/pastelite.tests.*.plist; do
    [ -e "$file" ] && rm -f -- "$file"
  done
  true
}
trap cleanup_test_defaults EXIT

if [ "$(xcode-select -p 2>/dev/null || true)" = "$CLT_ROOT" ] && [ -d "$CLT_DEV/Frameworks/Testing.framework" ]; then
  swift test \
    -Xswiftc -F -Xswiftc "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/usr/lib" "$@"
else
  swift test "$@"
fi
