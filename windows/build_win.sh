#!/bin/bash
# 一键构建 Windows 主程序 + 安装包，并按 GitHub Release 惯例命名产物
# 产物：cqdslut-<版本>-windows-x64-setup.exe
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIN="$ROOT/windows"
OUT="$ROOT/build-win"

# 版本号统一来自项目根目录的 VERSION 文件（与 macOS 端同源）
VERSION=$(cat "$ROOT/VERSION" 2>/dev/null | tr -d " \n")
if [ -z "$VERSION" ]; then
  echo "✗ 无法读取版本号"; exit 1
fi
echo "==> 版本 $VERSION"

echo "==> 1/4 发布主程序"
dotnet publish "$WIN/cqdslut" -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true \
  -o "$OUT/publish" -v quiet -p:Version="$VERSION"

echo "==> 2/4 打包安装数据"
rm -f "$OUT/data.zip"
( cd "$OUT/publish" && zip -r -q "$OUT/data.zip" . -x "*.pdb" )
cp "$OUT/data.zip" "$WIN/installer/data.zip"

echo "==> 3/4 发布安装程序"
dotnet publish "$WIN/installer" -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true \
  -o "$OUT/setup" -v quiet -p:Version="$VERSION"

echo "==> 4/4 按规范命名产物"
NAME="cqdslut-${VERSION}-windows-x64-setup.exe"
DEST="$HOME/Desktop/$NAME"
rm -f "$ROOT"/cqdslut-setup-*.exe "$ROOT/cqdslut-"*"-windows-x64-setup.exe" "$DEST"
cp "$OUT/setup/cqdslut-setup.exe" "$DEST"
# 桌面上只保留最新版本
find "$HOME/Desktop" -maxdepth 1 -name "cqdslut-*-windows-x64-setup.exe" ! -name "$NAME" -delete 2>/dev/null || true

ls -lh "$DEST"
echo "完成：~/Desktop/$NAME"
