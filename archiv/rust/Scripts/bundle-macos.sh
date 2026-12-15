#!/bin/bash
# Baut Ghost.app aus dem Rust-Workspace (crates/ghost). Bündel-ID bleibt
# `de.weppelmann.ghost`; die Freigaben (Bedienungshilfen, Bildschirmaufnahme)
# gelten pro Bündel-ID + Signatur und bleiben über Updates erhalten.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Ghost.app"
cd "$ROOT"

# Homebrews älteres cargo überdeckt sonst rustup.
for t in stable-aarch64-apple-darwin 1.100.0-aarch64-apple-darwin; do
    if [ -x "$HOME/.rustup/toolchains/$t/bin/cargo" ]; then
        export PATH="$HOME/.rustup/toolchains/$t/bin:$PATH"
        break
    fi
done
cargo build --release -p ghost
BIN="$ROOT/target/release/ghost"
BRUECKE="$ROOT/crates/stimme/phonon-bruecke/.build/release"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Ghost"
cp "$BRUECKE/libPhononBruecke.dylib" "$APP/Contents/Frameworks/"
ditto "$ROOT/Vendor/PhononCoreML.xcframework/macos-arm64/PhononCoreML.framework" \
      "$APP/Contents/Frameworks/PhononCoreML.framework"
# Den Build-Ordner aus dem Suchpfad nehmen: im Bündel zählt nur Frameworks/.
install_name_tool -delete_rpath "$BRUECKE" "$APP/Contents/MacOS/Ghost" 2>/dev/null || true
install_name_tool -add_rpath "@loader_path" "$APP/Contents/Frameworks/libPhononBruecke.dylib" 2>/dev/null || true
cp "$ROOT/crates/oberflaeche/schriften/OFL.txt" "$APP/Contents/Resources/OFL-InterTight.txt"
cp "$ROOT/crates/oberflaeche/icons/LUCIDE-LICENSE.txt" "$APP/Contents/Resources/"

for m in "$HOME/Library/Application Support/Ghost/Modelle" "$HOME/Library/Application Support/PhononDiktat/Models"; do
    for f in NOTICE LICENSE-WEIGHTS-CC-BY-4.0.txt LICENSE-RUNTIME-Apache-2.0.txt; do
        [ -f "$m/Phonon-2.5-CoreML/$f" ] && cp "$m/Phonon-2.5-CoreML/$f" "$APP/Contents/Resources/" || true
    done
done

ICON_SRC="$ROOT/assets/icon-dunkel-innen.png"
ICONSET="$(mktemp -d)"
mkdir -p "$ICONSET/AppIcon.iconset" "$ROOT/build"
for base in 16 32 128 256 512; do
    sips -z $base $base "$ICON_SRC" --out "$ICONSET/AppIcon.iconset/icon_${base}x${base}.png" >/dev/null
    dbl=$((base * 2))
    sips -z $dbl $dbl "$ICON_SRC" --out "$ICONSET/AppIcon.iconset/icon_${base}x${base}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET/AppIcon.iconset" -o "$ROOT/build/AppIcon.icns"
rm -rf "$ICONSET"
cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

VERSION="$(grep -m1 '^version' "$ROOT/Cargo.toml" | cut -d'"' -f2)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Ghost</string>
    <key>CFBundleDisplayName</key><string>Ghost</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleExecutable</key><string>Ghost</string>
    <key>CFBundleIdentifier</key><string>de.weppelmann.ghost</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Ghost hört zu, solange du die Sprechtaste hältst. Die Aufnahme wird auf diesem Mac erkannt und nicht gespeichert.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
</dict>
</plist>
PLIST

# Eigenes Zertifikat „Ghost“, sonst ad-hoc (dann vergisst macOS die Freigaben
# bei jedem Build).
IDENTITY="${GHOST_SIGNATUR:-Ghost}"
if ! security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
    IDENTITY="-"
    echo "  Hinweis: ad-hoc signiert — macOS vergisst die Freigaben bei jedem Build."
    echo "  Abhilfe, einmalig: Scripts/make-signing-identity.sh"
fi
codesign --force --sign "$IDENTITY" "$APP/Contents/Frameworks/PhononCoreML.framework" 2>&1 | sed 's/^/  /'
codesign --force --sign "$IDENTITY" "$APP/Contents/Frameworks/libPhononBruecke.dylib" 2>&1 | sed 's/^/  /'
codesign --force --sign "$IDENTITY" "$APP" 2>&1 | sed 's/^/  /'
codesign --verify --verbose=2 "$APP" 2>&1 | sed 's/^/  /'
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true
echo "gebaut: $APP"
