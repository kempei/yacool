#!/usr/bin/env bash
# Mac 版を配布用にビルドし、Developer ID で署名・公証した DMG を作る。
#
# usage: scripts/make-dmg.sh
#   .build/release/Yacool-<版>.dmg と、その SHA-256 (.sha256) ができる。GitHub の Releases に置く。
#
# 前もって一度だけ用意するもの (README の「配布用の DMG」を参照)
#   - Developer ID Application 証明書 (Xcode → Settings → Accounts → Manage Certificates)
#   - 公証用の認証情報をキーチェーンに保存しておく:
#       xcrun notarytool store-credentials yaku-notary --apple-id <Apple ID> --team-id <Team ID>
#
# 環境変数
#   NOTARY_PROFILE  公証用の認証情報の名前 (既定: yaku-notary)
#   SKIP_NOTARIZE=1 Developer ID の署名と公証をしない (手元で DMG の形を確かめるだけ。配布には使わない)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
NOTARY_PROFILE="${NOTARY_PROFILE:-yaku-notary}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"

TEAM="$(awk '/DEVELOPMENT_TEAM:/ { print $2; exit }' project.yml)"
VERSION="$(awk '/MARKETING_VERSION:/ { gsub(/"/, "", $2); print $2; exit }' project.yml)"
OUT="${ROOT}/.build/release"
ARCHIVE="${OUT}/Yacool.xcarchive"
DMG="${OUT}/Yacool-${VERSION}.dmg"

[[ -d Vendor/llama.xcframework ]] || { echo "Vendor/llama.xcframework がありません。先に scripts/build-llama-xcframework.sh を実行してください" >&2; exit 1; }
command -v xcodegen >/dev/null || { echo "xcodegen が必要です (brew install xcodegen)" >&2; exit 1; }

if [[ "${SKIP_NOTARIZE}" != "1" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning | grep -o "\"Developer ID Application: .*(${TEAM})\"" | head -1 | tr -d '"')"
  [[ -n "${IDENTITY}" ]] || { echo "Team ${TEAM} の Developer ID Application 証明書が見つかりません" >&2; exit 1; }
  xcrun notarytool history --keychain-profile "${NOTARY_PROFILE}" >/dev/null 2>&1 \
    || { echo "公証用の認証情報「${NOTARY_PROFILE}」がキーチェーンにありません (xcrun notarytool store-credentials)" >&2; exit 1; }
fi

echo "==> Yacool ${VERSION} をビルドします"
rm -rf "${OUT}"
mkdir -p "${OUT}"
xcodegen generate --quiet
xcodebuild archive \
  -project Yacool.xcodeproj -scheme Yacool -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "${ARCHIVE}" -derivedDataPath "${ROOT}/.build/dd-release" \
  -packageAuthorizationProvider netrc \
  -allowProvisioningUpdates -quiet

if [[ "${SKIP_NOTARIZE}" == "1" ]]; then
  echo "==> 署名と公証をしません (確認用)"
  APP="${ARCHIVE}/Products/Applications/Yacool.app"
else
  echo "==> Developer ID で署名して書き出します"
  cat > "${OUT}/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>${TEAM}</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
EOF
  xcodebuild -exportArchive -archivePath "${ARCHIVE}" -exportPath "${OUT}/export" \
    -exportOptionsPlist "${OUT}/ExportOptions.plist" -allowProvisioningUpdates -quiet
  APP="${OUT}/export/Yacool.app"
  codesign --verify --deep --strict "${APP}"
fi

echo "==> DMG を作ります"
STAGE="${OUT}/dmg"
mkdir -p "${STAGE}"
ditto "${APP}" "${STAGE}/Yacool.app"
ln -s /Applications "${STAGE}/Applications"
hdiutil create -volname "Yacool ${VERSION}" -srcfolder "${STAGE}" -fs HFS+ -format UDZO -ov "${DMG}" -quiet

if [[ "${SKIP_NOTARIZE}" != "1" ]]; then
  codesign --sign "${IDENTITY}" --timestamp "${DMG}"
  echo "==> 公証を受けます (数分かかります)"
  xcrun notarytool submit "${DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait
  xcrun stapler staple "${DMG}"
  spctl --assess --type open --context context:primary-signature --verbose "${DMG}"
fi

(cd "${OUT}" && shasum -a 256 "$(basename "${DMG}")" > "$(basename "${DMG}").sha256")
echo "==> できました: ${DMG}"
