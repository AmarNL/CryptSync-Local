#!/bin/bash
# Tests, builds and packages CryptSync Local for Apple Silicon Macs. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
OUT="$(cd .. && pwd)/releases/macos/CryptSync-Local-$VERSION.pkg"
mkdir -p "$(dirname "$OUT")"
BUILD="$(mktemp -d)"   # temporary, so no leftovers stay in the project
trap 'rm -rf "$BUILD"' EXIT

Engine/build.sh "$BUILD/engine"
SWIFT="swiftc -target arm64-apple-macos14.0 -import-objc-header Engine/SevenZip.h -Xlinker -force_load -Xlinker $BUILD/engine/libSevenZip.a -lc++"

$SWIFT Sources/{Names,Rules,Sync}.swift Tests/main.swift -o "$BUILD/tests"
"$BUILD/tests"
# On GitHub, also open the file that the Windows tests made.
if [ -n "${TEST_FILES:-}" ]; then "$BUILD/tests" read "$TEST_FILES"; fi

APP="$BUILD/root/Applications/CryptSync Local.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
$SWIFT -O -parse-as-library Sources/*.swift -o "$APP/Contents/MacOS/CryptSync Local"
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
