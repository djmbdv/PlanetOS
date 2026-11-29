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
GLUE="$PORT/doom_platform.plan"
RUNTIME="$ROOT/tools/c2plan_rt.plan"
PLANC="$ROOT/planc/build/planc"

REGEN=0
OUT="${PLANETOS_OUT:-$HOME/msys64/tmp/planetos-qemu}"
while [ $# -gt 0 ]; do
    case "$1" in
        --regenerate) REGEN=1 ;;
        --out=*) OUT="${1#--out=}" ;;
        *) echo "build.sh: unknown option $1" >&2; exit 2 ;;
    esac
    shift
done

die() { echo "build: $1" >&2; exit 1; }

[ -x "$PLANC" ] || [ -x "$PLANC.exe" ] || die "missing $PLANC; run ./planc/build.sh"
[ -x "$PLANC" ] || PLANC="$PLANC.exe"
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
    --import-lib=cairo --import-lib=gdk "$RUNTIME" "$COMBINED" "$GLUE" -o "$OUT/doom.elf"

echo
echo "Built $OUT/doom.elf"
echo "Run it (needs freedoom1.wad, see README.md):"
echo "  ./run-qemu.sh --headless --add=doom.elf --add=freedoom1.wad \\"
echo "      --run='doom.elf -iwad /freedoom1.wad' --run-seconds=60"
