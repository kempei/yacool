#!/usr/bin/env bash
# Mac 版の自動更新 (Sparkle) が読む appcast.xml を作る。scripts/make-dmg.sh のあとに実行する。
#
# usage: scripts/make-appcast.sh <リリースの説明 (Markdown)>
#   .build/release/appcast.xml ができる。DMG と一緒に GitHub の Releases に置く。
#   説明は更新の画面に出る (「## インストール」より後は、更新する人には要らないので除く)。
#
# 署名には、キーチェーンにある更新用の秘密鍵 (アカウント名 yacool) を使う。
# 初めて使うときは、キーチェーンへのアクセスを確かめる画面が出るので「常に許可」を選ぶ。
#
# 環境変数 (手元で更新を試すとき用)
#   ED_KEY_FILE          キーチェーンの代わりに使う秘密鍵のファイル
#   DOWNLOAD_URL_PREFIX  DMG を置く場所
#   DMG                  更新にする DMG (既定: .build/release/Yacool-<版>.dmg)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NOTES="${1:?リリースの説明のファイルを指定してください (usage: scripts/make-appcast.sh notes.md)}"
VERSION="$(awk '/MARKETING_VERSION:/ { gsub(/"/, "", $2); print $2; exit }' "${ROOT}/project.yml")"
DMG="${DMG:-${ROOT}/.build/release/Yacool-${VERSION}.dmg}"
PREFIX="${DOWNLOAD_URL_PREFIX:-https://github.com/kempei/yacool/releases/download/v${VERSION}/}"
[[ -f "${DMG}" ]] || { echo "${DMG} がありません。先に scripts/make-dmg.sh を実行してください" >&2; exit 1; }
[[ -f "${NOTES}" ]] || { echo "${NOTES} がありません" >&2; exit 1; }

TOOL="$(ls "${ROOT}"/.build/*/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast 2>/dev/null | head -1)"
[[ -n "${TOOL}" ]] || { echo "Sparkle のツールが見つかりません。先にビルドしてください" >&2; exit 1; }

# DMG はもう公証を受けているので、写しを使って元のファイルには触らない
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
NAME="$(basename "${DMG}" .dmg)"
cp "${DMG}" "${WORK}/${NAME}.dmg"
awk '/^## インストール/ { exit } { print }' "${NOTES}" > "${WORK}/${NAME}.md"

if [[ -n "${ED_KEY_FILE:-}" ]]; then KEY=(--ed-key-file "${ED_KEY_FILE}"); else KEY=(--account yacool); fi
"${TOOL}" "${KEY[@]}" --download-url-prefix "${PREFIX}" --embed-release-notes --maximum-deltas 0 \
  --link https://github.com/kempei/yacool "${WORK}"

grep -q 'sparkle:edSignature=' "${WORK}/appcast.xml" || { echo "appcast.xml に署名がありません" >&2; exit 1; }
cp "${WORK}/appcast.xml" "$(dirname "${DMG}")/appcast.xml"
echo "==> できました: $(dirname "${DMG}")/appcast.xml"
