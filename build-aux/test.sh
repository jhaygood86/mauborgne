#!/bin/sh
# Builds with coverage, runs every test on a private Broadway display (no window appears on your
# screen) and checks line coverage. Run inside the SDK; see README.md.
#
# Usage: build-aux/test.sh BUILD_DIR MIN_COVERAGE [meson setup options]
set -eu

build=$1
minimum=$2
shift 2

[ -e "$build/build.ninja" ] || meson setup "$build" --buildtype=debug -Db_coverage=true "$@"
meson compile -C "$build"

find "$build" -name '*.gcda' -delete

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-$(mktemp -d)}"
display=:$((50 + $$ % 40))
gtk4-broadwayd "$display" >/dev/null 2>&1 &
broadway=$!
trap 'kill "$broadway" 2>/dev/null || true' EXIT
sleep 1

GDK_BACKEND=broadway BROADWAY_DISPLAY="$display" MAUBORGNE_REQUIRE_DISPLAY=1 \
    meson test -C "$build" --print-errorlogs

python3 "$(dirname "$0")/../tools/coverage.py" "$build" --min "$minimum"
