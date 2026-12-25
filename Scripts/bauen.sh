#!/bin/bash
# Baut build/Ghost.app für Apple Silicon.  Aufruf: Scripts/bauen.sh [Version]
set -euo pipefail
VERSION="${1:-0.3.0}"
# „rust-0.4.0-beta.1“ baut die App für alle Systeme aus rust/.
if [[ "$VERSION" == rust-* ]]; then
    cd "$(dirname "$0")/.."
    (cd rust && cargo test --workspace && Scripts/bundle-macos.sh)
    mkdir -p build && rm -rf build/Ghost.app
    ditto rust/build/Ghost.app build/Ghost.app
    exit 0
fi
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { echo "Keine gültige Version: $VERSION" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Ghost.app"
cd "$ROOT"
Scripts/cua-holen.sh
swift build -c release --product Ghost
BIN="$(swift build -c release --show-bin-path)/Ghost"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/Lizenzen"
cp "$BIN" "$APP/Contents/MacOS/Ghost"
# Der Treiber kommt für beide Prozessoren; gebraucht wird nur einer.
if lipo Vendor/cua-driver/cua-driver -verify_arch x86_64 2>/dev/null; then
    lipo Vendor/cua-driver/cua-driver -thin arm64 -output "$APP/Contents/Helpers/cua-driver"
else
    cp Vendor/cua-driver/cua-driver "$APP/Contents/Helpers/"
fi
cp Vendor/cua-driver/LICENSE "$APP/Contents/Resources/Lizenzen/cua-driver.txt"
cp Vendor/cua-driver/THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/Lizenzen/cua-driver-Drittanbieter.md"
cp -R tokens "$APP/Contents/Resources/tokens"
cp -R programme "$APP/Contents/Resources/programme"

SATZ="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$SATZ"
for b in 16 32 128 256 512; do
    sips -z $b $b assets/icon-dunkel-innen.png --out "$SATZ/icon_${b}x${b}.png" >/dev/null
    sips -z $((b * 2)) $((b * 2)) assets/icon-dunkel-innen.png --out "$SATZ/icon_${b}x${b}@2x.png" >/dev/null
done
iconutil -c icns "$SATZ" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Ghost</string>
    <key>CFBundleDisplayName</key><string>Ghost</string>
    <key>CFBundleDevelopmentRegion</key><string>de</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleExecutable</key><string>Ghost</string>
    <key>CFBundleIdentifier</key><string>de.weppelmann.ghost</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Ghost wartet auf dein Weckwort und hört dann deinen Auftrag. Erkannt wird auf diesem Mac, aufgezeichnet wird nichts.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Ghost sichert Dokumente und steuert Programme, wenn du es ihm sagst.</string>
    <key>NSSupportsAutomaticTermination</key><false/>
</dict>
</plist>
PLIST

# Eigenes Zertifikat „Ghost“, sonst ad-hoc — dann vergisst macOS die Freigaben bei jedem Build.
IDENTITAET="${GHOST_SIGNATUR:-Ghost}"
if ! security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITAET\""; then
    IDENTITAET="-"
    echo "Hinweis: ad-hoc signiert, die Freigaben gelten nur für diesen Build."
    echo "Abhilfe, einmalig: Scripts/make-signing-identity.sh"
fi
codesign --force --sign "$IDENTITAET" "$APP/Contents/Helpers/cua-driver"
codesign --force --sign "$IDENTITAET" "$APP"
codesign --verify --strict "$APP"
echo "gebaut: $APP"
