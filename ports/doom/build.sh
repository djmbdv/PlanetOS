#!/usr/bin/env bash
# Builds the DOOM port (doomgeneric) for PlanetOS. See build.ps1 for the long
# description; this is the Linux/macOS/MSYS2 counterpart.
#
#   ./run-qemu.sh --build-only
#   ./ports/doom/build.sh
#   ./run-qemu.sh --headless --add=doom.elf --add=freedoom1.wad \
#       --run='doom.elf -iwad /freedoom1.wad' --run-seconds=60
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
UPSTREAM="$PORT/upstream"
COMBINED="$PORT/doom.plan"
TABLES="$PORT/tables.plan"
GLUE="$PORT/doom_platform.plan"
RUNTIME="$ROOT/tools/c2plan_rt.plan"
# Same overrides as run-qemu.sh, so the port can be built by whichever compiler
# produced the SDK: PLANC selects it and PLANETOS_OUT the artifact directory.
PLANC_FROM_ENV=0
if [ -n "${PLANC:-}" ]; then
    PLANC_FROM_ENV=1
fi
PLANC="${PLANC:-$ROOT/planc/build/planc}"

# /tmp/planetos-qemu is where run-qemu.sh writes on Linux and macOS; MSYS2
# keeps its artifacts under <msys64>\tmp, which $HOME/msys64 names here.
default_out () {
    case "$(uname -s 2>/dev/null || echo unknown)" in
        MINGW*|MSYS*|CYGWIN*) echo "$HOME/msys64/tmp/planetos-qemu" ;;
        *) echo "/tmp/planetos-qemu" ;;
    esac
}

REGEN=0
OUT="${PLANETOS_OUT:-$(default_out)}"
while [ $# -gt 0 ]; do
    case "$1" in
        --regenerate) REGEN=1 ;;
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

if [ "$REGEN" -eq 1 ]; then
    # doom.plan is maintained by hand: the c2vala output needs the structural
    # port fixes that used to live in fix_doom_vala.py, so regenerating it here
    # would silently throw them away.
    die "doom.plan is hand-maintained; translate upstream/*.c with c2vala and port the result manually"
fi

echo "planc: compiling doom.elf..."
# -O2 enables the register allocator and the bounds-check elimination.
"$PLANC" -O2 --target=planetos "--library-dir=$OUT/library" \
    --import-lib=cairo --import-lib=gdk "$RUNTIME" "$COMBINED" "$TABLES" "$GLUE" -o "$OUT/doom.elf"

echo
echo "Built $OUT/doom.elf"
echo "Run it (needs freedoom1.wad, see README.md):"
echo "  ./run-qemu.sh --headless --add=doom.elf --add=freedoom1.wad \\"
echo "      --run='doom.elf -iwad /freedoom1.wad' --run-seconds=60"
