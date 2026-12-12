#!/usr/bin/env bash
# llama.cpp を固定タグでビルドし、macOS / iOS 実機 / iOS シミュレータを含む
# llama.xcframework を Vendor/ に置く。
# 公式リリースの xcframework には iOS シミュレータ用スライスが無いため自前でビルドする。
#
# usage: scripts/build-llama-xcframework.sh
set -euo pipefail

LLAMA_TAG="${LLAMA_TAG:-b13171}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${ROOT}/.build/llama.cpp-${LLAMA_TAG}"
DEST="${ROOT}/Vendor/llama.xcframework"

command -v cmake >/dev/null || { echo "cmake が必要です (brew install cmake)" >&2; exit 1; }

if [[ ! -d "${WORK}/.git" ]]; then
  rm -rf "${WORK}"
  git clone --depth 1 --branch "${LLAMA_TAG}" https://github.com/ggml-org/llama.cpp "${WORK}"
fi

cd "${WORK}"
./build-xcframework.sh ios-device ios-sim macos

rm -rf "${DEST}"
mkdir -p "${ROOT}/Vendor"
cp -R build-apple/llama.xcframework "${DEST}"
echo "OK: ${DEST}"
