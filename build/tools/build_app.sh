#!/bin/bash
# 一键构建 cqdslut.app 与 dmg
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="$ROOT/cqdslut.app"
# 版本号统一来自项目根目录的 VERSION 文件，与 Windows 端保持一致
DIST="$HOME/Desktop"
PROJECT="$(dirname "$ROOT")"
VERSION=$(cat "$PROJECT/VERSION" 2>/dev/null | tr -d " \n" || echo "1.0.0")
DMG="$DIST/cqdslut-${VERSION}-macos-arm64.dmg"

echo "==> 1/7 编译 Swift 源码"
cd "$ROOT/pkg"
swift build -c release --disable-sandbox 2>&1 | grep -E "error|Build complete" || true
cd "$ROOT"

BIN="$ROOT/pkg/.build/release/cqdslut"
if [ ! -f "$BIN" ]; then echo "编译失败：找不到二进制"; exit 1; fi

echo "==> 2/7 生成图标"
if [ ! -f "$ROOT/resources/AppIcon.icns" ]; then
  ./tools/make_icon resources/icon_1024.png >/dev/null
  rm -rf /tmp/cqdslut.iconset
  mkdir -p /tmp/cqdslut.iconset
  for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" "128 128x128" \
              "256 128x128@2x" "256 256x256" "512 256x256@2x" "512 512x512" "1024 512x512@2x"; do
    set -- $spec
    sips -z "$1" "$1" resources/icon_1024.png --out "/tmp/cqdslut.iconset/icon_$2.png" >/dev/null
  done
  iconutil -c icns /tmp/cqdslut.iconset -o resources/AppIcon.icns
fi

echo "==> 3/7 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/cqdslut"
chmod +x "$APP/Contents/MacOS/cqdslut"

cp "$ROOT/bin/ffmpeg" "$APP/Contents/Resources/ffmpeg"
chmod +x "$APP/Contents/Resources/ffmpeg"

cp "$ROOT/resources/AppIcon.icns" "$APP/Contents/Resources/"
cp "$ROOT/resources/GPLv3.txt" "$APP/Contents/Resources/"
cp "$ROOT/resources/THIRD-PARTY-NOTICES.txt" "$APP/Contents/Resources/"
cp "$ROOT/resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 把统一版本号写入 bundle（源 plist 保留占位，避免两端各自维护）
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist" 2>/dev/null || true

echo "==> 4/7 签名（ad-hoc）"
codesign --force --deep --sign - "$APP" 2>&1 | tail -2
codesign --verify --deep --strict "$APP" && echo "签名校验通过"

echo "==> 5/7 制作安装盘（拖拽式 dmg）"
STAGE="$ROOT/.dmgstage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# 写入 .DS_Store：固定窗口尺寸与图标位置，双击 dmg 即是标准安装盘
python3 "$ROOT/tools/make_dsstore.py" "$STAGE" "cqdslut.app" || echo "⚠️ 布局写入失败，dmg 仍可正常拖拽安装"

rm -f "$DMG" "$DIST/cqdslut.dmg"
hdiutil create -volname "cqdslut" -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
rm -rf "$STAGE"

echo "==> 6/7 校验安装盘"
if hdiutil attach "$DMG" -nobrowse -mountpoint /tmp/cqdslut_verify -quiet; then
  ls -a /tmp/cqdslut_verify | grep -v "^\.$" | grep -v "^\.\.$"
  hdiutil detach /tmp/cqdslut_verify -quiet
fi

# 桌面上只保留最新版本，清掉旧包
find "$DIST" -maxdepth 1 -name "cqdslut-*-macos-arm64.dmg" ! -name "$(basename "$DMG")" -delete 2>/dev/null || true

echo "==> 7/7 完成"
ls -lh "$DMG"
echo "APP: $APP"
