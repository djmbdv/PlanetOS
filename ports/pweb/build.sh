#!/usr/bin/env bash
# Builds pweb.dlib (WebKit-style engine) and pweb_test.elf
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"
LIBDIR="$OUT/library"
source "$ROOT/tools/inc_build.sh"

[ -d "$LIBDIR" ] || { echo "Run ./run-qemu.sh --build-only first" >&2; exit 1; }
mkdir -p "$LIBDIR/pweb"

eval "$(python3 "$ROOT/tools/dlib_layout.py" plan "$LIBDIR" --shell)"

planc_cached "$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" \
    --import-lib=gee --import-lib=gio --import-lib=soup --import-lib=cairo --import-lib=pango --import-lib=gdk --import-lib=pjs \
    --format=dlib --image-base="$BASE_pweb" \
    "$PORT/dom.plan" \
    "$PORT/css.plan" \
    "$PORT/layout.plan" \
    "$PORT/paint.plan" \
    "$PORT/web_view.plan" \
    -o "$LIBDIR/pweb/pweb.dlib" "$@"

planc_cached "$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" \
    --import-lib=gee --import-lib=gio --import-lib=soup --import-lib=cairo --import-lib=pango --import-lib=gdk --import-lib=pjs --import-lib=pweb \
    "$PORT/pweb_test.plan" \
    -o "$OUT/pweb_test.elf" "$@"

planc_cached "$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" \
    --import-lib=gee --import-lib=gio --import-lib=soup --import-lib=cairo --import-lib=pango --import-lib=gdk --import-lib=spirv --import-lib=venus --import-lib=gsk --import-lib=gtk --import-lib=pjs --import-lib=pweb \
    "$PORT/pweb_app.plan" \
    -o "$OUT/pweb.elf" "$@"

echo "Built $LIBDIR/pweb/pweb.dlib, $OUT/pweb_test.elf, and $OUT/pweb.elf"
