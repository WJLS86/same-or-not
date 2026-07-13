#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
APP_NAME="是否一样"
OUTPUT_DIR="${PROJECT_DIR}/build"
APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"

cd "${PROJECT_DIR}"

echo "正在构建发布版本…"
swift build -c release --product "${APP_NAME}"
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "正在生成应用包…"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PROJECT_DIR}/AppResources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${PROJECT_DIR}/AppResources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

echo "正在进行本机临时签名…"
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "构建完成：${APP_BUNDLE}"
