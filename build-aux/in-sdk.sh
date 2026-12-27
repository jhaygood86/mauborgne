#!/bin/sh
# Runs a command in the development build sandbox made with:
#   flatpak run org.flatpak.Builder --user --force-clean --stop-at=mauborgne build-dev io.github.jhaygood86.mauborgne.yml
cd "$(dirname "$0")/.."
exec flatpak build --filesystem="$PWD" --env=CARGO_HOME="$PWD/_build/cargo" \
    --env=PATH=/app/bin:/usr/bin:/usr/lib/sdk/rust-stable/bin \
    --env=PKG_CONFIG_PATH=/app/lib/pkgconfig:/app/lib64/pkgconfig:/app/share/pkgconfig "${BUILD_DIR:-build-dev}" "$@"
