#!/bin/bash
# Builds Quantum.app in ./build (release, ad-hoc signed).
#
# Usage:  ./build.sh
# Result: build/Quantum.app  (open it with: open build/Quantum.app)

set -euo pipefail
cd "$(dirname "$0")"

APP="build/Quantum.app"

swift build -c release --product Quantum
BIN="$(swift build -c release --show-bin-path)"

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS"
cp "${BIN}/Quantum" "${APP}/Contents/MacOS/Quantum"
cp Resources/Info.plist "${APP}/Contents/Info.plist"
plutil -lint "${APP}/Contents/Info.plist" >/dev/null
codesign --force --sign - "${APP}"
codesign --verify "${APP}"
echo "Built: $(pwd)/${APP}"
