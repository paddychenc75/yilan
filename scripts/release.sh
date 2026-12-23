#!/bin/bash
# 构建发布包：Release 构建 -> ad-hoc 签名 -> 打成 dmg 和 zip -> 输出 SHA-256
# 用法：scripts/release.sh
# 没有 Apple 开发者账号，所以只做 ad-hoc 签名，不做公证。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/app"
BUILD_DIR="$APP_DIR/build/release"
DIST_DIR="$ROOT/dist"

# 版本号从 project.yml 里读
VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' "$APP_DIR/project.yml" | head -n1)"
if [ -z "$VERSION" ]; then
  echo "没有在 project.yml 里找到 MARKETING_VERSION" >&2
  exit 1
fi
echo "==> 版本 $VERSION"

# 1. 重新生成工程并用 Release 配置构建
echo "==> 构建 Release"
(cd "$APP_DIR" && xcodegen generate)
# 隐私：去掉调试符号，并把源码和构建目录的绝对路径映射成相对路径，
# 免得发布出去的程序里带着构建者电脑上的用户名和目录
xcodebuild -project "$APP_DIR/Yilan.xcodeproj" -scheme Yilan -configuration Release \
  -derivedDataPath "$BUILD_DIR" -destination 'generic/platform=macOS' \
  DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=non-global \
  OTHER_SWIFT_FLAGS="\$(inherited) -file-prefix-map $ROOT=. -debug-prefix-map $ROOT=." \
  clean build

APP="$BUILD_DIR/Build/Products/Release/Yilan.app"
# 构建时 Xcode 会把构建出的程序登记成一个应用，启动台里就会多一个一览：去掉登记
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true

# 芯片检查：Apple 芯片和 Intel 芯片都要有，缺一种就停止发布。
# 不写 generic 目标时，新版 Xcode 只编译本机这一种芯片（0.7.0、0.8.0 的包就因此在 Intel 上打不开）
ARCHS_FOUND="$(lipo -archs "$APP/Contents/MacOS/Yilan")"
for arch in arm64 x86_64; do
  case " $ARCHS_FOUND " in
    *" $arch "*) ;;
    *) echo "发布包里缺少 $arch（只有：$ARCHS_FOUND）" >&2; exit 1 ;;
  esac
done
echo "==> 支持的芯片：$ARCHS_FOUND"

# 隐私检查：程序里不能出现构建者的主目录路径或用户名，有就停止发布
APP="$BUILD_DIR/Build/Products/Release/Yilan.app"
strip -S -x "$APP/Contents/MacOS/Yilan"
# 公开的名字可以出现：更新检查和问题页要用 GitHub 上的仓库地址 paddychenc75/yilan，
# 而本机用户名正好是这个账号名的一部分（负责人 2026-12-08 定：只放行完整的公开账号名）。
# 做法：把程序里所有含用户名的“词”（字母、数字和 . _ % + @ - 连在一起的一段）找出来，
# 去掉完全等于公开账号名的，剩下的还有就停止发布（用户名单独出现、出现在路径或邮箱里都会被拦下）
PUBLIC_NAMES="paddychenc75"
privacy_hits() {
  local user; user=$(id -un)
  grep -rlaF -e "$HOME" "$1" 2>/dev/null
  LC_ALL=C grep -raoE "[A-Za-z0-9._%+@-]*${user}[A-Za-z0-9._%+@-]*" "$1" 2>/dev/null \
    | while IFS= read -r line; do
        token=${line##*:}
        allowed=0
        for name in $PUBLIC_NAMES; do [ "$token" = "$name" ] && allowed=1; done
        [ $allowed = 0 ] && echo "$line"
      done
}
if [ -n "$(privacy_hits "$APP")" ]; then
  echo "发布包里还带着本机路径或用户名：" >&2
  privacy_hits "$APP" | sort -u >&2
  exit 1
fi

# 2. ad-hoc 签名
echo "==> ad-hoc 签名"
xattr -cr "$APP"   # 清掉扩展属性（来源、隔离标记等）
codesign --force --deep -s - "$APP"
codesign --verify --deep --strict "$APP"

# 3. 打包（DMG 附带 Applications 快捷方式；ZIP 保留 App 目录本身且不带资源分支）
echo "==> 打包"
mkdir -p "$DIST_DIR"

DMG="$DIST_DIR/Yilan-$VERSION.dmg"
ZIP="$DIST_DIR/Yilan-$VERSION.zip"
CHECKSUMS="$DIST_DIR/SHA256SUMS.txt"
DMG_STAGE="$BUILD_DIR/dmg-stage"
rm -rf "$DMG_STAGE" "$DMG" "$ZIP" "$CHECKSUMS"
trap 'rm -rf "$DMG_STAGE"' EXIT

mkdir -p "$DMG_STAGE"
ditto --norsrc "$APP" "$DMG_STAGE/Yilan.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create \
  -volname "Yilan $VERSION" \
  -srcfolder "$DMG_STAGE" \
  -ov -format UDZO -imagekey zlib-level=9 \
  "$DMG"
rm -rf "$DMG_STAGE"

ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

# 4. 校验和
echo "==> SHA-256"
(cd "$DIST_DIR" && shasum -a 256 "Yilan-$VERSION.dmg" "Yilan-$VERSION.zip" | tee "$CHECKSUMS")
ls -lh "$DMG" "$ZIP"
