#!/bin/sh
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
OUT="${1:-$HERE/build/plan2vala.exe}"
mkdir -p "$(dirname "$OUT")"

TMP_VALA=$(mktemp -d)
trap 'rm -rf "$TMP_VALA"' EXIT
cp "$ROOT/planc/src/buffer.plan" "$TMP_VALA/buffer.vala"
cp "$ROOT/planc/src/diag.plan" "$TMP_VALA/diag.vala"
cp "$ROOT/planc/src/preproc.plan" "$TMP_VALA/preproc.vala"
cp "$ROOT/planc/src/lexer.plan" "$TMP_VALA/lexer.vala"

valac \
    --pkg=glib-2.0 \
    --target-glib=2.56 \
    -X -O2 \
    "$TMP_VALA/buffer.vala" \
    "$TMP_VALA/diag.vala" \
    "$TMP_VALA/preproc.vala" \
    "$TMP_VALA/lexer.vala" \
    "$ROOT/planc/stage0/host_stage0.vala" \
    "$HERE/translator.vala" \
    "$HERE/main.vala" \
    -o "$OUT"

echo "built: $OUT"
