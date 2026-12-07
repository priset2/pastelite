#!/bin/bash
# 运行单元测试。Command Line Tools 环境下 swift-testing 需要显式指定框架搜索路径与 rpath；
# 选中的是 Xcode 时，工具链自带 Testing.framework，直接 swift test 即可。
set -euo pipefail
cd "$(dirname "$0")/.."
CLT_ROOT="/Library/Developer/CommandLineTools"
CLT_DEV="$CLT_ROOT/Library/Developer"
if [ "$(xcode-select -p 2>/dev/null || true)" = "$CLT_ROOT" ] && [ -d "$CLT_DEV/Frameworks/Testing.framework" ]; then
  swift test \
    -Xswiftc -F -Xswiftc "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/usr/lib" "$@"
else
  swift test "$@"
fi
