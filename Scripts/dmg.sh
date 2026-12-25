#!/bin/bash
# Packt build/Ghost.app in ein DMG.  Aufruf: Scripts/dmg.sh [Version]
set -euo pipefail
VERSION="${1:-0.3.0}"
VERSION="${VERSION#rust-}"
cd "$(dirname "$0")/.."
[ "$(lipo -archs build/Ghost.app/Contents/MacOS/Ghost)" = "arm64" ] || { echo "Kein reines Apple-Silicon-Programm." >&2; exit 1; }
DMG="build/Ghost-$VERSION-macOS-arm64.dmg"
rm -rf build/dmg
mkdir -p build/dmg
ditto build/Ghost.app build/dmg/Ghost.app
ln -s /Applications build/dmg/Applications
# hdiutil scheitert auf den Runnern gelegentlich („Resource busy“).
for versuch in 1 2 3; do
    rm -f "$DMG"
    hdiutil create -quiet -volname Ghost -srcfolder build/dmg -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG" && break
    [ "$versuch" = 3 ] && exit 1
    sleep 10
done
hdiutil verify -quiet "$DMG"
rm -rf build/dmg
(cd build && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
