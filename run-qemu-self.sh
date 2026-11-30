#!/usr/bin/env bash
# Builds and boots PlanetOS with a planc that planc itself produced.
#
# run-qemu.sh builds the system with the stage-0 compiler, the one valac
# produces. This launcher puts a self-hosted compiler in front of the same build:
#
#   1. stage 0  -- valac builds planc                      (planc/build.sh)
#   2. stage 1  -- that planc builds planc from its sources (planc/selfbuild.sh)
#   3. the system is built by stage 1 and booted in QEMU    (run-qemu.sh)
#
# Step 2 is cached: it only reruns when a planc source is newer than the binary.
# Every argument of run-qemu.sh works here unchanged (--build-only, --headless,
# --add=FILE, --run=CMD, ...); the artifacts go to /tmp/planetos-qemu-self so a
# self-built image and a valac-built one can sit side by side.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${PLANC_SELF_DIR:-$ROOT/planc/build}"
STAGE0="$BUILD_DIR/planc"
SELF="$BUILD_DIR/planc-self"
export PLANETOS_OUT="${PLANETOS_OUT:-/tmp/planetos-qemu-self}"

FORCE=0
CHECK=0
PASSTHRU=()
for arg in "$@"; do
    case "$arg" in
        --rebuild) FORCE=1 ;;
        --check)   CHECK=1 ;;
        -h|--help)
            sed -n '4,14p' "$0" | sed 's/^# \{0,1\}//'
            echo
            echo "usage: run-qemu-self.sh [--rebuild] [--check] [run-qemu.sh options]"
            exit 0
            ;;
        *) PASSTHRU+=("$arg") ;;
    esac
done

stage0_ready () {
    if [ ! -x "$STAGE0" ] && [ -x "$STAGE0.exe" ]; then
        STAGE0="$STAGE0.exe"
    fi
    [ -x "$STAGE0" ]
}

self_is_stale () {
    if [ "$FORCE" = "1" ]; then
        return 0
    fi
    if [ ! -x "$SELF" ]; then
        return 0
    fi
    # Any compiler source, or a rebuilt stage 0, makes the binary out of date.
    if [ -n "$(find "$ROOT/planc/src" "$ROOT/planc/stage0" -type f -newer "$SELF" -print -quit 2>/dev/null)" ]; then
        return 0
    fi
    return 1
}

if ! stage0_ready; then
    echo "== stage 0: building planc with valac =="
    "$ROOT/planc/build.sh"
    stage0_ready || { echo "run-qemu-self: valac did not produce $STAGE0" >&2; exit 1; }
fi

if self_is_stale; then
    echo "== stage 1: planc builds itself =="
    # Build to a sibling and rename, so an interrupted compile cannot leave a
    # half-written binary that the staleness check would then accept.
    rm -f "$SELF.new"
    sh "$ROOT/planc/selfbuild.sh" --stage0 "$STAGE0" "$SELF.new"
    mv -f "$SELF.new" "$SELF"
else
    echo "== stage 1: $SELF is up to date =="
fi

if [ "$CHECK" = "1" ]; then
    echo "== fixed point: rebuilding planc with itself =="
    sh "$ROOT/planc/selfbuild.sh" --stage0 "$SELF" "$SELF.check"
    h_self=$(sha256sum "$SELF" | awk '{print $1}')
    h_check=$(sha256sum "$SELF.check" | awk '{print $1}')
    rm -f "$SELF.check"
    if [ "$h_self" != "$h_check" ]; then
        echo "run-qemu-self: not a fixed point" >&2
        echo "  planc built by planc:  $h_self" >&2
        echo "  planc built by itself: $h_check" >&2
        exit 1
    fi
    echo "   sha256 $h_self (planc built by planc == planc built by itself)"
fi

echo "Self-hosted compiler: $SELF"
echo "                      $(sha256sum "$SELF" | cut -c1-12), $(wc -c <"$SELF") bytes"

# run-qemu.sh reads both of these; exporting PLANC is what makes it skip its own
# stage-0 build and use the self-hosted one for every artifact.
PLANC="$SELF" PLANETOS_OUT="$PLANETOS_OUT" exec "$ROOT/run-qemu.sh" ${PASSTHRU+"${PASSTHRU[@]}"}
