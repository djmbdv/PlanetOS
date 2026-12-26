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

# Silence noisy GCC warnings that valac inevitably emits in generated C while
# keeping real C errors/warnings enabled.
valac --pkg=glib-2.0 --target-glib=2.56 \
    -X -O2 -X -Wall \
    -X -Wno-unused-but-set-variable \
    -X -Wno-unused-variable \
    -X -Wno-unused-function \
    -X -Wno-discarded-qualifiers \
    -X -Wno-unused-parameter \
    -X -Wno-unused-label \
    -X -Wno-trigraphs \
    $VALA_SRCS \
    -o build/planc.exe
echo "planc rebuilt: $(ls -l build/planc.exe)"
