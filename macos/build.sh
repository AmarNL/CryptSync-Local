#!/bin/bash
# Tests, builds and packages CryptSync Local for Apple Silicon Macs. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
OUT="$(cd .. && pwd)/releases/macos/CryptSync-Local-$VERSION.pkg"
mkdir -p "$(dirname "$OUT")"
BUILD="$(mktemp -d)"   # temporary, so no leftovers stay in the project
trap 'rm -rf "$BUILD"' EXIT

CORE=../shared/core
$CORE/engine/build.sh "$BUILD/engine"
SWIFT="swiftc -target arm64-apple-macos14.0 -I $CORE/engine -Xlinker -force_load -Xlinker $BUILD/engine/libSevenZip.a -lc++"

$SWIFT $CORE/*.swift $CORE/tests/main.swift -o "$BUILD/tests"
"$BUILD/tests"
"$BUILD/tests" read ../shared/test-files   # files made on other systems

APP="$BUILD/root/Applications/CryptSync Local.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
$SWIFT -O -parse-as-library $CORE/*.swift Sources/*.swift -o "$APP/Contents/MacOS/CryptSync Local"
cp Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns ../LICENSE "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

# Without this the installer may "update" the copy in the build folder instead of /Applications.
pkgbuild --analyze --root "$BUILD/root" "$BUILD/components.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$BUILD/components.plist"
pkgbuild --root "$BUILD/root" --component-plist "$BUILD/components.plist" --identifier local.cryptsync.pkg \
  --version "$VERSION" --install-location / "$BUILD/raw.pkg" >/dev/null

# Pack it again without file owners, so the installer doesn't contain your Mac username.
mkdir "$BUILD/flat"
(cd "$BUILD/flat" && xar -xf ../raw.pkg && xar --distribution --compression none -cf "$OUT" *)
echo "Built: $OUT"
