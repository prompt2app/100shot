#!/bin/zsh
# 编译 100shot（百截）。用法：./build.sh          只编译到 build/
#               ./build.sh install  编译并安装到 /Applications 后启动
set -e
cd "$(dirname "$0")"

APP="build/100shot.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"

# DEBUG_HOOKS=1 ./build.sh install：本地测试用，带上「别的程序发通知触发长截图」的测试开关，正式发布不要带
FLAGS=()
[[ -n "$DEBUG_HOOKS" ]] && FLAGS=(-D DEBUG_HOOKS)
swiftc -O -swift-version 5 $FLAGS -target arm64-apple-macos14.0 Sources/*.swift -o build/100shot-arm64
swiftc -O -swift-version 5 $FLAGS -target x86_64-apple-macos14.0 Sources/*.swift -o build/100shot-x86_64
lipo -create build/100shot-arm64 build/100shot-x86_64 -output "$APP/Contents/MacOS/100shot"
rm build/100shot-arm64 build/100shot-x86_64

cp Info.plist "$APP/Contents/Info.plist"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Fonts/*.ttf Fonts/*.otf Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"

# 本机有 Developer ID 证书就用它签（屏幕录制权限不会因为重新编译而失效），否则临时签名
IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/')
if [[ -n "$IDENTITY" ]]; then
  codesign --force --deep --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
echo "已编译：$APP"

if [[ "$1" == "install" ]]; then
  pkill -x 100shot 2>/dev/null || true
  rm -rf "/Applications/百截.app" "/Applications/100shot.app"
  cp -R "$APP" /Applications/
  open "/Applications/100shot.app"
  echo "已安装并启动：/Applications/100shot.app"
fi
