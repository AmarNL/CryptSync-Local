#!/bin/bash
# Tests, builds and packages CryptSync Local for Linux. Needs Swift, clang and make.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat version.txt)" ARCH="$(dpkg --print-architecture)"
OUT="$(mkdir -p ../releases/linux && cd ../releases/linux && pwd)"
BUILD="$(mktemp -d)"   # temporary, so no leftovers stay in the project
trap 'rm -rf "$BUILD"' EXIT

CORE=../shared/core
$CORE/engine/build.sh "$BUILD/engine"
# The Swift parts are built in, so people don't need to install Swift.
SWIFT="swiftc -static-stdlib -I $CORE/engine -Xlinker --whole-archive -Xlinker $BUILD/engine/libSevenZip.a -Xlinker --no-whole-archive -lstdc++"

$SWIFT $CORE/*.swift $CORE/tests/main.swift -o "$BUILD/tests"
"$BUILD/tests"
"$BUILD/tests" read ../shared/test-files   # files made on other systems

ROOT="$BUILD/root"
mkdir -p "$ROOT"/usr/{bin,share/applications,share/icons/hicolor/256x256/apps,share/doc/cryptsync-local} "$ROOT/etc/xdg/autostart" "$ROOT/DEBIAN"
$SWIFT -O $CORE/*.swift main.swift -o "$ROOT/usr/bin/cryptsync-local"
strip "$ROOT/usr/bin/cryptsync-local"
sed "s/@VERSION@/$VERSION/" cryptsync-local-window >"$ROOT/usr/bin/cryptsync-local-window"
chmod 755 "$ROOT"/usr/bin/*
cp cryptsync-local.png "$ROOT/usr/share/icons/hicolor/256x256/apps/"
cp ../LICENSE "$ROOT/usr/share/doc/cryptsync-local/copyright"
cat >"$ROOT/usr/share/applications/cryptsync-local.desktop" <<END
[Desktop Entry]
Type=Application
Name=CryptSync Local
Comment=Keeps an encrypted copy of a folder in sync
Exec=cryptsync-local-window
Icon=cryptsync-local
Categories=Utility;
END
# Syncs after you log in. It stops by itself if you haven't added any folders.
cat >"$ROOT/etc/xdg/autostart/cryptsync-local.desktop" <<END
[Desktop Entry]
Type=Application
Name=CryptSync Local
Exec=cryptsync-local run
NoDisplay=true
END
chmod -R u=rwX,go=rX "$ROOT"
tar -C "$ROOT" --exclude=./DEBIAN --owner=0 --group=0 -czf "$OUT/cryptsync-local-$VERSION-$ARCH.tar.gz" .
cat >"$ROOT/DEBIAN/control" <<END
Package: cryptsync-local
Version: $VERSION
Architecture: $ARCH
Maintainer: Amar Rassam <88061124+AmarNL@users.noreply.github.com>
Depends: libc6 (>= 2.35), libstdc++6, python3, python3-gi, gir1.2-gtk-3.0
Section: utils
Priority: optional
Homepage: https://github.com/AmarNL/CryptSync-Local
Description: Keeps an encrypted copy of a folder in sync
 Works together with CryptSync on Windows and Macs.
END
dpkg-deb --root-owner-group --build "$ROOT" "$OUT/cryptsync-local_${VERSION}_$ARCH.deb"
ls -la "$OUT"
