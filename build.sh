#!/bin/bash
# 一键构建 rootful + rootless 两个 deb 包。
# 依赖：Theos（$THEOS）、dpkg-deb、ldid（Theos 签名时使用）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$SCRIPT_DIR/packages"
VERSION="$(grep -E '^Version:' "$SCRIPT_DIR/control" | awk '{print $2}' | tr -d '\r')"
PACKAGE="$(grep -E '^Package:' "$SCRIPT_DIR/control" | awk '{print $2}' | tr -d '\r')"
AUTHOR="$(grep -E '^Author:' "$SCRIPT_DIR/control" | sed 's/^Author:[[:space:]]*//' | tr -d '\r')"
MAINTAINER="$(grep -E '^Maintainer:' "$SCRIPT_DIR/control" | sed 's/^Maintainer:[[:space:]]*//' | tr -d '\r')"

# Theos 不支持带空格的工程路径，先复制到临时目录再构建。
WORK_DIR="$(mktemp -d /tmp/tgnoforce.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$WORK_DIR/src"
cp "$SCRIPT_DIR/Makefile" "$SCRIPT_DIR/Tweak.m" "$SCRIPT_DIR/UpdateUIHook.m" \
   "$SCRIPT_DIR/TelegramNoForceUpdate.plist" "$SCRIPT_DIR/control" "$WORK_DIR/src/"
cd "$WORK_DIR/src"

make clean >/dev/null 2>&1 || true
make FINALPACKAGE=1

# 对合并后的 fat dylib 再显式执行一次 strip -x（去掉局部符号），随后用 ldid 重新签名，
# 因为 strip 会让 Theos 之前写入的签名失效。
DYLIB=".theos/obj/TelegramNoForceUpdate.dylib"
xcrun strip -x "$DYLIB"
ldid -S "$DYLIB"

# 打包（此时不会再重新链接，直接使用 strip + 签名后的 dylib）。
make package FINALPACKAGE=1

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/*.deb
cp packages/*_iphoneos-arm.deb "$OUT_DIR/屏蔽TG强制更新_${VERSION}_有根.deb"

# rootless 包：安装到 /var/jb 前缀下，供 Dopamine / palera1n rootless 等越狱使用。
ROOTLESS_DIR="$WORK_DIR/rootless"
mkdir -p "$ROOTLESS_DIR/var/jb/Library/MobileSubstrate/DynamicLibraries" "$ROOTLESS_DIR/DEBIAN"
cp .theos/_/Library/MobileSubstrate/DynamicLibraries/TelegramNoForceUpdate.dylib \
   "$ROOTLESS_DIR/var/jb/Library/MobileSubstrate/DynamicLibraries/"
cp TelegramNoForceUpdate.plist \
   "$ROOTLESS_DIR/var/jb/Library/MobileSubstrate/DynamicLibraries/"
cat > "$ROOTLESS_DIR/DEBIAN/control" <<EOF
Package: $PACKAGE
Name: Telegram No Force Update
Version: $VERSION
Architecture: iphoneos-arm64
Description: Blocks Telegram's forced update check at its root (help.getAppUpdate -> help.noAppUpdate) so older versions keep working.
Maintainer: $MAINTAINER
Author: $AUTHOR
Section: Tweaks
Depends: firmware (>= 15.0), mobilesubstrate | ellekit
EOF
dpkg-deb --root-owner-group -Zxz --build "$ROOTLESS_DIR" \
   "$OUT_DIR/屏蔽TG强制更新_${VERSION}_无根.deb" >/dev/null

echo "构建完成："
ls -l "$OUT_DIR"
