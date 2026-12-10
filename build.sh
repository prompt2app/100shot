#!/bin/zsh
# 编译百截。用法：./build.sh          只编译到 build/
#               ./build.sh install  编译并安装到 /Applications 后启动
set -e
cd "$(dirname "$0")"

APP="build/百截.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o build/100shot-arm64
swiftc -O -swift-version 5 -target x86_64-apple-macos14.0 Sources/*.swift -o build/100shot-x86_64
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
  rm -rf "/Applications/百截.app"
  cp -R "$APP" /Applications/
  open "/Applications/百截.app"
  echo "已安装并启动：/Applications/百截.app"
fi
