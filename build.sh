#!/bin/bash
# Builds Quantum.app in ./build (release, ad-hoc signed).
#
# Usage:  ./build.sh
# Result: build/Quantum.app  (open it with: open build/Quantum.app)

set -euo pipefail
cd "$(dirname "$0")"

APP="build/Quantum.app"

# The compiler lists the texts it finds; a missing translation stops the build.
STRINGS="$(pwd)/.build/localized-strings"
swift build -c release --product Quantum \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "${STRINGS}"
swift tools/check-localizations.swift "${STRINGS}"
BIN="$(swift build -c release --show-bin-path)"

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}/Quantum" "${APP}/Contents/MacOS/Quantum"
cp Resources/Info.plist "${APP}/Contents/Info.plist"
plutil -lint "${APP}/Contents/Info.plist" Resources/*.lproj/*.strings >/dev/null
cp -R Resources/*.lproj "${APP}/Contents/Resources/"
codesign --force --sign - "${APP}"
codesign --verify "${APP}"
echo "Built: $(pwd)/${APP}"
