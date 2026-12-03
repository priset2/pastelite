#!/bin/bash
# 运行单元测试。Command Line Tools 环境下 swift-testing 需要显式指定框架搜索路径与 rpath。
set -euo pipefail
cd "$(dirname "$0")/.."
CLT_DEV="/Library/Developer/CommandLineTools/Library/Developer"
if [ -d "$CLT_DEV/Frameworks/Testing.framework" ]; then
  swift test \
    -Xswiftc -F -Xswiftc "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/usr/lib" "$@"
else
  swift test "$@"
fi
