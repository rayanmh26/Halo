#!/bin/zsh
# Compile Halo (puces Apple + Mac Intel) et crée build/Halo.app.
# ./build.sh dmg  → crée aussi build/Halo.dmg, prêt à distribuer.
set -e
cd "$(dirname "$0")"
APP=build/Halo.app
TMP=build/tmp
rm -rf "$APP" "$TMP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TMP"

for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library -swift-version 5 \
    -target $ARCH-apple-macos26.0 \
    Sources/*.swift -o "$TMP/Halo-$ARCH"
done
lipo -create "$TMP/Halo-arm64" "$TMP/Halo-x86_64" -output "$APP/Contents/MacOS/Halo"
rm -rf "$TMP"

cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - -r="designated => identifier \"local.halo.nowplaying\"" "$APP"
echo "OK: $APP"

if [ "$1" = "dmg" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist 2>/dev/null || echo 1.0)
  STAGE=build/dmg
  rm -rf "$STAGE" build/Halo.dmg
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Halo $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov build/Halo.dmg >/dev/null
  rm -rf "$STAGE"
  echo "OK: build/Halo.dmg"
fi
