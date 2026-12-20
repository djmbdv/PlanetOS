#!/bin/sh
# Slice 0 test suite.
#
# Every valid case must compile, run with the expected stdout and exit status,
# and satisfy the invariants the slice exists to prove:
#   I2   the binary has no undefined symbols (it links nothing)
#   KR-03 no segment is writable and executable at the same time
# Every invalid case must be rejected with a positioned diagnostic and exit 1.
#
# Usage: ./run.sh            run the suite
#        KEEP=1 ./run.sh     keep the build directory
set -u

HERE=$(cd "$(dirname "$0")" && pwd)

IS_WIN=0
case "$(uname -s 2>/dev/null || echo unknown)" in
    MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;;
esac

if [ -z "${PLANC:-}" ]; then
    if [ "$IS_WIN" = "1" ] && [ -x "$HERE/../build/planc.exe" ]; then
        PLANC="$HERE/../build/planc.exe"
    else
        PLANC="$HERE/../build/planc"
    fi
fi

PYTHON_BIN=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)

RUN_MODE="native"
TARGET_FLAGS=""
BIN_EXT=""
if [ "$IS_WIN" = "1" ]; then
    req_target="${PLANC_TEST_TARGET:-windows}"
    if [ "$req_target" = "linux" ]; then
        RUN_MODE="wsl"
    else
        RUN_MODE="windows"
        TARGET_FLAGS="--target=windows"
        BIN_EXT=".exe"
    fi
fi

WORK=${WORK:-$(mktemp -d)}
PASS=0
FAIL=0

cleanup () {
    [ "${KEEP:-0}" = "1" ] || rm -rf "$WORK"
}
trap cleanup EXIT

if [ ! -x "$PLANC" ]; then
    echo "run.sh: no planc at $PLANC (run ../build.sh)" >&2
    exit 2
fi

ok () {
    PASS=$((PASS + 1))
    echo "PASS $1"
}

ko () {
    FAIL=$((FAIL + 1))
    echo "FAIL $1: $2"
}

files_equal () {
    if command -v cmp >/dev/null 2>&1; then
        cmp -s "$1" "$2"
        return $?
    fi
    "$PYTHON_BIN" - "$1" "$2" <<'PYEOF'
import sys
a = open(sys.argv[1], "rb").read().replace(b"\r\n", b"\n")
b = open(sys.argv[2], "rb").read().replace(b"\r\n", b"\n")
sys.exit(0 if a == b else 1)
PYEOF
}

to_wsl_path () {
    if command -v wslpath >/dev/null 2>&1; then
        wslpath -a "$1"
    else
        local winp
        winp=$(cygpath -m "$1" 2>/dev/null || echo "$1")
        wsl wslpath -a "$winp"
    fi
}

run_bin () {
    if [ "$RUN_MODE" = "wsl" ]; then
        wsl "$(to_wsl_path "$1")"
    else
        "$1"
    fi
}

check_elf () {
    name=$1
    binary=$2

    if [ "$RUN_MODE" = "windows" ]; then
        if ! "$PYTHON_BIN" - "$binary" <<'PYEOF'
import struct, sys
b = open(sys.argv[1], "rb").read()
assert len(b) >= 64 and b[:2] == b"MZ"
pe_off = struct.unpack_from("<I", b, 0x3C)[0]
assert b[pe_off:pe_off+4] == b"PE\x00\x00"
PYEOF
        then
            ko "$name" "invalid PE executable"
            return 1
        fi
        return 0
    fi

    if [ "$RUN_MODE" = "wsl" ] && ! wsl sh -c "command -v readelf >/dev/null 2>&1"; then
        if ! "$PYTHON_BIN" - "$binary" <<'PYEOF'
import struct, sys
b = open(sys.argv[1], "rb").read()
assert len(b) >= 64 and b[:4] == b"\x7fELF", "not ELF"
e_type, = struct.unpack_from("<H", b, 16)
assert e_type == 2, "not ET_EXEC"
e_phoff, = struct.unpack_from("<Q", b, 32)
e_phentsize, e_phnum = struct.unpack_from("<HH", b, 54)
loads = 0
for i in range(e_phnum):
    p_type, p_flags = struct.unpack_from("<II", b, e_phoff + i * e_phentsize)
    if p_type == 1:
        loads += 1
        assert (p_flags & 3) != 3 or (p_flags & 1) == 0 or (p_flags & 2) == 0, "segment is RWX"
assert loads == 3, f"expected 3 PT_LOAD, got {loads}"
PYEOF
        then
            ko "$name" "invalid ELF64 ET_EXEC"
            return 1
        fi
        return 0
    fi

    if [ "$RUN_MODE" = "wsl" ]; then
        wbin=$(to_wsl_path "$binary")
        if ! wsl readelf -h "$wbin" | grep -q 'Type:.*EXEC'; then
            ko "$name" "not ET_EXEC"
            return 1
        fi
        if [ "$(wsl readelf -lW "$wbin" | grep -c '^  LOAD')" != "3" ]; then
            ko "$name" "expected exactly 3 PT_LOAD segments"
            return 1
        fi
        if wsl readelf -lW "$wbin" | grep '^  LOAD' | grep -q 'RWE'; then
            ko "$name" "segment is RWX"
            return 1
        fi
        if [ -n "$(wsl nm -u "$wbin" 2>/dev/null)" ]; then
            ko "$name" "undefined symbols present"
            return 1
        fi
        return 0
    fi

    if ! readelf -h "$binary" | grep -q 'Type:.*EXEC'; then
        ko "$name" "not ET_EXEC"
        return 1
    fi
    if [ "$(readelf -lW "$binary" | grep -c '^  LOAD')" != "3" ]; then
        ko "$name" "expected exactly 3 PT_LOAD segments"
        return 1
    fi
    if readelf -lW "$binary" | grep '^  LOAD' | grep -q 'RWE'; then
        ko "$name" "segment is RWX"
        return 1
    fi
    if [ -n "$(nm -u "$binary" 2>/dev/null)" ]; then
        ko "$name" "undefined symbols present"
        return 1
    fi
    return 0
}

echo "== valid (mode=$RUN_MODE) =="
for src in "$HERE"/valid/*.vala; do
    name=$(basename "$src" .vala)
    if [ "$RUN_MODE" = "windows" ]; then
        case "$name" in
            async_goroutines|channels_and_mutex|bounded_channels|sync_no_async)
                continue
                ;;
        esac
    fi
    binary="$WORK/${name}${BIN_EXT}"
    asm_opt=""
    [ -f "$HERE/valid/$name.allow_asm" ] && asm_opt="--allow-asm-anywhere"

    if ! "$PLANC" $TARGET_FLAGS $asm_opt "$src" -o "$binary" 2>"$WORK/$name.err"; then
        ko "$name" "compile failed: $(cat "$WORK/$name.err")"
        continue
    fi

    if ! check_elf "$name" "$binary"; then
        continue
    fi

    run_bin "$binary" >"$WORK/$name.stdout" 2>&1
    actual_code=$?

    expected_code=0
    [ -f "$HERE/valid/$name.code" ] && expected_code=$(cat "$HERE/valid/$name.code")

    if [ "$actual_code" != "$expected_code" ]; then
        ko "$name" "exit $actual_code, expected $expected_code"
        continue
    fi

    if [ -f "$HERE/valid/$name.out" ]; then
        if ! files_equal "$WORK/$name.stdout" "$HERE/valid/$name.out"; then
            ko "$name" "stdout differs from $name.out"
            continue
        fi
    elif [ -s "$WORK/$name.stdout" ]; then
        ko "$name" "expected no output"
        continue
    fi

    ok "$name"
done

echo "== invalid =="
for src in "$HERE"/invalid/*.vala; do
    name=$(basename "$src" .vala)
    binary="$WORK/reject_$name"

    "$PLANC" "$src" -o "$binary" 2>"$WORK/$name.err"
    code=$?

    if [ "$code" != "1" ]; then
        ko "$name" "exit $code, expected 1"
        continue
    fi
    if [ -e "$binary" ]; then
        ko "$name" "wrote an output file for a rejected program"
        continue
    fi
    if ! grep -q '^planc: ' "$WORK/$name.err"; then
        ko "$name" "diagnostic does not start with 'planc: '"
        continue
    fi
    # Every diagnostic must carry a position, except whole-program ones.
    case $name in
        no_main) ;;
        *)
            if ! grep -qE '[0-9]+:[0-9]+' "$WORK/$name.err"; then
                ko "$name" "diagnostic has no line:column"
                continue
            fi
            ;;
    esac

    ok "$name"
done

echo "== visibility =="
for src in "$HERE"/visibility/*.vala; do
    [ -e "$src" ] || continue
    name=$(basename "$src" .vala)
    binary="$WORK/vis_$name$BIN_EXT"
    case "$name" in
        ok_*)
            if ! "$PLANC" $TARGET_FLAGS --enforce-visibility "$src" -o "$binary" 2>"$WORK/$name.err"; then
                ko "$name" "compile failed: $(cat "$WORK/$name.err")"
                continue
            fi
            if ! check_elf "$name" "$binary"; then
                continue
            fi
            run_bin "$binary" >"$WORK/$name.stdout" 2>&1
            actual_code=$?
            expected_code=0
            [ -f "$HERE/visibility/$name.code" ] && expected_code=$(cat "$HERE/visibility/$name.code")
            if [ "$actual_code" != "$expected_code" ]; then
                ko "$name" "exit $actual_code, expected $expected_code"
                continue
            fi
            if [ -f "$HERE/visibility/$name.out" ]; then
                if ! files_equal "$WORK/$name.stdout" "$HERE/visibility/$name.out"; then
                    ko "$name" "stdout differs from $name.out"
                    continue
                fi
            elif [ -s "$WORK/$name.stdout" ]; then
                ko "$name" "expected no output"
                continue
            fi
            ok "$name"
            ;;
        bad_*)
            "$PLANC" $TARGET_FLAGS --enforce-visibility "$src" -o "$WORK/reject_$name$BIN_EXT" 2>"$WORK/$name.err"
            code=$?
            if [ "$code" != "1" ]; then
                ko "$name" "exit $code, expected 1"
                continue
            fi
            if [ -e "$WORK/reject_$name$BIN_EXT" ]; then
                ko "$name" "wrote an output file for a rejected program"
                continue
            fi
            if ! grep -q '^planc: ' "$WORK/$name.err"; then
                ko "$name" "diagnostic does not start with 'planc: '"
                continue
            fi
            if ! grep -qE '[0-9]+:[0-9]+' "$WORK/$name.err"; then
                ko "$name" "diagnostic has no line:column"
                continue
            fi
            ok "$name"
            ;;
    esac
done

ROOT=$(cd "$HERE/../.." && pwd)

echo "== safe extensions =="
for src in "$HERE"/safe_ext/*.vala; do
    [ -e "$src" ] || continue
    name=$(basename "$src" .vala)
    binary="$WORK/sx_$name$BIN_EXT"
    mods=""
    case "$name" in
        arena*) mods="$ROOT/stdlib/glib/arena.plan" ;;
        simd*)  mods="$ROOT/stdlib/glib/simd.plan" ;;
    esac
    if ! "$PLANC" $TARGET_FLAGS --allow-asm-anywhere $mods "$src" -o "$binary" 2>"$WORK/$name.err"; then
        ko "$name" "compile failed: $(cat "$WORK/$name.err")"
        continue
    fi
    if ! check_elf "$name" "$binary"; then
        continue
    fi
    run_bin "$binary" >"$WORK/$name.stdout" 2>&1
    code=$?
    if [ "$code" != "0" ]; then
        ko "$name" "exit $code, expected 0"
        continue
    fi
    if [ -f "$HERE/safe_ext/$name.out" ] && ! files_equal "$WORK/$name.stdout" "$HERE/safe_ext/$name.out"; then
        ko "$name" "stdout differs from $name.out"
        continue
    fi
    ok "$name"
done

echo "== ownership =="
for src in "$HERE"/ownership/*.vala; do
    [ -e "$src" ] || continue
    name=$(basename "$src" .vala)
    binary="$WORK/own_$name$BIN_EXT"
    case "$name" in
        ok_*)
            if ! "$PLANC" $TARGET_FLAGS --strict-ownership "$src" -o "$binary" 2>"$WORK/$name.err"; then
                ko "$name" "compile failed: $(cat "$WORK/$name.err")"
                continue
            fi
            run_bin "$binary" >"$WORK/$name.stdout" 2>&1
            code=$?
            if [ "$code" != "0" ]; then
                ko "$name" "exit $code, expected 0"
                continue
            fi
            if [ -f "$HERE/ownership/$name.out" ] && ! files_equal "$WORK/$name.stdout" "$HERE/ownership/$name.out"; then
                ko "$name" "stdout differs from $name.out"
                continue
            fi
            ok "$name"
            ;;
        *)
            "$PLANC" $TARGET_FLAGS --strict-ownership "$src" -o "$WORK/reject_$name$BIN_EXT" 2>"$WORK/$name.err"
            code=$?
            if [ "$code" != "1" ]; then
                ko "$name" "exit $code, expected 1"
                continue
            fi
            if [ -e "$WORK/reject_$name$BIN_EXT" ]; then
                ko "$name" "wrote an output file for a rejected program"
                continue
            fi
            if ! grep -qE '^planc: .*[0-9]+:[0-9]+' "$WORK/$name.err"; then
                ko "$name" "diagnostic has no position"
                continue
            fi
            ok "$name"
            ;;
    esac
done

echo "== debug memory =="
for src in "$HERE"/debugmem/*.vala; do
    [ -e "$src" ] || continue
    name=$(basename "$src" .vala)
    binary="$WORK/dmem_$name$BIN_EXT"
    if ! "$PLANC" $TARGET_FLAGS --debug-memory "$src" -o "$binary" 2>"$WORK/$name.err"; then
        ko "$name" "compile failed: $(cat "$WORK/$name.err")"
        continue
    fi
    if ! check_elf "$name" "$binary"; then
        continue
    fi
    run_bin "$binary" >"$WORK/$name.stdout" 2>"$WORK/$name.runerr"
    code=$?
    case "$name" in
        ok_*)
            if [ "$code" != "0" ]; then
                ko "$name" "exit $code, expected 0"
                continue
            fi
            if [ -f "$HERE/debugmem/$name.out" ] && ! files_equal "$WORK/$name.stdout" "$HERE/debugmem/$name.out"; then
                ko "$name" "stdout differs from $name.out"
                continue
            fi
            ;;
        *)
            expected="planc: panic: "
            [ -f "$HERE/debugmem/$name.panic" ] && expected=$(cat "$HERE/debugmem/$name.panic")
            if [ "$code" != "134" ]; then
                ko "$name" "exit $code, expected 134"
                continue
            fi
            if ! grep -qF "$expected" "$WORK/$name.runerr"; then
                ko "$name" "missing panic diagnostic '$expected'"
                continue
            fi
            ;;
    esac
    ok "$name"
done

echo "== bounds =="
for src in "$HERE"/bounds/*.vala; do
    name=$(basename "$src" .vala)
    binary="$WORK/bounds_${name}${BIN_EXT}"

    if ! "$PLANC" $TARGET_FLAGS "$src" -o "$binary" 2>"$WORK/$name.err"; then
        ko "$name" "compile failed: $(cat "$WORK/$name.err")"
        continue
    fi
    if ! check_elf "$name" "$binary"; then
        continue
    fi

    run_bin "$binary" >"$WORK/$name.stdout" 2>"$WORK/$name.runerr"
    code=$?
    if [ "$code" != "134" ]; then
        ko "$name" "exit $code, expected 134"
        continue
    fi
    # The diagnostic carries the source position after the message.
    if ! grep -q '^planc: panic: index out of bounds' "$WORK/$name.runerr"; then
        ko "$name" "missing panic diagnostic on stderr"
        continue
    fi
    ok "$name"
done

if [ -f "$HERE/valid/string_index.vala" ]; then
    nb_bin="$WORK/string_index_nobc${BIN_EXT}"
    if ! "$PLANC" $TARGET_FLAGS --no-bounds-check "$HERE/valid/string_index.vala" -o "$nb_bin" 2>"$WORK/nobc.err"; then
        ko "no_bounds_check" "compile failed: $(cat "$WORK/nobc.err")"
    elif ! check_elf "no_bounds_check" "$nb_bin"; then
        :
    elif [ "$RUN_MODE" = "native" ] && nm "$nb_bin" | grep -q '__planc_bounds_panic'; then
        ko "no_bounds_check" "__planc_bounds_panic still emitted"
    else
        run_bin "$nb_bin" >"$WORK/nobc.stdout" 2>&1
        code=$?
        expected_code=$(cat "$HERE/valid/string_index.code")
        if [ "$code" != "$expected_code" ]; then
            ko "no_bounds_check" "exit $code, expected $expected_code"
        elif ! files_equal "$WORK/nobc.stdout" "$HERE/valid/string_index.out"; then
            ko "no_bounds_check" "stdout differs"
        else
            ok "no_bounds_check"
        fi
    fi
fi

echo "== check_leaks =="
for base_name in array_int array_string string_concat template_value refcount_loop class_basic class_inheritance class_dtor_arc nullable_narrowing foreach_array switch_stmt ternary_coalesce string_slice_literals error_handling properties_and_initializers out_ref_params namespaces_and_forward_types generics_and_array interfaces delegates_and_lambdas named_ctors_defaults_args byte_arrays_and_stdlib float_double asm_body async_goroutines signals channels_and_mutex bounded_channels sync_no_async object_root compact_manual compact_nested do_while nullable_delegate swap_refs; do
    if [ "$RUN_MODE" = "windows" ]; then
        case "$base_name" in
            async_goroutines|channels_and_mutex|bounded_channels|sync_no_async|named_ctors_defaults_args)
                continue
                ;;
        esac
    fi
    src="$HERE/valid/$base_name.vala"
    bin="$WORK/leaks_${base_name}${BIN_EXT}"
    case_name="check_leaks_$base_name"
    asm_opt=""
    [ -f "$HERE/valid/$base_name.allow_asm" ] && asm_opt="--allow-asm-anywhere"

    if ! "$PLANC" $TARGET_FLAGS $asm_opt --check-leaks "$src" -o "$bin" 2>"$WORK/$case_name.err"; then
        ko "$case_name" "compile failed: $(cat "$WORK/$case_name.err")"
        continue
    fi
    if ! check_elf "$case_name" "$bin"; then
        continue
    fi

    run_bin "$bin" >"$WORK/$case_name.stdout" 2>"$WORK/$case_name.runerr"
    code=$?
    expected_code=0
    [ -f "$HERE/valid/$base_name.code" ] && expected_code=$(cat "$HERE/valid/$base_name.code")

    if [ "$code" != "$expected_code" ]; then
        ko "$case_name" "exit $code, expected $expected_code ($(cat "$WORK/$case_name.runerr"))"
        continue
    fi

    if [ -f "$HERE/valid/$base_name.out" ]; then
        if ! files_equal "$WORK/$case_name.stdout" "$HERE/valid/$base_name.out"; then
            ko "$case_name" "stdout differs from $base_name.out"
            continue
        fi
    elif [ -s "$WORK/$case_name.stdout" ]; then
        ko "$case_name" "expected no output"
        continue
    fi

    if [ -s "$WORK/$case_name.runerr" ]; then
        ko "$case_name" "unexpected stderr: $(cat "$WORK/$case_name.runerr")"
        continue
    fi

    ok "$case_name"
done

echo "== null_and_cast =="
cat >"$WORK/null_deref.vala" <<'EOF'
class Box {
    public int x;
}
int main() {
    Box? b = null;
    return b.x;
}
EOF
if ! "$PLANC" $TARGET_FLAGS "$WORK/null_deref.vala" -o "$WORK/null_deref${BIN_EXT}" 2>"$WORK/null_deref.err"; then
    ko "null_deref_panic" "compile failed: $(cat "$WORK/null_deref.err")"
elif ! check_elf "null_deref_panic" "$WORK/null_deref${BIN_EXT}"; then
    :
else
    run_bin "$WORK/null_deref${BIN_EXT}" >"$WORK/null_deref.stdout" 2>"$WORK/null_deref.runerr"
    code=$?
    if [ "$code" != "134" ]; then
        ko "null_deref_panic" "exit $code, expected 134"
    elif ! grep -q '^planc: panic: null pointer dereference' "$WORK/null_deref.runerr"; then
        ko "null_deref_panic" "missing panic diagnostic: $(cat "$WORK/null_deref.runerr")"
    else
        ok "null_deref_panic"
    fi
fi

if ! "$PLANC" $TARGET_FLAGS --no-null-check "$WORK/null_deref.vala" -o "$WORK/null_deref_nnc${BIN_EXT}" 2>"$WORK/nnc.err"; then
    ko "no_null_check" "compile failed: $(cat "$WORK/nnc.err")"
elif ! check_elf "no_null_check" "$WORK/null_deref_nnc${BIN_EXT}"; then
    :
elif [ "$RUN_MODE" = "native" ] && nm "$WORK/null_deref_nnc${BIN_EXT}" | grep -q '__planc_null_panic'; then
    ko "no_null_check" "__planc_null_panic still emitted"
else
    ok "no_null_check"
fi

if "$PLANC" $TARGET_FLAGS --strict-null "$WORK/null_deref.vala" -o "$WORK/null_deref_sn${BIN_EXT}" 2>"$WORK/sn.err"; then
    ko "strict_null_reject" "expected compile error for unguarded T?"
elif ! grep -q "cannot dereference nullable" "$WORK/sn.err"; then
    ko "strict_null_reject" "unexpected error: $(cat "$WORK/sn.err")"
else
    ok "strict_null_reject"
fi

cat >"$WORK/strict_null_ok.vala" <<'EOF'
class Box { public int x = 7; }
int main () {
    Box? b = new Box ();
    if (b != null)
        return b.x == 7 ? 0 : 1;
    return 1;
}
EOF
if ! "$PLANC" $TARGET_FLAGS --strict-null "$WORK/strict_null_ok.vala" -o "$WORK/strict_null_ok${BIN_EXT}" 2>"$WORK/sn_ok.err"; then
    ko "strict_null_narrowed" "compile failed: $(cat "$WORK/sn_ok.err")"
elif ! run_bin "$WORK/strict_null_ok${BIN_EXT}"; then
    ko "strict_null_narrowed" "non-zero exit"
else
    ok "strict_null_narrowed"
fi

cat >"$WORK/null_del_call.vala" <<'EOF'
delegate int Fn (int x);
int main () {
    Fn? f = null;
    return f (5);
}
EOF
if ! "$PLANC" $TARGET_FLAGS "$WORK/null_del_call.vala" -o "$WORK/null_del_call${BIN_EXT}" 2>"$WORK/ndc.err"; then
    ko "nullable_delegate_panic" "compile failed: $(cat "$WORK/ndc.err")"
elif ! check_elf "nullable_delegate_panic" "$WORK/null_del_call${BIN_EXT}"; then
    :
else
    run_bin "$WORK/null_del_call${BIN_EXT}" >"$WORK/ndc.stdout" 2>"$WORK/ndc.runerr"
    code=$?
    if [ "$code" != "134" ]; then
        ko "nullable_delegate_panic" "exit $code, expected 134"
    elif ! grep -q '^planc: panic: null pointer dereference$' "$WORK/ndc.runerr"; then
        ko "nullable_delegate_panic" "missing panic diagnostic: $(cat "$WORK/ndc.runerr")"
    else
        ok "nullable_delegate_panic"
    fi
fi

if "$PLANC" $TARGET_FLAGS --strict-null "$WORK/null_del_call.vala" -o "$WORK/null_del_sn${BIN_EXT}" 2>"$WORK/ndsn.err"; then
    ko "nullable_delegate_strict_null_reject" "expected compile error for unguarded Fn?"
elif ! grep -q "cannot dereference nullable" "$WORK/ndsn.err"; then
    ko "nullable_delegate_strict_null_reject" "unexpected error: $(cat "$WORK/ndsn.err")"
else
    ok "nullable_delegate_strict_null_reject"
fi

cat >"$WORK/null_del_sn_ok.vala" <<'EOF'
delegate int Fn (int x);
int main () {
    Fn? f = (x) => x + 1;
    int r1 = ((!) f) (4);
    Fn? g = null;
    int r2 = (g != null) ? g (1) : 10;
    return (r1 == 5 && r2 == 10) ? 0 : 1;
}
EOF
if ! "$PLANC" $TARGET_FLAGS --strict-null "$WORK/null_del_sn_ok.vala" -o "$WORK/null_del_sn_ok${BIN_EXT}" 2>"$WORK/ndsn_ok.err"; then
    ko "nullable_delegate_strict_null_ok" "compile failed: $(cat "$WORK/ndsn_ok.err")"
elif ! run_bin "$WORK/null_del_sn_ok${BIN_EXT}"; then
    ko "nullable_delegate_strict_null_ok" "non-zero exit"
else
    ok "nullable_delegate_strict_null_ok"
fi

cat >"$WORK/planc_extra_features.vala" <<'EOF'
delegate int Fn (int x, int y);
struct @struct {
    public int @do;
    public ulong u;
}
int main () {
    int @int = 40;
    bool @true = false;
    int @null = 2;
    var st = @struct () { @do = 7, u = ulong.MAX };
    Fn? d1 = @true ? ((a, b) => a + b) : null;
    Fn? d2 = (!@true) ? ((a, b) => a * b) : null;
    var d3 = d1 ?? ((a, b) => a - b);
    ulong ul = 18446744073709551610UL;
    ul /= 3UL;
    long lg = long.MIN;
    uint64 neg64ul = -1UL;
    var ga = new GenericArray<uint8> ();
    for (int i = 0; i < 12; i++)
        ga.add ((uint8) (i * 37 + 250));
    ga[1] += 20;
    int ga_sum = 0;
    foreach (uint8 b in ga)
        ga_sum += b;
    int64 sum = @int + @null + st.@do + ((!) d2) (3, 4) + ((!) d3) (9, 2);
    print (@"ext=$sum,$(st.u.to_string ()),$(ul.to_string ()),$(lg.to_string ()),$(neg64ul.to_string ()),$(ga.length),$(ga[1]),$ga_sum\n");
    return (sum == 68 && ga.length == 12) ? 0 : 1;
}
EOF
if ! "$PLANC" $TARGET_FLAGS "$WORK/planc_extra_features.vala" -o "$WORK/planc_extra_features${BIN_EXT}" 2>"$WORK/pef.err"; then
    ko "planc_extra_features" "compile failed: $(cat "$WORK/pef.err")"
elif ! check_elf "planc_extra_features" "$WORK/planc_extra_features${BIN_EXT}"; then
    :
elif ! run_bin "$WORK/planc_extra_features${BIN_EXT}" >"$WORK/pef.stdout" 2>&1; then
    ko "planc_extra_features" "non-zero exit"
elif ! grep -q '^ext=68,18446744073709551615,6148914691236517203,-9223372036854775808,18446744073709551615,12,51,1622$' "$WORK/pef.stdout"; then
    ko "planc_extra_features" "unexpected stdout: $(cat "$WORK/pef.stdout")"
else
    ok "planc_extra_features"
fi

cat >"$WORK/bad_cast.vala" <<'EOF'
abstract class Base {
    public abstract int kind();
}
class A : Base {
    public override int kind() { return 1; }
}
class B : Base {
    public override int kind() { return 2; }
}
int main() {
    Base x = new A();
    B b = (B) x;
    return b.kind();
}
EOF
if ! "$PLANC" $TARGET_FLAGS "$WORK/bad_cast.vala" -o "$WORK/bad_cast${BIN_EXT}" 2>"$WORK/bad_cast.err"; then
    ko "bad_cast_panic" "compile failed: $(cat "$WORK/bad_cast.err")"
elif ! check_elf "bad_cast_panic" "$WORK/bad_cast${BIN_EXT}"; then
    :
else
    run_bin "$WORK/bad_cast${BIN_EXT}" >"$WORK/bad_cast.stdout" 2>"$WORK/bad_cast.runerr"
    code=$?
    if [ "$code" != "134" ]; then
        ko "bad_cast_panic" "exit $code, expected 134"
    elif ! grep -q '^planc: panic: invalid class cast$' "$WORK/bad_cast.runerr"; then
        ko "bad_cast_panic" "missing panic diagnostic: $(cat "$WORK/bad_cast.runerr")"
    else
        ok "bad_cast_panic"
    fi
fi

echo "== compact double free =="

cat >"$WORK/compact_double_free.vala" <<'EOF'
[Compact]
class Buf {
    public int n;
    public Buf (int n) { this.n = n; }
}
int main () {
    var b = new Buf (3);
    b.free ();
    b.free ();
    return 0;
}
EOF
if ! "$PLANC" $TARGET_FLAGS "$WORK/compact_double_free.vala" -o "$WORK/compact_double_free${BIN_EXT}" 2>"$WORK/compact_double_free.err"; then
    ko "compact_double_free_panic" "compile failed: $(cat "$WORK/compact_double_free.err")"
elif ! check_elf "compact_double_free_panic" "$WORK/compact_double_free${BIN_EXT}"; then
    :
else
    run_bin "$WORK/compact_double_free${BIN_EXT}" >"$WORK/compact_double_free.stdout" 2>"$WORK/compact_double_free.runerr"
    code=$?
    if [ "$code" != "134" ]; then
        ko "compact_double_free_panic" "exit $code, expected 134"
    elif ! grep -q '^planc: panic: memory error (double free or corrupted block)$' "$WORK/compact_double_free.runerr"; then
        ko "compact_double_free_panic" "missing panic diagnostic: $(cat "$WORK/compact_double_free.runerr")"
    else
        ok "compact_double_free_panic"
    fi
fi

echo "== multifile =="

cat >"$WORK/multi_a.vala" <<'EOF'
using Models;

void describe(User u, out string summary) {
    summary = @"$(u.name):$(u.level)";
}

int main() {
    try {
        var u = new User("alice") { level = 7 };
        string s = "";
        describe(u, out s);
        print(@"$s\n");
        var bad = new User("");
        return bad.level;
    } catch (AuthError e) {
        print(@"auth:$(e.message)\n");
    }
    return 0;
}
EOF
cat >"$WORK/multi_b.vala" <<'EOF'
namespace Models {
    public errordomain AuthError {
        EMPTY_NAME
    }

    public class User {
        public string name { get; set; default = "anon"; }
        public int level { get; set; default = 1; }

        public User(string name) throws AuthError {
            if (name.length == 0) {
                throw new AuthError.EMPTY_NAME("empty user");
            }
            this.name = name;
        }
    }
}
EOF
if ! "$PLANC" $TARGET_FLAGS --check-leaks "$WORK/multi_a.vala" "$WORK/multi_b.vala" -o "$WORK/multifile_bin${BIN_EXT}" 2>"$WORK/multifile.err"; then
    ko "multifile" "compile failed: $(cat "$WORK/multifile.err")"
elif ! check_elf "multifile" "$WORK/multifile_bin${BIN_EXT}"; then
    :
else
    run_bin "$WORK/multifile_bin${BIN_EXT}" >"$WORK/multifile.stdout" 2>"$WORK/multifile.runerr"
    code=$?
    printf 'alice:7\nauth:empty user\n' >"$WORK/multifile.expected"
    if [ "$code" != "0" ]; then
        ko "multifile" "exit $code, expected 0 ($(cat "$WORK/multifile.runerr"))"
    elif ! files_equal "$WORK/multifile.stdout" "$WORK/multifile.expected"; then
        ko "multifile" "unexpected stdout: $(cat "$WORK/multifile.stdout")"
    else
        ok "multifile"
    fi
fi

echo "== stdlib_str_rt =="
cat >"$WORK/str_rt_driver.plan" <<'EOF'
int main () {
    string s = "  \t Hello, \xc3\xb1\xe2\x82\xac! \r\n "
    string st = s.strip ()
    if (!st.has_prefix ("Hello")) return 1
    if (!st.has_suffix ("!")) return 2
    if (st.has_prefix ("World")) return 3
    if (st.has_suffix ("Hello")) return 4
    if ("Hello".ascii_casecmp ("hELLo") != 0) return 5
    if ("abc".ascii_casecmp ("abd") >= 0) return 6
    if ("HelloWorld".ascii_ncasecmp ("hELLoThere", 5) != 0) return 7
    if (st.index_of ("llo", 0) != 2) return 8
    if (st.index_of ("xyz", 0) != -1) return 9
    if ("ababa".last_index_of ("ab", 0) != 2) return 10
    if (st.index_of_char ('e', 0) != 1) return 11
    if (st.last_index_of_char ('l', 0) != 3) return 12
    if (st.index_of_char (0x20ACu, 0) < 0) return 13
    if (st.last_index_of_char (0xF1u, 0) < 0) return 14
    if (!st.validate ()) return 15
    if ("\xff\xfe".validate ()) return 16
    if ("a\xc3\xb1\xe2\x82\xac".char_count () != 3) return 17
    if ("\xe2\x82\xac".get_char (0) != 0x20ACu) return 18
    if (int.parse ("  -42xyz") != -42) return 19
    if (int.parse ("+77") != 77) return 20
    return 0
}
EOF
for opt_f in "" "-O2"; do
    tag="stdlib_str_rt${opt_f}"
    if ! "$PLANC" $TARGET_FLAGS $opt_f --check-leaks "$HERE/../../stdlib/glib/str_rt.plan" "$WORK/str_rt_driver.plan" -o "$WORK/str_rt${opt_f}${BIN_EXT}" 2>"$WORK/str_rt.err"; then
        ko "$tag" "compile failed: $(cat "$WORK/str_rt.err")"
    else
        run_bin "$WORK/str_rt${opt_f}${BIN_EXT}" >"$WORK/str_rt.out" 2>"$WORK/str_rt.runerr"
        code=$?
        if [ "$code" != "0" ]; then
            ko "$tag" "exit $code, expected 0 ($(cat "$WORK/str_rt.runerr"))"
        else
            ok "$tag"
        fi
    fi
done

echo "== stdlib_float_rt_and_math =="
for opt_f in "" "-O2"; do
    tag="stdlib_float_rt${opt_f}"
    if ! "$PLANC" $TARGET_FLAGS $opt_f --check-leaks "$HERE/../../stdlib/glib/float_rt.plan" "$HERE/valid/double_format.vala" -o "$WORK/dbl_fmt${opt_f}${BIN_EXT}" 2>"$WORK/flt.err"; then
        ko "$tag" "compile failed: $(cat "$WORK/flt.err")"
    else
        run_bin "$WORK/dbl_fmt${opt_f}${BIN_EXT}" >"$WORK/flt.out" 2>"$WORK/flt.runerr"
        code=$?
        if [ "$code" != "0" ]; then
            ko "$tag" "exit $code, expected 0 ($(cat "$WORK/flt.runerr"))"
        elif ! files_equal "$WORK/flt.out" "$HERE/valid/double_format.out"; then
            ko "$tag" "unexpected stdout: $(cat "$WORK/flt.out")"
        else
            ok "$tag"
        fi
    fi
done

cat >"$WORK/math_intr_driver.plan" <<'EOF'
int main () {
    double s = Math.sqrt (9.0)
    float sf = Math.sqrtf (16.0f)
    double fl = Math.floor (3.7)
    double ce = Math.ceil (3.2)
    double tr = Math.trunc (-3.7)
    double rd = Math.round (2.6)
    if (s != 3.0) return 1
    if (sf != 4.0f) return 2
    if (fl != 3.0) return 3
    if (ce != 4.0) return 4
    if (tr != -3.0) return 5
    if (rd != 3.0) return 6
    return 0
}
EOF
for opt_f in "" "-O2"; do
    tag="math_intrinsics${opt_f}"
    if ! "$PLANC" $TARGET_FLAGS $opt_f "$WORK/math_intr_driver.plan" -o "$WORK/math_intr${opt_f}${BIN_EXT}" 2>"$WORK/mi.err"; then
        ko "$tag" "compile failed: $(cat "$WORK/mi.err")"
    else
        run_bin "$WORK/math_intr${opt_f}${BIN_EXT}" >"$WORK/mi.out" 2>"$WORK/mi.runerr"
        code=$?
        if [ "$code" != "0" ]; then
            ko "$tag" "exit $code, expected 0 ($(cat "$WORK/mi.runerr"))"
        else
            ok "$tag"
        fi
    fi
done

cat >"$WORK/spv_math.plan" <<'EOF'
void main () {
    float x = frag_coord_x ()
    float a = Math.sqrt (x)
    float b = Math.floor (a)
    float c = Math.ceil (b)
    float d = Math.trunc (c)
    float e = Math.round (d)
    float f = Math.fma (e, 2.0f, 1.0f)
    frag_color (f, 0.0f, 0.0f, 1.0f)
}
EOF
if ! "$PLANC" --target=spirv "$WORK/spv_math.plan" -o "$WORK/spv_math.spv" 2>"$WORK/spv.err"; then
    ko "spirv_math_intrinsics" "compile failed: $(cat "$WORK/spv.err")"
else
    ok "spirv_math_intrinsics"
fi

echo "== dwarf =="
if command -v readelf >/dev/null 2>&1; then
    dw_bin="$WORK/dwarf_rec"
    if ! "$PLANC" "$HERE/valid/recursion.vala" -o "$dw_bin" 2>"$WORK/dw.err"; then
        ko "dwarf_info" "compile failed: $(cat "$WORK/dw.err")"
    elif ! readelf --debug-dump=decodedline "$dw_bin" 2>/dev/null | grep -q "recursion.vala" \
         || ! readelf --debug-dump=info "$dw_bin" 2>/dev/null | grep -q "DW_TAG_subprogram"; then
        ko "dwarf_info" "missing DWARF line/subprogram entries"
    else
        ok "dwarf_info"
    fi
fi

echo "== determinism =="
# The optimizer hands functions to several workers, so anything it synthesises
# has to be named from state local to the function. A program-wide temp counter
# would make the names depend on the order the workers happened to pick the
# functions up, and then two builds of the same source would differ. The bodies
# are class methods with more than eight statements: methods never reach the
# register-allocating backend and bodies that long are not inlined, so both the
# loop-invariant hoisting and the DWARF names it creates survive into the image.
if [ "$IS_WIN" = "0" ]; then
    det_src="$WORK/det_o2.vala"
    det_a="$WORK/det_o2a.elf"
    det_b="$WORK/det_o2b.elf"
    {
        echo 'class Det {'
        echo '    int b0;'
        echo '    public Det (int b) { b0 = b; }'
        n=0
        while [ "$n" -lt 20 ]; do
            echo "    public int m$n (int n) {"
            echo '        int acc = b0;'
            echo '        for (int i = 0; i < n; i++) {'
            echo '            acc = acc + (n * 3 + i);'
            echo "            acc = acc ^ (n + $n);"
            echo '        }'
            k=0
            while [ "$k" -lt 6 ]; do
                echo "        acc = acc + n + $k;"
                k=$((k + 1))
            done
            echo '        return acc;'
            echo '    }'
            n=$((n + 1))
        done
        echo '}'
        echo 'int main () {'
        echo '    var d = new Det (7);'
        echo '    int t = 3;'
        n=0
        while [ "$n" -lt 20 ]; do
            echo "    t = t + d.m$n (t % 97);"
            n=$((n + 1))
        done
        echo '    print (@"determinism $t\n");'
        echo '    return 0;'
        echo '}'
    } >"$det_src"
    if ! "$PLANC" -O2 --target=planetos "$det_src" -o "$det_a" 2>"$WORK/det.err"; then
        ko "determinism_o2" "compile failed: $(cat "$WORK/det.err")"
    elif ! "$PLANC" -O2 --target=planetos "$det_src" -o "$det_b" 2>/dev/null; then
        ko "determinism_o2" "second compile failed"
    elif ! files_equal "$det_a" "$det_b"; then
        ko "determinism_o2" "two builds of the same source differ"
    elif ! grep -q "__licm_" "$det_a"; then
        ko "determinism_o2" "expected hoisted __licm_ temps in the symbol table"
    else
        ok "determinism_o2"
    fi
fi

if [ "$IS_WIN" = "0" ] && command -v qemu-system-x86_64 >/dev/null 2>&1; then
    echo "== freestanding_qemu =="
    ROOT=$(cd "$HERE/../.." && pwd)
    k_bin="$WORK/planet-kernel"
    u_bin="$WORK/init.elf"
    w_bin="$WORK/worker.elf"
    wc_bin="$WORK/wc.elf"
    cd_bin="$WORK/cairo_demo.elf"
    sp_bin="$WORK/frag.spv"
    sd_bin="$WORK/spv_demo.elf"
    s_bin="$WORK/shell.elf"
    k_ser="$WORK/qemu_serial.log"
    k_disk="$WORK/planet_disk.img"
    if ! "$PLANC" --target=planetos "$ROOT/user/init.plan" -o "$u_bin" 2>"$WORK/u.err"; then
        ko "freestanding_qemu" "user init compile failed: $(cat "$WORK/u.err")"
    elif ! "$PLANC" --target=planetos --image-base=0x900000 "$ROOT/stdlib/planet_sys.plan" "$ROOT/user/worker.plan" -o "$w_bin" 2>"$WORK/w.err"; then
        ko "freestanding_qemu" "user worker compile failed: $(cat "$WORK/w.err")"
    elif ! "$PLANC" --target=planetos "$ROOT/stdlib/planet_sys.plan" "$ROOT/stdlib/glib/core.plan" "$ROOT/stdlib/glib/atomic.plan" "$ROOT/stdlib/glib/memory.plan" "$ROOT/stdlib/glib/hashtable.plan" "$ROOT/stdlib/glib/keyfile.plan" "$ROOT/stdlib/glib/test_option.plan" "$ROOT/stdlib/glib/mainloop.plan" "$ROOT/stdlib/gee/base.plan" "$ROOT/stdlib/gee/lists.plan" "$ROOT/stdlib/gee/maps.plan" "$ROOT/stdlib/gee/queues.plan" "$ROOT/user/wc.plan" -o "$wc_bin" 2>"$WORK/wc.err"; then
        ko "freestanding_qemu" "user wc compile failed: $(cat "$WORK/wc.err")"
    elif ! "$PLANC" --target=planetos "$ROOT/stdlib/planet_sys.plan" "$ROOT/stdlib/planet_unsafe.plan" "$ROOT/stdlib/cairo/surface.plan" "$ROOT/stdlib/cairo/context.plan" "$ROOT/stdlib/gdk/rgba.plan" "$ROOT/stdlib/gdk/event.plan" "$ROOT/stdlib/gdk/window.plan" "$ROOT/stdlib/gdk/clipboard.plan" "$ROOT/stdlib/gdk/display.plan" "$ROOT/user/cairo_demo.plan" -o "$cd_bin" 2>"$WORK/cd.err"; then
        ko "freestanding_qemu" "user cairo_demo compile failed: $(cat "$WORK/cd.err")"
    elif ! "$PLANC" --target=spirv "$ROOT/user/frag_planet.plan" -o "$sp_bin" 2>"$WORK/sp.err"; then
        ko "freestanding_qemu" "frag_planet.vala compile failed: $(cat "$WORK/sp.err")"
    elif ! "$PLANC" --target=planetos "$ROOT/stdlib/planet_sys.plan" "$ROOT/stdlib/planet_unsafe.plan" "$ROOT/stdlib/glib/math.plan" "$ROOT/stdlib/spirv_compat.plan" "$ROOT/stdlib/cairo/surface.plan" "$ROOT/stdlib/cairo/context.plan" "$ROOT/stdlib/gdk/rgba.plan" "$ROOT/stdlib/gdk/event.plan" "$ROOT/stdlib/gdk/window.plan" "$ROOT/stdlib/gdk/clipboard.plan" "$ROOT/stdlib/gdk/display.plan" "$ROOT/user/spv_demo.plan" -o "$sd_bin" 2>"$WORK/sd.err"; then
        ko "freestanding_qemu" "user spv_demo compile failed: $(cat "$WORK/sd.err")"
    elif ! "$PLANC" --target=planetos --image-base=0xA00000 "$ROOT/stdlib/planet_sys.plan" "$ROOT/stdlib/glib/core.plan" "$ROOT/stdlib/glib/utils.plan" "$ROOT/stdlib/glib/atomic.plan" "$ROOT/stdlib/glib/memory.plan" "$ROOT/stdlib/glib/hashtable.plan" "$ROOT/stdlib/glib/keyfile.plan" "$ROOT/stdlib/glib/test_option.plan" "$ROOT/stdlib/glib/mainloop.plan" "$ROOT/stdlib/glib/regex.plan" "$ROOT/stdlib/gee/base.plan" "$ROOT/stdlib/gee/lists.plan" "$ROOT/stdlib/gee/maps.plan" "$ROOT/stdlib/gee/queues.plan" "$ROOT/user/shell.plan" -o "$s_bin" 2>"$WORK/s.err"; then
        ko "freestanding_qemu" "user shell compile failed: $(cat "$WORK/s.err")"
    else
    python3 - "$k_disk" "$u_bin" "$s_bin" "$w_bin" "$wc_bin" "$cd_bin" "$sp_bin" "$sd_bin" << 'PYEOF'
import struct, sys
elf_bytes = open(sys.argv[2], "rb").read()
sh_bytes = open(sys.argv[3], "rb").read()
wk_bytes = open(sys.argv[4], "rb").read()
wc_bytes = open(sys.argv[5], "rb").read()
cd_bytes = open(sys.argv[6], "rb").read()
sp_bytes = open(sys.argv[7], "rb").read()
sd_bytes = open(sys.argv[8], "rb").read()
elf_blocks = (len(elf_bytes) + 4095) // 4096
sh_blocks = (len(sh_bytes) + 4095) // 4096
wk_blocks = (len(wk_bytes) + 4095) // 4096
wc_blocks = (len(wc_bytes) + 4095) // 4096
cd_blocks = (len(cd_bytes) + 4095) // 4096
sp_blocks = (len(sp_bytes) + 4095) // 4096
sd_blocks = (len(sd_bytes) + 4095) // 4096
sh_start = 6 + elf_blocks
wk_start = sh_start + sh_blocks
wc_start = wk_start + wk_blocks
cd_start = wc_start + wc_blocks
sp_start = cd_start + cd_blocks
sd_start = sp_start + sp_blocks
img = bytearray(max(131072, (sd_start + sd_blocks) * 4096))
# XFS v4 superblock at block 0 (offset 0)
struct.pack_into(">II", img, 0, 0x58465342, 4096) # magic "XFSB", blocksize=4096
struct.pack_into(">Q", img, 56, 64)               # rootino = 64 (block 4, index 0)
struct.pack_into(">I", img, 84, 128)              # agblocks = 128
struct.pack_into(">H", img, 104, 256)             # inodesize = 256
img[123] = 4                                      # inopblog = 4 (16 inodes/block)
img[124] = 7                                      # agblklog = 7

# Inode 64 (root dir, shortform) at block 4 (offset 16384)
r = 4 * 4096
struct.pack_into(">HH", img, r, 0x494E, 0x41ED)   # magic "IN", mode dir
img[r + 4] = 2                                    # version 2
img[r + 5] = 1                                    # format = 1 (local/shortform)
df = r + 100
img[df + 0] = 8                                   # count = 8
img[df + 1] = 0                                   # i8count = 0
struct.pack_into(">I", img, df + 4, 64)           # parent ino = 64
ent = df + 8
for name, child in [(b"hello.txt", 65), (b"init.elf", 66), (b"shell.elf", 67), (b"worker.elf", 68), (b"wc.elf", 69), (b"cairo_demo.elf", 70), (b"frag.spv", 71), (b"spv_demo.elf", 72)]:
    img[ent] = len(name)
    struct.pack_into(">H", img, ent + 1, 0)
    img[ent + 3:ent + 3 + len(name)] = name
    struct.pack_into(">I", img, ent + 3 + len(name), child)
    ent = ent + 3 + len(name) + 4

# Inode 65 (hello.txt, extent in block 5) at block 4 + 256
f = r + 256
payload = b"xfs:hello from PlanetOS disk!\n"
struct.pack_into(">HH", img, f, 0x494E, 0x81A4)   # magic "IN", mode file
img[f + 4] = 2                                    # version 2
img[f + 5] = 2                                    # format = 2 (extents)
struct.pack_into(">Q", img, f + 56, len(payload)) # di_size
struct.pack_into(">I", img, f + 76, 1)            # di_nextents = 1
struct.pack_into(">QQ", img, f + 100, 0, (5 << 21) | 1)
img[5 * 4096:5 * 4096 + len(payload)] = payload

# Inode 66 (init.elf, extent starting at block 6) at block 4 + 512
f2 = r + 512
struct.pack_into(">HH", img, f2, 0x494E, 0x81ED)  # magic "IN", mode file+x
img[f2 + 4] = 2
img[f2 + 5] = 2
struct.pack_into(">Q", img, f2 + 56, len(elf_bytes))
struct.pack_into(">I", img, f2 + 76, 1)
struct.pack_into(">QQ", img, f2 + 100, 0, (6 << 21) | elf_blocks)
img[6 * 4096:6 * 4096 + len(elf_bytes)] = elf_bytes

# Inode 67 (shell.elf, extent starting at sh_start) at block 4 + 768
f3 = r + 768
struct.pack_into(">HH", img, f3, 0x494E, 0x81ED)
img[f3 + 4] = 2
img[f3 + 5] = 2
struct.pack_into(">Q", img, f3 + 56, len(sh_bytes))
struct.pack_into(">I", img, f3 + 76, 1)
struct.pack_into(">QQ", img, f3 + 100, 0, (sh_start << 21) | sh_blocks)
img[sh_start * 4096:sh_start * 4096 + len(sh_bytes)] = sh_bytes

# Inode 68 (worker.elf, extent starting at wk_start) at block 4 + 1024
f4 = r + 1024
struct.pack_into(">HH", img, f4, 0x494E, 0x81ED)
img[f4 + 4] = 2
img[f4 + 5] = 2
struct.pack_into(">Q", img, f4 + 56, len(wk_bytes))
struct.pack_into(">I", img, f4 + 76, 1)
struct.pack_into(">QQ", img, f4 + 100, 0, (wk_start << 21) | wk_blocks)
img[wk_start * 4096:wk_start * 4096 + len(wk_bytes)] = wk_bytes

# Inode 69 (wc.elf, extent starting at wc_start) at block 4 + 1280
f5 = r + 1280
struct.pack_into(">HH", img, f5, 0x494E, 0x81ED)
img[f5 + 4] = 2
img[f5 + 5] = 2
struct.pack_into(">Q", img, f5 + 56, len(wc_bytes))
struct.pack_into(">I", img, f5 + 76, 1)
struct.pack_into(">QQ", img, f5 + 100, 0, (wc_start << 21) | wc_blocks)
img[wc_start * 4096:wc_start * 4096 + len(wc_bytes)] = wc_bytes

# Inode 70 (cairo_demo.elf, extent starting at cd_start) at block 4 + 1536
f6 = r + 1536
struct.pack_into(">HH", img, f6, 0x494E, 0x81ED)
img[f6 + 4] = 2
img[f6 + 5] = 2
struct.pack_into(">Q", img, f6 + 56, len(cd_bytes))
struct.pack_into(">I", img, f6 + 76, 1)
struct.pack_into(">QQ", img, f6 + 100, 0, (cd_start << 21) | cd_blocks)
img[cd_start * 4096:cd_start * 4096 + len(cd_bytes)] = cd_bytes

# Inode 71 (frag.spv) at block 4 + 1792
f7 = r + 1792
struct.pack_into(">HH", img, f7, 0x494E, 0x81A4)
img[f7 + 4] = 2; img[f7 + 5] = 2
struct.pack_into(">Q", img, f7 + 56, len(sp_bytes))
struct.pack_into(">I", img, f7 + 76, 1)
struct.pack_into(">QQ", img, f7 + 100, 0, (sp_start << 21) | sp_blocks)
img[sp_start * 4096:sp_start * 4096 + len(sp_bytes)] = sp_bytes

# Inode 72 (spv_demo.elf) at block 4 + 2048
f8 = r + 2048
struct.pack_into(">HH", img, f8, 0x494E, 0x81ED)
img[f8 + 4] = 2; img[f8 + 5] = 2
struct.pack_into(">Q", img, f8 + 56, len(sd_bytes))
struct.pack_into(">I", img, f8 + 76, 1)
struct.pack_into(">QQ", img, f8 + 100, 0, (sd_start << 21) | sd_blocks)
img[sd_start * 4096:sd_start * 4096 + len(sd_bytes)] = sd_bytes

open(sys.argv[1], "wb").write(img)
PYEOF
    if ! "$PLANC" --freestanding "$ROOT/planetrt/boot_mb2.plan" "$ROOT/planetrt/serial.plan" "$ROOT/kernel/layout.plan" "$ROOT/kernel/klog.plan" "$ROOT/kernel/cpu.plan" "$ROOT/kernel/vga.plan" "$ROOT/kernel/fb.plan" "$ROOT/kernel/pmm.plan" "$ROOT/kernel/vmm.plan" "$ROOT/kernel/acpi.plan" "$ROOT/kernel/memmap.plan" "$ROOT/kernel/dmap.plan" "$ROOT/kernel/fbcon.plan" "$ROOT/kernel/console_font.plan" "$ROOT/kernel/virtio_gpu.plan" "$ROOT/kernel/virtio_blk.plan" "$ROOT/kernel/virtio_net.plan" "$ROOT/kernel/env.plan" "$ROOT/kernel/ramfs.plan" "$ROOT/kernel/keyboard.plan" "$ROOT/kernel/rtc.plan" "$ROOT/kernel/mouse.plan" "$ROOT/kernel/ata.plan" "$ROOT/kernel/xfs.plan" "$ROOT/kernel/vfs.plan" "$ROOT/kernel/syscall.plan" "$ROOT/kernel/elf_loader.plan" "$ROOT/kernel/sched.plan" "$ROOT/kernel/main.plan" -o "$k_bin" 2>"$WORK/k.err"; then
        ko "freestanding_qemu" "compile failed: $(cat "$WORK/k.err")"
    else
        printf '\nhelp\nls\ncat hello.txt\nwrite nota.txt hola ?? ???\ncat nota.txt\nFOO=planet; echo "var=$FOO" > r.txt; cat < r.txt\ntrue && echo ok-and\nfalse || echo ok-or\nls | cat\nexec wc.elf hello.txt\nexec cairo_demo.elf --once\nexec spv_demo.elf --once\nexec worker.elf &\nps\nexec init.elf\nwait 1\nticks\nexit\n' | timeout 6 qemu-system-x86_64 -cpu max -kernel "$k_bin" -drive file="$k_disk",format=raw,if=ide -display none -serial stdio -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 >"$k_ser" 2>/dev/null
        qcode=$?
        if [ "$qcode" != "1" ]; then
            ko "freestanding_qemu" "qemu exit $qcode, expected 1"
        elif ! grep -q "PlanetOS v0.1 booted in x86-64 Long Mode" "$k_ser" || ! grep -q "PlanetOS Shell v0.2" "$k_ser" || ! grep -q "PlanetOS dash" "$k_ser" || ! grep -q "shell.elf" "$k_ser" || ! grep -q "hola ?? ???" "$k_ser" || ! grep -q "var=planet" "$k_ser" || ! grep -q "ok-and" "$k_ser" || ! grep -q "ok-or" "$k_ser" || ! grep -q "hello.txt: lines=1 words=4 bytes=30 chars=30 \[has PlanetOS\]" "$k_ser" || ! grep -q "cairo_demo: done" "$k_ser" || ! grep -q "spv_demo: frag.spv" "$k_ser" || ! grep -q "rgb=(56,150,239)" "$k_ser" || ! grep -q "spawn: tid=1" "$k_ser" || ! grep -q "worker: completed after" "$k_ser" || ! grep -q "wait: tid=1 exit=7" "$k_ser" || ! grep -q "user/init.elf: hello from --target=planetos!" "$k_ser" || ! grep -q "user/init.elf: Counter.next() = 42" "$k_ser" || ! grep -q "user/init.elf: utf8 'ñandú' chars=5 valid=1" "$k_ser" || ! grep -q "exec: exit=0" "$k_ser" || ! grep -q "ticks: " "$k_ser"; then
            ko "freestanding_qemu" "unexpected serial: $(cat "$k_ser")"
        else
            ok "freestanding_qemu"
        fi
    fi
    fi

    echo "== planetos_planc_qemu =="
    p_elf="$WORK/planc.elf"
    p_disk="$WORK/planet_planc_disk.img"
    p_ser="$WORK/qemu_planc_serial.log"
    if ! "$PLANC" --target=planetos --image-base=0xC00000 "$ROOT/stdlib/planet_sys.plan" "$ROOT/planc/src/buffer.plan" "$ROOT/planc/src/host_planetos.plan" "$ROOT/planc/src/ast.plan" "$ROOT/planc/src/diag.plan" "$ROOT/planc/src/preproc.plan" "$ROOT/planc/src/lexer.plan" "$ROOT/planc/src/parser.plan" "$ROOT/planc/src/asm.plan" "$ROOT/planc/src/emitter.plan" "$ROOT/planc/src/elf.plan" "$ROOT/planc/src/dwarf.plan" "$ROOT/planc/src/spirv.plan" "$ROOT/planc/src/opt.plan" "$ROOT/planc/src/pe.plan" "$ROOT/planc/src/elem_layout.plan" "$ROOT/planc/src/effects.plan" "$ROOT/planc/src/puzzle_ra.plan" "$ROOT/planc/src/codegen.plan" "$ROOT/planc/src/main.plan" -o "$p_elf" 2>"$WORK/p_elf.err"; then
        ko "planetos_planc_qemu" "planc.elf compile failed: $(cat "$WORK/p_elf.err")"
    else
    python3 - "$p_disk" "$s_bin" "$p_elf" "$HERE/valid/utf8.vala" "$HERE/valid/class_basic.vala" << 'PYEOF'
import struct, sys
sh_bytes = open(sys.argv[2], "rb").read()
pl_bytes = open(sys.argv[3], "rb").read()
t1_bytes = open(sys.argv[4], "rb").read()
t2_bytes = open(sys.argv[5], "rb").read()

def blk(b): return (len(b) + 4095) // 4096
b_hello = 5
b_shell = 6
b_planc = b_shell + blk(sh_bytes)
b_t1 = b_planc + blk(pl_bytes)
b_t2 = b_t1 + blk(t1_bytes)
# Leave room for the outputs the guest compiles and writes back (planc.elf
# keeps growing, and a short write fails the case).
need_blocks = max(2048, (b_t2 + blk(t2_bytes)) * 2)
# agblklog (bytes 124) must cover the whole allocation group, so round the
# image up to a power of two instead of letting blocks past 2^agblklog vanish.
agblklog = 10
while (1 << agblklog) < need_blocks:
    agblklog += 1
total_blocks = 1 << agblklog
img = bytearray(total_blocks * 4096)

struct.pack_into(">II", img, 0, 0x58465342, 4096)
struct.pack_into(">Q", img, 56, 64)
struct.pack_into(">I", img, 84, total_blocks)
struct.pack_into(">H", img, 104, 256)
img[123] = 4; img[124] = agblklog

r = 4 * 4096
struct.pack_into(">HH", img, r, 0x494E, 0x41ED)
img[r + 4] = 2; img[r + 5] = 1
df = r + 100
entries = [
    (b"hello.txt", 65, b"xfs:hello\n", b_hello, 0x81A4),
    (b"shell.elf", 66, sh_bytes, b_shell, 0x81ED),
    (b"planc.elf", 67, pl_bytes, b_planc, 0x81ED),
    (b"utf8.vala", 68, t1_bytes, b_t1, 0x81A4),
    (b"class_basic.vala", 69, t2_bytes, b_t2, 0x81A4),
]
img[df + 0] = len(entries); img[df + 1] = 0
struct.pack_into(">I", img, df + 4, 64)
ent = df + 8
for name, child, data, sblk, mode in entries:
    img[ent] = len(name); struct.pack_into(">H", img, ent + 1, 0)
    img[ent + 3:ent + 3 + len(name)] = name
    struct.pack_into(">I", img, ent + 3 + len(name), child)
    ent = ent + 3 + len(name) + 4
    fi = r + (child - 64) * 256
    struct.pack_into(">HH", img, fi, 0x494E, mode)
    img[fi + 4] = 2; img[fi + 5] = 2
    struct.pack_into(">Q", img, fi + 56, len(data))
    struct.pack_into(">I", img, fi + 76, 1)
    bc = blk(data)
    struct.pack_into(">QQ", img, fi + 100, 0, (sblk << 21) | bc)
    img[sblk * 4096:sblk * 4096 + len(data)] = data

open(sys.argv[1], "wb").write(img)
PYEOF
    printf '\nexec planc.elf --nostdlib --target=planetos utf8.vala -o utf8.elf\nexec utf8.elf\nexec planc.elf --nostdlib --target=planetos class_basic.vala -o cls.elf\nexec cls.elf\nexit 0\n' | timeout 15 qemu-system-x86_64 -cpu max -kernel "$k_bin" -drive file="$p_disk",format=raw,if=ide -display none -serial stdio -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 >"$p_ser" 2>/dev/null
    qcode=$?
    if [ "$qcode" != "1" ]; then
        ko "planetos_planc_qemu" "qemu exit $qcode, expected 1 ($(tail -n 10 "$p_ser"))"
    elif ! grep -q "chars=5 valid=1" "$p_ser" || ! grep -q "cp0=0xF1 cp1=0x20AC cp2=0x1F680" "$p_ser" || ! grep -q "exec: exit=0" "$p_ser"; then
        ko "planetos_planc_qemu" "unexpected serial: $(cat "$p_ser")"
    else
        ok "planetos_planc_qemu"
    fi
    fi

    echo "== spirv =="
    cat >"$WORK/frag_planet.vala" <<'EOF'
void main () {
    float r = 0.22;
    float g = 0.74;
    float b = 0.97;
    float a = 1.0;
    frag_color (r * 1.0, g + 0.0, b, a);
}
EOF
    cat >"$WORK/bad_shader.vala" <<'EOF'
void main () {
    print ("nope\n");
}
EOF
    if ! "$PLANC" --target=spirv "$WORK/frag_planet.vala" -o "$WORK/frag1.spv" 2>"$WORK/spv.err"; then
        ko "spirv_shader" "compile failed: $(cat "$WORK/spv.err")"
    elif ! "$PLANC" --target=spirv "$WORK/frag_planet.vala" -o "$WORK/frag2.spv" 2>/dev/null; then
        ko "spirv_shader" "second compile failed"
    elif ! files_equal "$WORK/frag1.spv" "$WORK/frag2.spv"; then
        ko "spirv_shader" "non-deterministic .spv output"
    elif ! "$PYTHON_BIN" - "$WORK/frag1.spv" <<'PYEOF'
import struct, sys
b = open(sys.argv[1], "rb").read()
assert len(b) >= 20 and len(b) % 4 == 0
words = struct.unpack("<" + "I" * (len(b) // 4), b)
assert words[0] == 0x07230203, f"bad magic {hex(words[0])}"
assert words[1] == 0x00010000, f"bad version {hex(words[1])}"
assert words[3] > 5
PYEOF
    then
        ko "spirv_shader" "invalid SPIR-V header"
    elif "$PLANC" --target=spirv "$WORK/bad_shader.vala" -o "$WORK/bad.spv" 2>/dev/null; then
        ko "spirv_shader" "expected GX-04 rejection of print() in shader"
    else
        ok "spirv_shader"
    fi
fi

echo
echo "== --trace-alloc =="
if ! "$PLANC" $TARGET_FLAGS --trace-alloc=1024 "$HERE/trace_alloc.vala" -o "$WORK/trace_alloc_bin${BIN_EXT}" 2>"$WORK/trace_alloc.err"; then
    ko "trace_alloc" "compile failed: $(cat "$WORK/trace_alloc.err")"
elif ! run_bin "$WORK/trace_alloc_bin${BIN_EXT}" >"$WORK/trace_alloc.stdout" 2>&1; then
    ko "trace_alloc" "non-zero exit"
elif ! files_equal "$WORK/trace_alloc.stdout" "$HERE/trace_alloc.out"; then
    ko "trace_alloc" "stdout differs from trace_alloc.out"
else
    ok "trace_alloc"
fi

echo
echo "== -O1 optimization =="
if ! "$PLANC" $TARGET_FLAGS -O1 "$HERE/valid/opt_o1.vala" -o "$WORK/opt_o1_bin${BIN_EXT}" 2>"$WORK/opt_o1.err"; then
    ko "opt_o1_flag" "compile failed: $(cat "$WORK/opt_o1.err")"
elif ! run_bin "$WORK/opt_o1_bin${BIN_EXT}" >"$WORK/opt_o1.stdout" 2>&1; then
    ko "opt_o1_flag" "non-zero exit"
elif ! files_equal "$WORK/opt_o1.stdout" "$HERE/valid/opt_o1.out"; then
    ko "opt_o1_flag" "stdout differs from opt_o1.out"
else
    ok "opt_o1_flag"
fi

if ! "$PLANC" $TARGET_FLAGS -O2 "$HERE/valid/opt_o2.vala" -o "$WORK/opt_o2_bin${BIN_EXT}" 2>"$WORK/opt_o2.err"; then
    ko "opt_o2_flag" "compile failed: $(cat "$WORK/opt_o2.err")"
elif ! run_bin "$WORK/opt_o2_bin${BIN_EXT}" >"$WORK/opt_o2.stdout" 2>&1; then
    ko "opt_o2_flag" "non-zero exit"
elif ! files_equal "$WORK/opt_o2.stdout" "$HERE/valid/opt_o2.out"; then
    ko "opt_o2_flag" "stdout differs from opt_o2.out"
else
    ok "opt_o2_flag"
fi

# Folding, inlining and dead-loop deletion must not make the unused-variable
# check fire on a local the source reads. Only the one unused local in the
# fixture may be reported.
if ! "$PLANC" $TARGET_FLAGS -O2 "$HERE/valid/unused_after_opt.vala" -o "$WORK/unused_opt_bin${BIN_EXT}" 2>"$WORK/unused_opt.err"; then
    ko "unused_after_opt" "compile failed: $(cat "$WORK/unused_opt.err")"
elif [ "$(grep -c 'unused variable' "$WORK/unused_opt.err")" != "1" ]; then
    ko "unused_after_opt" "expected one unused-variable warning, got: $(cat "$WORK/unused_opt.err")"
elif ! grep -q "unused variable 'z'" "$WORK/unused_opt.err"; then
    ko "unused_after_opt" "the genuinely unused local 'z' was not reported: $(cat "$WORK/unused_opt.err")"
elif ! run_bin "$WORK/unused_opt_bin${BIN_EXT}" >"$WORK/unused_opt.stdout" 2>&1; then
    ko "unused_after_opt" "non-zero exit"
elif ! files_equal "$WORK/unused_opt.stdout" "$HERE/valid/unused_after_opt.out"; then
    ko "unused_after_opt" "stdout differs from unused_after_opt.out"
else
    ok "unused_after_opt"
fi

for lv in 1 2; do
    if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/unsigned_ints.vala" -o "$WORK/uint_o${lv}${BIN_EXT}" 2>"$WORK/uint_o$lv.err"; then
        ko "unsigned_ints_o$lv" "compile failed: $(cat "$WORK/uint_o$lv.err")"
    elif ! run_bin "$WORK/uint_o${lv}${BIN_EXT}" >"$WORK/uint_o$lv.stdout" 2>&1; then
        ko "unsigned_ints_o$lv" "non-zero exit"
    elif ! files_equal "$WORK/uint_o$lv.stdout" "$HERE/valid/unsigned_ints.out"; then
        ko "unsigned_ints_o$lv" "stdout differs"
    else
        ok "unsigned_ints_o$lv"
    fi
done

# Constant division/modulo is strength-reduced to shifts: the values must match
# the idiv path at every level, including the register-allocated one.
for lv in 1 2; do
    if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/divmod_constants.vala" -o "$WORK/divmod_o${lv}${BIN_EXT}" 2>"$WORK/divmod_o$lv.err"; then
        ko "divmod_constants_o$lv" "compile failed: $(cat "$WORK/divmod_o$lv.err")"
    elif ! run_bin "$WORK/divmod_o${lv}${BIN_EXT}" >"$WORK/divmod_o$lv.stdout" 2>&1; then
        ko "divmod_constants_o$lv" "non-zero exit"
    elif ! files_equal "$WORK/divmod_o$lv.stdout" "$HERE/valid/divmod_constants.out"; then
        ko "divmod_constants_o$lv" "stdout differs"
    else
        ok "divmod_constants_o$lv"
    fi
done

# Array ownership must be the same at every level: a returned array and a local
# that aliases another array both used to be released by the -O2 backend while
# the caller (or the other name) still used them.
for name in array_return array_alias_local; do
    for lv in 1 2; do
        if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/$name.vala" -o "$WORK/${name}_o${lv}${BIN_EXT}" 2>"$WORK/${name}_o$lv.err"; then
            ko "${name}_o$lv" "compile failed: $(cat "$WORK/${name}_o$lv.err")"
        elif ! run_bin "$WORK/${name}_o${lv}${BIN_EXT}" >"$WORK/${name}_o$lv.stdout" 2>&1; then
            ko "${name}_o$lv" "non-zero exit"
        elif ! files_equal "$WORK/${name}_o$lv.stdout" "$HERE/valid/$name.out"; then
            ko "${name}_o$lv" "stdout differs"
        else
            ok "${name}_o$lv"
        fi
    done
done

# Packed element widths (1 and 2 bytes) and loop bounds checks must agree with
# the -O0 output at every level, including the register-allocated backend.
for name in packed_arrays bce_loops resize_in_loop inline_cast_params; do
    for lv in 1 2; do
        if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/$name.vala" -o "$WORK/${name}_o${lv}${BIN_EXT}" 2>"$WORK/${name}_o$lv.err"; then
            ko "${name}_o$lv" "compile failed: $(cat "$WORK/${name}_o$lv.err")"
        elif ! run_bin "$WORK/${name}_o${lv}${BIN_EXT}" >"$WORK/${name}_o$lv.stdout" 2>&1; then
            ko "${name}_o$lv" "non-zero exit"
        elif ! files_equal "$WORK/${name}_o$lv.stdout" "$HERE/valid/$name.out"; then
            ko "${name}_o$lv" "stdout differs"
        else
            ok "${name}_o$lv"
        fi
    done
done

# A long operator chain must not exhaust the compiler stack either.
if ! "$PLANC" $TARGET_FLAGS -O2 "$HERE/valid/deep_expr_chain.vala" -o "$WORK/deep_o2${BIN_EXT}" 2>"$WORK/deep_o2.err"; then
    ko "deep_expr_chain_o2" "compile failed: $(cat "$WORK/deep_o2.err")"
elif ! run_bin "$WORK/deep_o2${BIN_EXT}" >"$WORK/deep_o2.stdout" 2>&1; then
    ko "deep_expr_chain_o2" "non-zero exit"
else
    ok "deep_expr_chain_o2"
fi

# Condition-code selection dispatches on op[0]: every comparison must keep its
# meaning for signed and unsigned operands, as a value and as a branch.
for lv in 1 2; do
    if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/comparison_operators.vala" -o "$WORK/cmpops_o${lv}${BIN_EXT}" 2>"$WORK/cmpops_o$lv.err"; then
        ko "comparison_operators_o$lv" "compile failed: $(cat "$WORK/cmpops_o$lv.err")"
    elif ! run_bin "$WORK/cmpops_o${lv}${BIN_EXT}" >"$WORK/cmpops_o$lv.stdout" 2>&1; then
        ko "comparison_operators_o$lv" "non-zero exit"
    elif ! files_equal "$WORK/cmpops_o$lv.stdout" "$HERE/valid/comparison_operators.out"; then
        ko "comparison_operators_o$lv" "stdout differs"
    else
        ok "comparison_operators_o$lv"
    fi
done

# Reciprocal division has to survive register pressure: the multiplier vreg can
# land in rax, which `mul` clobbers.
for lv in 1 2; do
    if ! "$PLANC" $TARGET_FLAGS "-O$lv" "$HERE/valid/divmod_regpressure.vala" -o "$WORK/regp_o${lv}${BIN_EXT}" 2>"$WORK/regp_o$lv.err"; then
        ko "divmod_regpressure_o$lv" "compile failed: $(cat "$WORK/regp_o$lv.err")"
    elif ! run_bin "$WORK/regp_o${lv}${BIN_EXT}" >"$WORK/regp_o$lv.stdout" 2>&1; then
        ko "divmod_regpressure_o$lv" "non-zero exit"
    elif ! files_equal "$WORK/regp_o$lv.stdout" "$HERE/valid/divmod_regpressure.out"; then
        ko "divmod_regpressure_o$lv" "stdout differs"
    else
        ok "divmod_regpressure_o$lv"
    fi
done

echo
echo "SUMMARY: $((PASS + FAIL)) cases, $PASS pass, $FAIL fail"
[ "$FAIL" -eq 0 ]
