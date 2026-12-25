# Baut und prüft Ghost für Linux.  Aufruf über Scripts/linux.sh
FROM docker.io/library/rust:1.100-slim-bookworm
RUN rustup component add rustfmt clippy \
 && apt-get update && apt-get install -y --no-install-recommends \
    build-essential pkg-config libasound2-dev ca-certificates curl bzip2 file \
    mingw-w64 zip rpm xvfb libgl1-mesa-dri libgl1 libegl1 libxkbcommon-x11-0 libxcursor1 libxi6 libxrandr2 imagemagick dbus \
 && rm -rf /var/lib/apt/lists/* \
 && rustup target add x86_64-pc-windows-gnu
WORKDIR /src
