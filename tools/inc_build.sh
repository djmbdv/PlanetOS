#!/usr/bin/env bash
# Incremental build helpers for PlanetOS (sourced by run-qemu.sh and port build scripts).
# Skips recompilation when output exists, command signature matches, and all dependencies
# (compiler, imported .dlib files, and source files) are older than the output.

FORCE_REBUILD="${FORCE_REBUILD:-0}"

is_target_stale() {
    local out="$1"
    local sig="$2"
    shift 2
    if [ "${FORCE_REBUILD:-0}" = "1" ]; then
        return 0
    fi
    if [ ! -f "$out" ] || [ ! -f "$out.stamp" ]; then
        return 0
    fi
    local old_sig
    old_sig="$(<"$out.stamp")" || return 0
    if [ "$old_sig" != "$sig" ]; then
        return 0
    fi
    local dep
    for dep in "$@"; do
        if [ -e "$dep" ] && [ "$dep" -nt "$out" ]; then
            return 0
        fi
    done
    return 1
}

planc_cached() {
    local planc_bin="$1"
    local out=""
    local nostdlib=0
    local is_spirv=0
    local libdir=""
    local deps=("$planc_bin")
    local args=("$@")
    local i=0
    local n="${#args[@]}"
    while [ "$i" -lt "$n" ]; do
        local a="${args[$i]}"
        case "$a" in
            -o)
                i=$((i + 1))
                out="${args[$i]}"
                ;;
            --library-dir=*)
                libdir="${a#--library-dir=}"
                ;;
            --nostdlib|--freestanding)
                nostdlib=1
                ;;
            --target=spirv)
                is_spirv=1
                ;;
            --import-lib=*)
                local lib="${a#--import-lib=}"
                if [ -n "$libdir" ]; then
                    deps+=("$libdir/$lib/$lib.dlib")
                fi
                ;;
            -*)
                ;;
            *)
                if [ "$i" -gt 0 ] && [ -f "$a" ]; then
                    deps+=("$a")
                fi
                ;;
        esac
        i=$((i + 1))
    done

    if [ -n "$out" ] && [ "$nostdlib" = "0" ] && [ "$is_spirv" = "0" ] && [ -n "$libdir" ]; then
        if [ "$out" != "$libdir/glib/glib.dlib" ]; then
            deps+=("$libdir/glib/glib.dlib")
        fi
    fi

    if [ -z "$out" ]; then
        "$@"
        return $?
    fi

    local sig="$*"
    if ! is_target_stale "$out" "$sig" "${deps[@]}"; then
        return 0
    fi

    "$@" || return $?
    printf '%s' "$sig" > "$out.stamp"
}
