#!/bin/bash
# 在 macOS / GitHub Actions 云端 Mac 上生成“未签名 IPA”。
# 未签名 IPA 交给 Windows 上的 Sideloadly / AltStore 用 Apple ID 重签即可。
#
# 用法：
#   ./build_ipa_unsigned.sh [xcodeproj] [scheme] [out_dir]
# 默认：
#   ./build_ipa_unsigned.sh Qingxia.xcodeproj Qingxia build
set -euo pipefail

PROJECT="${1:-Qingxia.xcodeproj}"
SCHEME="${2:-Qingxia}"
OUT_DIR="${3:-build}"
IPA_DIR="$OUT_DIR/ipa"

# 若工程尚未生成，则用 XcodeGen 从 project.yml 生成
if [ ! -d "$PROJECT" ] && [ -f project.yml ]; then
  echo "==> 生成 Xcode 工程"
  xcodegen generate --spec project.yml
fi

mkdir -p "$IPA_DIR/Payload"
rm -rf "$IPA_DIR/Payload/$SCHEME.app"

echo "==> 构建未签名 .app (iPadOS)"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=iPadOS' \
  -derivedDataPath "$OUT_DIR/DerivedData" \
  -jobs 2 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGN_IDENTITY="-" \
  build

APP="$(find "$OUT_DIR/DerivedData/Build/Products" -maxdepth 3 -type d -name "$SCHEME.app" | head -1)"
if [ -z "$APP" ]; then
  echo "未找到 $SCHEME.app，构建失败" >&2
  exit 1
fi

echo "==> 打包 IPA"
cp -R "$APP" "$IPA_DIR/Payload/"
(cd "$IPA_DIR" && zip -qry "$SCHEME-unsigned.ipa" Payload)

echo "==> 完成：$IPA_DIR/$SCHEME-unsigned.ipa"
echo "下一步：下载到 Windows，用 Sideloadly 拖入 IPA，填 Apple ID 后 Start。"
