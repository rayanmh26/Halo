#!/bin/zsh
# Compile Halo et crée Halo.app dans ce dossier.
set -e
cd "$(dirname "$0")"
APP=build/Halo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -swift-version 5 \
  -target arm64-apple-macos26.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/Halo"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - -r="designated => identifier \"local.halo.nowplaying\"" "$APP"
echo "OK: $APP"
