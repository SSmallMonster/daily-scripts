#!/bin/zsh
# 构建 LaunchPanel.app：编译、组装 bundle、签名。
# 用法：scripts/build.sh [--install] [--run]
#   --install  复制到 /Applications
#   --run      构建后打开
# 环境变量 CODESIGN_IDENTITY 可指定签名身份；默认用钥匙串里第一个 Apple Development 证书，
# 没有则用 ad-hoc 签名（每次重编后隐私授权会失效）。
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"

APP=LaunchPanel
BUNDLE="$ROOT/dist/$APP.app"
WORK="$ROOT/.build/panel"
ICON="$ROOT/Resources/AppIcon.icns"
mkdir -p "$WORK"

INSTALL=0
RUN=0
for arg in "$@"; do
  case $arg in
    --install) INSTALL=1 ;;
    --run) RUN=1 ;;
    *) echo "未知参数：$arg" >&2; exit 2 ;;
  esac
done

# 只装了 Command Line Tools 且残留旧版 module.modulemap 时，SwiftBridging 会被重复定义，
# 任何 import Foundation 都编译不过。这里用 VFS overlay 把旧文件换成空文件；
# 旧文件删掉之后这段自动不再生效。
CLT_SWIFT=/Library/Developer/CommandLineTools/usr/include/swift
SWIFT_FLAGS=()
if [[ "$(xcode-select -p 2>/dev/null)" == /Library/Developer/CommandLineTools
      && -f $CLT_SWIFT/module.modulemap && -f $CLT_SWIFT/bridging.modulemap ]]; then
  : > "$WORK/empty.modulemap"
  cat > "$WORK/overlay.yaml" <<EOF
{ "version": 0, "case-sensitive": "false", "roots": [
  { "name": "$CLT_SWIFT", "type": "directory", "contents": [
    { "name": "module.modulemap", "type": "file", "external-contents": "$WORK/empty.modulemap" } ] } ] }
EOF
  SWIFT_FLAGS=(-vfsoverlay "$WORK/overlay.yaml")
fi

# 直接调用 swiftc，不走 swift build：只装 Command Line Tools 的环境里 SwiftPM 的清单库
# 可能和编译器版本不一致，导致清单链接失败。
echo "==> 编译"
BINARY="$WORK/$APP"
swiftc $SWIFT_FLAGS -O -parse-as-library -swift-version 5 \
  -target "$(uname -m)-apple-macosx14.0" -module-name $APP \
  "$ROOT"/Sources/$APP/*.swift -o "$BINARY"

if [[ ! -f $ICON ]]; then
  echo "==> 生成图标"
  swiftc $SWIFT_FLAGS -O "$ROOT/scripts/make-icon.swift" -o "$WORK/make-icon"
  ICONSET="$WORK/AppIcon.iconset"
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  "$WORK/make-icon" "$WORK/icon-1024.png"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ICON"
fi

echo "==> 组装 $BUNDLE"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BINARY" "$BUNDLE/Contents/MacOS/$APP"
cp "$ROOT/Resources/Info.plist" "$BUNDLE/Contents/Info.plist"
cp "$ICON" "$BUNDLE/Contents/Resources/AppIcon.icns"

IDENTITY=${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
if [[ -z $IDENTITY ]]; then
  IDENTITY=-
  echo "==> 签名（ad-hoc，未找到开发证书）"
else
  echo "==> 签名（$IDENTITY）"
fi
codesign --force --sign "$IDENTITY" "$BUNDLE"
codesign --verify --strict "$BUNDLE"

if (( INSTALL )); then
  echo "==> 安装到 /Applications/$APP.app"
  INSTALLED="/Applications/$APP.app"
  # 覆盖安装会让系统丢掉“登录时启动面板”的注册，先记下来，装完恢复。
  LOGIN_ITEM=0
  if [[ -x "$INSTALLED/Contents/MacOS/$APP" ]] \
     && "$INSTALLED/Contents/MacOS/$APP" cli login-item 2>/dev/null | grep -q "已开启"; then
    LOGIN_ITEM=1
  fi
  rm -rf "$INSTALLED"
  cp -R "$BUNDLE" "$INSTALLED"
  BUNDLE="$INSTALLED"
  if (( LOGIN_ITEM )); then
    "$INSTALLED/Contents/MacOS/$APP" cli login-item on
  fi
fi

echo "完成：$BUNDLE"
if (( RUN )); then open "$BUNDLE"; fi
