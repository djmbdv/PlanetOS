#!/usr/bin/env bash
# Builds the QuickJS port for PlanetOS.
#
#   ./run-qemu.sh --build-only
#   ./ports/quickjs/build.sh
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
TYPES="$PORT/types.plan"
CUTILS="$PORT/cutils.plan"
DTOA="$PORT/dtoa.plan"
LIBREGEXP="$PORT/libregexp.plan"
LIBUNICODE="$PORT/libunicode.plan"
COMBINED="$PORT/quickjs.plan"
TABLES="$PORT/tables.plan"
GLUE="$PORT/quickjs_platform.plan"
RUNTIME="$ROOT/tools/c2plan_rt.plan"

PLANC_FROM_ENV=0
if [ -n "${PLANC:-}" ]; then
    PLANC_FROM_ENV=1
fi
PLANC="${PLANC:-$ROOT/planc/build/planc}"

default_out () {
    case "$(uname -s 2>/dev/null || echo unknown)" in
        MINGW*|MSYS*|CYGWIN*) echo "$HOME/msys64/tmp/planetos-qemu" ;;
        *) echo "/tmp/planetos-qemu" ;;
    esac
}

OUT="${PLANETOS_OUT:-$(default_out)}"
while [ $# -gt 0 ]; do
    case "$1" in
        --out=*) OUT="${1#--out=}" ;;
        *) echo "build.sh: unknown option $1" >&2; exit 2 ;;
    esac
    shift
done

die() { echo "build: $1" >&2; exit 1; }

if [ ! -x "$PLANC" ] && [ -x "$PLANC.exe" ]; then
    PLANC="$PLANC.exe"
fi
if [ ! -x "$PLANC" ]; then
    if [ "$PLANC_FROM_ENV" = "1" ]; then
        die "PLANC=$PLANC is not executable"
    fi
    die "missing $PLANC; run ./planc/build.sh"
fi
[ -d "$OUT/library" ] || die "no SDK in $OUT; run ./run-qemu.sh --build-only first (or pass --out=)"

echo "planc: compiling qjs.elf..."
"$PLANC" -O2 --target=planetos "--library-dir=$OUT/library" \
    "$RUNTIME" "$TYPES" "$CUTILS" "$DTOA" "$LIBREGEXP" "$LIBUNICODE" "$COMBINED" "$TABLES" "$GLUE" -o "$OUT/qjs.elf" "$@"

echo
echo "Built $OUT/qjs.elf"
