#!/usr/bin/env bash
# Builds the PlanetOS JS Engine (pjs.elf)
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"

[ -d "$OUT/library" ] || { echo "Run ./run-qemu.sh --build-only first" >&2; exit 1; }

"$PLANC" -O2 --target=planetos "--library-dir=$OUT/library" \
    "$PORT/value.plan" \
    "$PORT/atom.plan" \
    "$PORT/object.plan" \
    "$PORT/lexer.plan" \
    "$PORT/bytecode.plan" \
    "$PORT/vm.plan" \
    "$PORT/compiler.plan" \
    "$PORT/builtins.plan" \
    "$PORT/tests.plan" \
    "$PORT/test262.plan" \
    "$PORT/main.plan" \
    -o "$OUT/pjs.elf" "$@"

echo "Built $OUT/pjs.elf"
