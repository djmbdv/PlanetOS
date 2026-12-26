#!/bin/sh
# Builds the native (self-hosted) planc: the compiler compiling its own sources.
#
# Stage 0 is the valac build, and it is the only stage that links GLib -- through
# stage0/host_stage0.vala. From stage 1 on, planc compiles the sources itself and
# takes its host layer from src/host_native.plan, so this list is not the one
# build.sh feeds to valac, and pe.plan/elem_layout.plan/effects.plan have to be
# compiled here as `.plan` sources rather than translated to Vala first.
#
# usage: selfbuild.sh [--stage0 BIN] OUT
#        [--stage0 BIN]  compiler that produces OUT; built with valac if omitted
#        OUT             where to write the self-hosted binary
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)

SRCS="
src/buffer.plan
src/diag.plan
src/preproc.plan
src/lexer.plan
src/ast.plan
src/parser.plan
src/emitter.plan
src/asm.plan
src/dwarf.plan
src/elf.plan
src/spirv.plan
src/opt.plan
src/pe.plan
src/elem_layout.plan
src/effects.plan
src/ir.plan
src/ir_x64.plan
src/ir_struct.plan
src/puzzle_ra.plan
src/codegen.plan
src/main.plan
src/host_native.plan
"

usage () {
    sed -n '4,12p' "$0" | sed 's/^# \{0,1\}//'
}

STAGE0=""
OUT=""
while [ $# -gt 0 ]; do
    case "$1" in
        --stage0)
            [ $# -ge 2 ] || { echo "selfbuild.sh: --stage0 needs a path" >&2; exit 2; }
            STAGE0="$2"
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "selfbuild.sh: unknown option $1" >&2; exit 2 ;;
        *)
            [ -z "$OUT" ] || { echo "selfbuild.sh: only one output path" >&2; exit 2; }
            OUT="$1"
            shift
            ;;
    esac
done

if [ -z "$OUT" ]; then
    usage >&2
    exit 2
fi

TMPDIR_STAGE0=""
cleanup () {
    if [ -n "$TMPDIR_STAGE0" ]; then
        rm -rf "$TMPDIR_STAGE0"
    fi
}
trap cleanup EXIT

# Reuse an up-to-date stage 0 rather than paying for valac again, but never an
# old one: a stale stage 0 would silently build the self-hosted compiler from
# sources it has never seen.
if [ -z "$STAGE0" ] && [ -x "$HERE/build/planc" ] \
    && [ -z "$(find "$HERE/src" "$HERE/stage0" -type f -newer "$HERE/build/planc" -print -quit 2>/dev/null)" ]; then
    STAGE0="$HERE/build/planc"
fi

if [ -z "$STAGE0" ]; then
    TMPDIR_STAGE0=$(mktemp -d)
    # build.sh is chatty on stdout; keep the caller's stdout for its own report.
    sh "$HERE/build.sh" "$TMPDIR_STAGE0/planc" >&2
    STAGE0="$TMPDIR_STAGE0/planc"
fi

if [ ! -x "$STAGE0" ]; then
    if [ -x "$STAGE0.exe" ]; then
        STAGE0="$STAGE0.exe"
    else
        echo "selfbuild.sh: $STAGE0 is not executable" >&2
        exit 1
    fi
fi

mkdir -p "$(dirname "$OUT")"

# Accumulate into $@ so a source tree under a path with spaces still works.
set --
for s in $SRCS; do
    set -- "$@" "$HERE/$s"
done

"$STAGE0" "$@" -o "$OUT"
echo "self-hosted planc: $OUT ($(wc -c <"$OUT") bytes)"
