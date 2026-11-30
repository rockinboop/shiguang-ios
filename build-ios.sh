#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Prefer the installed full Xcode when the system still selects Command Line Tools.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
    echo "缺少完整 Xcode / iOS Simulator SDK。请先安装 Xcode 并完成首次启动。" >&2
    echo "如果 Xcode 已安装，可设置 DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer 后重新运行。" >&2
    exit 2
fi
xcodebuild -project Shiguang.xcodeproj -scheme Shiguang -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
