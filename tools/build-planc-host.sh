#!/bin/sh
# Rebuild the stage-0 planc with the MSYS2 UCRT64 valac (host toolchain).
# The compiler sources mix .vala and .plan. The .plan modules go through
# tools/plan2vala first, exactly as planc/build.sh does, so the Linux Vala
# oracle is not needed here either.
set -eu
export PATH=/ucrt64/bin:/usr/bin:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
cd "$ROOT/planc"

PLAN2VALA="$ROOT/tools/plan2vala/build/plan2vala.exe"
STAGE0_RT="$ROOT/tools/plan2vala/plan_stage0_rt.vala"

SRCS="
src/buffer.vala
src/diag.vala
src/preproc.vala
src/lexer.vala
src/ast.vala
src/parser.vala
src/emitter.vala
src/asm.vala
src/dwarf.plan
src/elf.vala
src/spirv.vala
src/opt.vala
src/pe.plan
src/elem_layout.plan
src/effects.plan
src/puzzle_ra.vala
src/codegen.vala
src/main.vala
stage0/host_stage0.vala
"

STAGE0_DIR=$(mktemp -d)
trap 'rm -rf "$STAGE0_DIR" src/*.vala.c stage0/*.vala.c' EXIT

VALA_SRCS=""
HAS_PLAN=0
for s in $SRCS; do
    case "$s" in
        *.plan)
            if [ "$HAS_PLAN" = "0" ]; then
                if [ ! -x "$PLAN2VALA" ] \
                    || [ "$ROOT/tools/plan2vala/translator.vala" -nt "$PLAN2VALA" ] \
                    || [ "$ROOT/tools/plan2vala/main.vala" -nt "$PLAN2VALA" ] \
                    || [ "$STAGE0_RT" -nt "$PLAN2VALA" ]; then
                    sh "$ROOT/tools/plan2vala/build.sh" "$PLAN2VALA" >/dev/null
                fi
                VALA_SRCS="$VALA_SRCS $STAGE0_RT"
                HAS_PLAN=1
            fi
            base=$(basename "$s" .plan)
            out_s="$STAGE0_DIR/$base.stage0.vala"
            "$PLAN2VALA" "$s" -o "$out_s"
            VALA_SRCS="$VALA_SRCS $out_s"
            ;;
        *)
            VALA_SRCS="$VALA_SRCS $s"
            ;;
    esac
done

valac --pkg=glib-2.0 --target-glib=2.56 -X -O2 -X -Wall $VALA_SRCS \
    -o build/planc.exe
echo "planc rebuilt: $(ls -l build/planc.exe)"
