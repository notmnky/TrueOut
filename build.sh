#!/bin/bash
# Builds build/TrueOut.app with the Xcode command-line tools. No Xcode project needed.
#   ./build.sh          build
#   ./build.sh run      build, then launch
#   ./build.sh install  build, copy to /Applications, launch
set -euo pipefail
cd "$(dirname "$0")"

APP="build/TrueOut.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
TARGET="arm64-apple-macos15.0"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

echo "› compiling DSP core"
xcrun clang -c -O3 -std=c11 -Wall -target "$TARGET" -isysroot "$SDK" \
  Sources/DSP/TODSP.c -o build/obj/TODSP.o

echo "› compiling app"
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$TARGET" -sdk "$SDK" \
  -import-objc-header Sources/DSP/TODSP.h \
  Sources/App/*.swift build/obj/TODSP.o \
  -framework CoreAudio -framework AudioToolbox -framework ServiceManagement \
  -o "$APP/Contents/MacOS/TrueOut"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/profiles.json Resources/AutoEq-LICENSE.txt Resources/OPRA-LICENSE.txt Resources/opra-logo.png "$APP/Contents/Resources/"
cp -R Resources/Fonts "$APP/Contents/Resources/"

echo "› signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP"

echo "✓ $APP ($(du -sh "$APP" | cut -f1))"

case "${1:-}" in
  run) open "$APP" ;;
  install)
    pkill -x TrueOut 2>/dev/null || true
    rm -rf /Applications/TrueOut.app
    cp -R "$APP" /Applications/
    open /Applications/TrueOut.app
    echo "✓ installed to /Applications" ;;
esac
