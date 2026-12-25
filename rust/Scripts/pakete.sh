#!/bin/bash
# Baut im Container die Pakete für Windows und Linux nach rust/build/pakete.
# Aufruf: Scripts/pakete.sh   (braucht podman oder docker)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
if [ "${1:-}" != "--im-container" ]; then
    WERKZEUG="$(command -v podman || command -v docker)"
    "$WERKZEUG" build -q -t ghost-bau -f "$ROOT/rust/Scripts/linux.Dockerfile" "$ROOT/rust/Scripts"
    exec "$WERKZEUG" run --rm --security-opt label=disable -v "$ROOT:/src" -w /src/rust \
        ghost-bau Scripts/pakete.sh --im-container
fi

cd "$ROOT/rust"
VERSION="$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)"
# In deb und rpm steht „~“ für „vor der fertigen Version“.
PAKETVERSION="${VERSION/-/\~}"
ID="de.weppelmann.ghost"
ZIEL="${CARGO_TARGET_DIR:-$PWD/target}"
AUS="$PWD/build/pakete"
WIN="x86_64-pc-windows-gnu"
A="$(mktemp -d)"
rm -rf "$AUS"
mkdir -p "$AUS"

cargo build --release --locked -p ghost
cargo build --release --locked -p ghost --target "$WIN"

lizenzen() {
    mkdir -p "$1"
    cp ../LICENSE ../NOTICE "$1/"
    cp crates/oberflaeche/schriften/OFL.txt "$1/OFL-InterTight.txt"
    cp crates/oberflaeche/icons/LUCIDE-LICENSE.txt "$1/"
}

# Windows: ZIP mit EXE und den beiden Bibliotheken der Spracherkennung.
W="$A/Ghost-$VERSION"
mkdir -p "$W"
cp "$ZIEL/$WIN/release/ghost.exe" "$W/Ghost.exe"
x86_64-w64-mingw32-strip "$W/Ghost.exe"
cp "$ZIEL/$WIN/release/"{sherpa-onnx-c-api,onnxruntime}.dll "$W/"
lizenzen "$W/Lizenzen"
(cd "$A" && zip -qr9 "$AUS/Ghost-$VERSION-Windows-x64.zip" "Ghost-$VERSION")

# Linux: ein Baum für deb und rpm.
L="$A/baum"
install -Dm755 "$ZIEL/release/ghost" "$L/usr/bin/ghost"
strip "$L/usr/bin/ghost"
install -Dm644 "packaging/linux/$ID.desktop" "$L/usr/share/applications/$ID.desktop"
for g in 48 64 128 256 512; do
    mkdir -p "$L/usr/share/icons/hicolor/${g}x$g/apps"
    convert ../assets/icon-dunkel-innen.png -resize "${g}x$g" -strip \
        "$L/usr/share/icons/hicolor/${g}x$g/apps/$ID.png"
done
lizenzen "$L/usr/share/doc/ghost"

D="$A/deb"
cp -r "$L" "$D"
mkdir -p "$D/DEBIAN"
cat > "$D/DEBIAN/control" <<CONTROL
Package: weppelmann-ghost
Version: $PAKETVERSION
Section: utils
Priority: optional
Architecture: amd64
Depends: libc6 (>= 2.36), libasound2 | libasound2t64, libgl1, libegl1, libx11-6, libxcursor1, libxi6, libxkbcommon-x11-0, xwayland, xdg-desktop-portal, gstreamer1.0-tools, gstreamer1.0-pipewire, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good
Recommends: plasma-desktop, pkexec
Maintainer: Patrick Weppelmann <patimweb@users.noreply.github.com>
Description: Der Computer auf Zuruf
 Ghost sieht den Bildschirm, fragt ein Modell, was zu tun ist, und bedient
 Maus und Tastatur. Gedacht für KDE Plasma auf Wayland.
CONTROL
dpkg-deb --build --root-owner-group "$D" "$AUS/Ghost-$VERSION-Linux-amd64.deb"

cat > "$A/ghost.spec" <<SPEC
Name: weppelmann-ghost
Version: $PAKETVERSION
Release: 1
Summary: Der Computer auf Zuruf
License: MIT
URL: https://github.com/patimweb-labs/ghost
AutoReqProv: no
Requires: glibc >= 2.36, alsa-lib, libglvnd-glx, libglvnd-egl, libX11, libXcursor, libXi, libxkbcommon-x11, xorg-x11-server-Xwayland, xdg-desktop-portal, gstreamer1, gstreamer1-plugins-base, gstreamer1-plugins-good, pipewire-gstreamer
Recommends: plasma-desktop, polkit
%description
Ghost sieht den Bildschirm, fragt ein Modell, was zu tun ist, und bedient
Maus und Tastatur. Gedacht für KDE Plasma auf Wayland.
%install
cp -r $L/. %{buildroot}/
%files
/usr/bin/ghost
/usr/share/applications/$ID.desktop
/usr/share/icons/hicolor/*/apps/$ID.png
/usr/share/doc/ghost
SPEC
rpmbuild -bb --quiet --define "_topdir $A/rpm" --define "_build_id_links none" \
    --define "__os_install_post %{nil}" --target x86_64 "$A/ghost.spec"
cp "$A"/rpm/RPMS/x86_64/*.rpm "$AUS/Ghost-$VERSION-Linux-x86_64.rpm"

cd "$AUS"
sha256sum Ghost-* | tee "Ghost-$VERSION-SHA256.txt"
