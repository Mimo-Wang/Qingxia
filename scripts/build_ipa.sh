#!/bin/bash
# 在 macOS 上把 iPadOS App 归档并导出 IPA。
# 用法： DEVELOPMENT_TEAM=XXXXXXXXXX ./build_ipa.sh MyApp.xcodeproj MyApp build
set -euo pipefail

PROJECT="${1:?请传入 .xcodeproj 路径}"
SCHEME="${2:?请传入 scheme 名称}"
OUT_DIR="${3:-build}"
TEAM="${DEVELOPMENT_TEAM:-}"

ARCHIVE="$OUT_DIR/$SCHEME.xcarchive"
EXPORT_DIR="$OUT_DIR/ipa"
EXPORT_PLIST="$OUT_DIR/ExportOptions.plist"

mkdir -p "$OUT_DIR" "$EXPORT_DIR"

echo "==> 归档 $SCHEME (iPadOS)"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=iPadOS' \
  -archivePath "$ARCHIVE" \
  archive

cat > "$EXPORT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>ad-hoc</string>
  <key>signingStyle</key>
  <string>manual</string>
  <key>stripSwiftSymbols</key>
  <true/>
  <key>uploadBitcode</key>
  <false/>
  <key>compileBitcode</key>
  <false/>
</dict>
</plist>
EOF

if [ -n "$TEAM" ]; then
  /usr/libexec/PlistBuddy -c "Add :teamID string $TEAM" "$EXPORT_PLIST" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Set :teamID $TEAM" "$EXPORT_PLIST"
fi

echo "==> 导出 IPA"
xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$EXPORT_PLIST"

echo "==> 完成：$EXPORT_DIR/$SCHEME.ipa"
echo "下一步：用 Sideloadly 或 AltStore 侧载，并在 iPad 上信任开发者证书。"
