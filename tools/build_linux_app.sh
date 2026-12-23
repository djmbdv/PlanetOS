#!/usr/bin/env bash
# Builds a standalone Linux x86-64 (64-bit) Plan application using planc --target=linux.
#
# Usage:
#   tools/build_linux_app.sh [-o OUTPUT] [--opt -O0|-O1|-O2] [--glib] <app.plan> [extra.plan...]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
OUT=""
OPT="-O2"
USE_GLIB=0
APP_SRCS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|--output)
            OUT="${2:-}"
            shift 2
            ;;
        --opt)
            OPT="${2:-}"
            shift 2
            ;;
        -O0|-O1|-O2)
            OPT="$1"
            shift
            ;;
        --glib)
            USE_GLIB=1
            shift
            ;;
        -h|--help)
            sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            APP_SRCS+=("$1")
            shift
            ;;
    esac
done

if [[ ${#APP_SRCS[@]} -eq 0 ]]; then
    echo "error: no input .plan files specified" >&2
    exit 2
fi

if [[ -z "$OUT" ]]; then
    base="$(basename "${APP_SRCS[0]}" .plan)"
    OUT="/tmp/${base}-linux"
fi

if [[ ! -x "$PLANC" ]]; then
    echo "error: planc binary not found or not executable: $PLANC" >&2
    exit 1
fi

SRCS=("$ROOT/stdlib/linux_sys.plan")

if [[ "$USE_GLIB" -eq 1 ]]; then
    SRCS+=(
        "$ROOT/stdlib/glib/core.plan"
        "$ROOT/stdlib/glib/filestream.plan"
        "$ROOT/stdlib/glib/utils.plan"
        "$ROOT/stdlib/glib/math.plan"
        "$ROOT/stdlib/glib/time.plan"
        "$ROOT/stdlib/glib/thread.plan"
        "$ROOT/stdlib/glib/bit.plan"
        "$ROOT/stdlib/glib/memory.plan"
        "$ROOT/stdlib/glib/atomic.plan"
        "$ROOT/stdlib/glib/bytes.plan"
        "$ROOT/stdlib/glib/codec.plan"
        "$ROOT/stdlib/glib/hashtable.plan"
        "$ROOT/stdlib/glib/queue.plan"
        "$ROOT/stdlib/glib/uri.plan"
        "$ROOT/stdlib/glib/uuid.plan"
        "$ROOT/stdlib/glib/str_rt.plan"
        "$ROOT/stdlib/glib/float_rt.plan"
        "$ROOT/stdlib/glib/bigint.plan"
    )
fi

SRCS+=("${APP_SRCS[@]}")

"$PLANC" --target=linux "$OPT" "${SRCS[@]}" -o "$OUT"
echo "Built Linux x86-64 binary: $OUT"
