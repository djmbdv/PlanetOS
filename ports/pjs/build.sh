#!/usr/bin/env bash
# Builds PJS as a shared library (pjs.dlib) + pjs-run.elf and pjs-test.elf
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"
LIBDIR="$OUT/library"
source "$ROOT/tools/inc_build.sh"

[ -d "$LIBDIR" ] || { echo "Run ./run-qemu.sh --build-only first" >&2; exit 1; }
mkdir -p "$LIBDIR/pjs"

eval "$(python3 "$ROOT/tools/dlib_layout.py" plan "$LIBDIR" --shell)"

"$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" --import-lib=gio --import-lib=soup --format=dlib --image-base="$BASE_pjs" \
    "$PORT/value.plan" \
    "$PORT/atom.plan" \
    "$PORT/object.plan" \
    "$PORT/lexer.plan" \
    "$PORT/bytecode.plan" \
    "$PORT/vm.plan" \
    "$PORT/compiler.plan" \
    "$PORT/builtins.plan" \
    "$PORT/intl.plan" \
    "$PORT/es2026.plan" \
    "$PORT/web_api.plan" \
    "$PORT/node_ext.plan" \
    "$PORT/engine.plan" \
    -o "$LIBDIR/pjs/pjs.dlib" "$@"

planc_cached "$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" --import-lib=gio --import-lib=soup --import-lib=pjs \
    "$PORT/pm.plan" \
    "$PORT/pjs_run.plan" \
    -o "$OUT/pjs-run.elf" "$@"

planc_cached "$PLANC" -O2 --target=planetos "--library-dir=$LIBDIR" --import-lib=gio --import-lib=soup --import-lib=pjs \
    "$PORT/pm.plan" \
    "$PORT/tests.plan" \
    "$PORT/test262.plan" \
    "$PORT/pjs_test.plan" \
    -o "$OUT/pjs-test.elf" "$@"

echo "Built $LIBDIR/pjs/pjs.dlib, $OUT/pjs-run.elf, $OUT/pjs-test.elf"
