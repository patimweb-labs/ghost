#!/bin/bash
# Holt cua-driver (MIT) in fester Fassung nach Vendor/ und prüft die Summe.
set -euo pipefail
VERSION="0.76.3"
SUMME="b4b5601b61bf9320120c1c192c2bc32b453a60c3b9edc9280c9aacef7249211c"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ZIEL="$ROOT/Vendor/cua-driver"
[ "$(cat "$ZIEL/VERSION" 2>/dev/null)" = "$VERSION" ] && [ -x "$ZIEL/cua-driver" ] && exit 0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
NAME="cua-driver-rs-$VERSION-darwin-arm64"
curl -fsSL -o "$TMP/a.tar.gz" "https://github.com/trycua/cua/releases/download/cua-driver-rs-v$VERSION/$NAME.tar.gz"
echo "$SUMME  $TMP/a.tar.gz" | shasum -a 256 -c - >/dev/null
tar xzf "$TMP/a.tar.gz" -C "$TMP"
mkdir -p "$ZIEL"
cp "$TMP/$NAME/cua-driver" "$TMP/$NAME/LICENSE" "$TMP/$NAME/THIRD_PARTY_NOTICES.md" "$ZIEL/"
echo "$VERSION" > "$ZIEL/VERSION"
