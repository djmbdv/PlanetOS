#!/bin/sh
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT="${1:-$HERE/build/c2plan}"

mkdir -p "$(dirname "$OUT")"

"$PLANC" \
    "$ROOT/planc/src/buffer.plan" \
    "$ROOT/planc/src/host_native.plan" \
    "$HERE/ast.plan" \
    "$HERE/preproc.plan" \
    "$HERE/lexer.plan" \
    "$HERE/parser.plan" \
    "$HERE/ptr_analyzer.plan" \
    "$HERE/translator_models.plan" \
    "$HERE/translator.plan" \
    "$HERE/main.plan" \
    -o "$OUT"

echo "built: $OUT"
