#!/usr/bin/env bash
# Builds standalone Linux x86-64 pjs-run using planc -O2.
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT="${1:-/tmp/pjs-run-linux}"

GLIB_SRCS=(
    "$ROOT/stdlib/glib/core.vala"
    "$ROOT/stdlib/glib/filestream.plan"
    "$ROOT/stdlib/glib/utils.vala"
    "$ROOT/stdlib/glib/math.vala"
    "$ROOT/stdlib/glib/regex.vala"
    "$ROOT/stdlib/glib/time.plan"
    "$ROOT/stdlib/glib/thread.vala"
    "$ROOT/stdlib/glib/bit.plan"
    "$ROOT/stdlib/glib/memory.plan"
    "$ROOT/stdlib/glib/atomic.vala"
    "$ROOT/stdlib/glib/bytes.plan"
    "$ROOT/stdlib/glib/codec.vala"
    "$ROOT/stdlib/glib/hashtable.vala"
    "$ROOT/stdlib/glib/queue.plan"
    "$ROOT/stdlib/glib/uri.plan"
    "$ROOT/stdlib/glib/uuid.plan"
    "$ROOT/stdlib/glib/str_rt.plan"
    "$ROOT/stdlib/glib/float_rt.plan"
    "$ROOT/stdlib/glib/bigint.plan"
)

"$PLANC" -O2 -D LINUX \
    "$ROOT/stdlib/linux_sys.plan" \
    "${GLIB_SRCS[@]}" \
    "$PORT/value.plan" \
    "$PORT/atom.plan" \
    "$PORT/object.plan" \
    "$PORT/lexer.plan" \
    "$PORT/bytecode.plan" \
    "$PORT/vm.plan" \
    "$PORT/compiler.plan" \
    "$PORT/builtins.plan" \
    "$PORT/node_ext.plan" \
    "$PORT/engine.plan" \
    "$PORT/pjs_run.plan" \
    -o "$OUT"

echo "Built $OUT"
