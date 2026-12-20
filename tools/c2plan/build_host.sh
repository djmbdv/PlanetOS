#!/bin/sh
# Build c2plan for the *host* (Windows .exe / Linux .so) with valac.
#
# tools/c2plan/build.sh builds the same sources with planc for the guest, which
# emits ELF; that binary cannot run on Windows. This build swaps the two host
# primitives (Planc.Host and Planc.StrBuilder) for GLib implementations and
# leaves every other file untouched, so the translator can be tested natively.
#
# Needs MSYS2 (valac + glib-2.0), not QEMU.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
OUT="${1:-$HERE/build/c2plan.exe}"

mkdir -p "$(dirname "$OUT")"

TMP_VALA=$(mktemp -d)
trap 'rm -rf "$TMP_VALA"' EXIT
for f in host_glib ast preproc lexer parser ptr_analyzer translator_models translator main; do
    cp "$HERE/$f.plan" "$TMP_VALA/$f.vala"
done

valac --pkg=glib-2.0 -o "$OUT" \
    "$TMP_VALA/host_glib.vala" \
    "$TMP_VALA/ast.vala" \
    "$TMP_VALA/preproc.vala" \
    "$TMP_VALA/lexer.vala" \
    "$TMP_VALA/parser.vala" \
    "$TMP_VALA/ptr_analyzer.vala" \
    "$TMP_VALA/translator_models.vala" \
    "$TMP_VALA/translator.vala" \
    "$TMP_VALA/main.vala"

echo "built: $OUT"
