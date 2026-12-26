#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# PLANC and PLANETOS_OUT let a launcher pick which compiler builds the image and
# where the artifacts go; run-qemu-self.sh uses both to build with a planc that
# planc produced without a second copy of the build below.
PLANC_FROM_ENV=0
if [ -n "${PLANC:-}" ]; then
    PLANC_FROM_ENV=1
fi
PLANC="${PLANC:-$ROOT/planc/build/planc}"
# valac names the stage-0 binary planc.exe when built on Windows/MSYS2.
if [ ! -x "$PLANC" ] && [ -x "$PLANC.exe" ]; then
    PLANC="$PLANC.exe"
fi
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"
mkdir -p "$OUT"

BUILD_ONLY=0
NO_BUILD=0
DISPLAY_MODE="window"
WINDOW_BACKEND="gtk"
# virtio-gpu with virgl by default; blob=on exposes RESOURCE_BLOB so the
# Phase 3 context/blob path can be probed (guest blobs need no hostmem).
# --vga falls back to the plain VGA path, --virtio keeps virtio-gpu without GL
# and --venus (or the old --virtio-gl) asks for the venus/hostmem setup that
# needs a render-server virglrenderer.
GPU_MODE="gl"
USE_KVM="auto"
SMP_CPUS="4"
STORAGE_MODE="ide"
USB_MODE="1"
NET_MODE="virtio"
ADD_FILES=()
RUN_CMD=""
RUN_SECONDS=60
AUDIO_MODE="0"
for arg in "$@"; do
    case "$arg" in
        --build-only) BUILD_ONLY=1 ;;
        --no-build)   NO_BUILD=1 ;;
        --rebuild)    FORCE_REBUILD=1 ;;
        --headless)   DISPLAY_MODE="none" ;;
        --display)    DISPLAY_MODE="gtk" ;;
        --vga)        GPU_MODE="std" ;;
        --virtio)     GPU_MODE="virtio" ;;
        --venus)      GPU_MODE="venus" ;;
        --virtio-gl)  GPU_MODE="venus" ;;
        --sdl)        WINDOW_BACKEND="sdl" ;;
        --kvm)        USE_KVM="1" ;;
        --tcg)        USE_KVM="0" ;;
        --smp=*)      SMP_CPUS="${arg#--smp=}" ;;
        --storage=*)  STORAGE_MODE="${arg#--storage=}" ;;
        --usb)        USB_MODE="1" ;;
        --audio)      AUDIO_MODE="1" ;;
        --net=*)      NET_MODE="${arg#--net=}" ;;
        # --add=FILE puts an extra file in the image (a port's binary and its
        # data files) and --run=CMD types that command at the shell prompt.
        --add=*)      ADD_FILES+=("${arg#--add=}") ;;
        --run=*)      RUN_CMD="${arg#--run=}" ;;
        --run-seconds=*) RUN_SECONDS="${arg#--run-seconds=}" ;;
    esac
done

if [ "$NO_BUILD" = "1" ] && [ "${#ADD_FILES[@]}" -gt 0 ]; then
    echo "run-qemu: --add needs the image rebuilt; drop --no-build" >&2
    exit 1
fi

if [ "$NO_BUILD" = "0" ]; then
if [ ! -x "$PLANC" ]; then
    if [ "$PLANC_FROM_ENV" = "1" ]; then
        echo "run-qemu: PLANC=$PLANC is not executable" >&2
        exit 1
    fi
    "$ROOT/planc/build.sh"
    if [ ! -x "$PLANC" ] && [ -x "$PLANC.exe" ]; then
        PLANC="$PLANC.exe"
    fi
fi

echo "Compiler: $PLANC"

echo "Building PlanetOS kernel and userland..."
source "$ROOT/tools/inc_build.sh"
OPT="${PLANC_OPT:--O2}"
JOBS="${PLANC_JOBS:-$(nproc 2>/dev/null || echo 4)}"
wave_pids=()
run_job() {
    "$@" &
    wave_pids+=($!)
    if [ "${#wave_pids[@]}" -ge "$JOBS" ]; then
        wait "${wave_pids[0]}"
        wave_pids=("${wave_pids[@]:1}")
    fi
}
wait_wave() {
    local p
    for p in ${wave_pids+"${wave_pids[@]}"}; do
        wait "$p"
    done
    wave_pids=()
}

GLIB_SRCS=("$ROOT/stdlib/glib/core.plan" "$ROOT/stdlib/glib/filestream.plan" "$ROOT/stdlib/glib/utils.plan" "$ROOT/stdlib/glib/test_option.plan" "$ROOT/stdlib/glib/math.plan" "$ROOT/stdlib/glib/process.plan" "$ROOT/stdlib/glib/keyfile.plan" "$ROOT/stdlib/glib/mainloop.plan" "$ROOT/stdlib/glib/regex.plan" "$ROOT/stdlib/glib/variant.plan" "$ROOT/stdlib/glib/time.plan" "$ROOT/stdlib/glib/thread.plan" "$ROOT/stdlib/glib/uuid.plan" "$ROOT/stdlib/glib/bit.plan" "$ROOT/stdlib/glib/memory.plan" "$ROOT/stdlib/glib/slice.plan" "$ROOT/stdlib/glib/atomic.plan" "$ROOT/stdlib/glib/bytes.plan" "$ROOT/stdlib/glib/codec.plan" "$ROOT/stdlib/glib/hashtable.plan" "$ROOT/stdlib/glib/queue.plan" "$ROOT/stdlib/glib/uri.plan" "$ROOT/stdlib/glib/bookmark.plan" "$ROOT/stdlib/glib/arena.plan" "$ROOT/stdlib/glib/simd.plan" "$ROOT/stdlib/glib/str_rt.plan" "$ROOT/stdlib/glib/float_rt.plan" "$ROOT/stdlib/glib/bigint.plan")
GEE_SRCS=("$ROOT/stdlib/gee/base.plan" "$ROOT/stdlib/gee/lists.plan" "$ROOT/stdlib/gee/maps.plan" "$ROOT/stdlib/gee/queues.plan" "$ROOT/stdlib/gee/trees.plan")
GIO_SRCS=("$ROOT/stdlib/gio/types.plan" "$ROOT/stdlib/gio/streams.plan" "$ROOT/stdlib/gio/converter.plan" "$ROOT/stdlib/gio/file.plan" "$ROOT/stdlib/gio/models.plan" "$ROOT/stdlib/gio/planet.plan" "$ROOT/stdlib/gio/stack.plan" "$ROOT/stdlib/gio/net.plan" "$ROOT/stdlib/gio/tls.plan" "$ROOT/stdlib/gio/dns.plan" "$ROOT/stdlib/gio/subprocess.plan")
CAIRO_SRCS=("$ROOT/stdlib/cairo/surface.plan" "$ROOT/stdlib/cairo/context.plan")
GDK_SRCS=("$ROOT/tools/c2plan_rt.plan" "$ROOT/stdlib/gdk/rgba.plan" "$ROOT/stdlib/gdk/event.plan" "$ROOT/stdlib/gdk/window.plan" "$ROOT/stdlib/gdk/clipboard.plan" "$ROOT/stdlib/gdk/display.plan" "$ROOT/stdlib/gdk/svg.plan" "$ROOT/stdlib/gdk/webp_vp8.plan" "$ROOT/stdlib/gdk/webp.plan" "$ROOT/stdlib/gdk/stb_image.plan")
GSK_SRCS=("$ROOT/stdlib/gsk/path.plan" "$ROOT/stdlib/gsk/types.plan" "$ROOT/stdlib/gsk/nodes.plan" "$ROOT/stdlib/gsk/renderer.plan")
GTK_SRCS=("$ROOT/stdlib/gtk/style.plan" "$ROOT/stdlib/gtk/text.plan" "$ROOT/stdlib/gtk/widget.plan" "$ROOT/stdlib/gtk/widgets.plan" "$ROOT/stdlib/gtk/container.plan" "$ROOT/stdlib/gtk/scrolled.plan" "$ROOT/stdlib/gtk/listview.plan" "$ROOT/stdlib/gtk/image.plan" "$ROOT/stdlib/gtk/layout.plan" "$ROOT/stdlib/gtk/textview.plan" "$ROOT/stdlib/gtk/popup.plan" "$ROOT/stdlib/gtk/window.plan")
SOUP_SRCS=("$ROOT/stdlib/soup/status.plan" "$ROOT/stdlib/soup/headers.plan" "$ROOT/stdlib/soup/http1.plan" "$ROOT/stdlib/soup/h2.plan" "$ROOT/stdlib/soup/session.plan")
GST_SRCS=("$ROOT/stdlib/gst/core.plan" "$ROOT/stdlib/gst/audio.plan" "$ROOT/stdlib/gst/dr_mp3.plan" "$ROOT/stdlib/gst/mp3dec.plan")
PJS_SRCS=("$ROOT/ports/pjs/value.plan" "$ROOT/ports/pjs/atom.plan" "$ROOT/ports/pjs/object.plan" "$ROOT/ports/pjs/lexer.plan" "$ROOT/ports/pjs/bytecode.plan" "$ROOT/ports/pjs/vm.plan" "$ROOT/ports/pjs/compiler.plan" "$ROOT/ports/pjs/builtins.plan" "$ROOT/ports/pjs/intl.plan" "$ROOT/ports/pjs/es2026.plan" "$ROOT/ports/pjs/web_api.plan" "$ROOT/ports/pjs/node_ext.plan" "$ROOT/ports/pjs/engine.plan")
PWEB_SRCS=("$ROOT/ports/pweb/dom.plan" "$ROOT/ports/pweb/css.plan" "$ROOT/ports/pweb/layout.plan" "$ROOT/ports/pweb/paint.plan" "$ROOT/ports/pweb/web_view.plan")
COMPOSITOR_SRCS=("$ROOT/stdlib/ecma48.plan" "$ROOT/user/compositor/apps.plan" "$ROOT/user/compositor/win.plan" "$ROOT/user/compositor/wm.plan" "$ROOT/user/compositor/main.plan")

LIBDIR="$OUT/library"
mkdir -p "$LIBDIR"/{glib,gee,gio,cairo,gdk,pango,spirv,venus,gsk,gtk,gobject,gmodule,unsafe}
LIB_FLAGS="--library-dir=$LIBDIR"

make_sdk_cached() {
    local out="$OUT/c2plan_sdk.plan"
    local sig="make_sdk:$ROOT/tools/make_sdk.py"
    if is_target_stale "$out" "$sig" "$ROOT/tools/make_sdk.py" "$ROOT"/stdlib/*.plan "$ROOT"/stdlib/*/*.plan; then
        python3 "$ROOT/tools/make_sdk.py" "$out" || return $?
        printf '%s' "$sig" > "$out.stamp"
    fi
}

# Wave 1: glib root (always starts at 0x1800000)
planc_cached "$PLANC" $OPT --target=planetos --nostdlib --format=dlib --image-base=0x1800000 "$ROOT/stdlib/planet_sys.plan" "${GLIB_SRCS[@]}" -o "$LIBDIR/glib/glib.dlib"

build_dlib_waves() {
eval "$(python3 "$ROOT/tools/dlib_layout.py" plan "$LIBDIR" --shell)"

# Wave 2: base libs + freestanding/glib-only binaries
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_unsafe" "$ROOT/stdlib/planet_unsafe.plan" -o "$LIBDIR/unsafe/unsafe.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_gee" "${GEE_SRCS[@]}" -o "$LIBDIR/gee/gee.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_cairo" "${CAIRO_SRCS[@]}" -o "$LIBDIR/cairo/cairo.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_spirv" "$ROOT/stdlib/spirv_compat.plan" -o "$LIBDIR/spirv/spirv.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_venus" "$ROOT/stdlib/venus_compat.plan" -o "$LIBDIR/venus/venus.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --format=dlib --image-base="$BASE_gobject" "$ROOT/stdlib/gobject_compat.plan" -o "$LIBDIR/gobject/gobject.dlib"
# In-guest compiles need the GLib declarations (c2plan_sdk.plan),
# packed into one file because the guest shell line buffer is only 480 bytes.
run_job make_sdk_cached
run_job planc_cached "$PLANC" $OPT --target=planetos --nostdlib "$ROOT/user/init.plan" -o "$OUT/init.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/worker.plan" -o "$OUT/worker.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/banner.plan" -o "$OUT/banner.elf"
# `--format=dlib` defaults to image base 0x1800000, which is glib's; a dlib
# loaded at runtime (GModule.open) must sit above the packed library window
# instead, or its sections overwrite glib's read-only pages.
run_job planc_cached "$PLANC" $OPT --target=planetos --nostdlib --image-base=0x1C00000 "$ROOT/stdlib/planet_math_kernels.plan" "$ROOT/user/mathlib.plan" -o "$OUT/mathlib.dlib"
run_job planc_cached "$PLANC" --target=spirv "$ROOT/user/frag_planet.plan" -o "$OUT/frag.spv"
run_job planc_cached "$PLANC" --target=spirv "$ROOT/user/frag_pattern.plan" -o "$OUT/frag_pattern.spv"
run_job planc_cached "$PLANC" --target=spirv "$ROOT/user/quad_tex.plan" -o "$OUT/quad_tex.spv"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/pluto.plan" -o "$OUT/pluto.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/jsmn_demo.plan" "$ROOT/tools/c2plan_rt.plan" -o "$OUT/jsmn_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/planc/src/buffer.plan" "$ROOT/planc/src/host_planetos.plan" \
    "$ROOT/tools/c2plan/ast.plan" "$ROOT/tools/c2plan/preproc.plan" "$ROOT/tools/c2plan/lexer.plan" \
    "$ROOT/tools/c2plan/parser.plan" "$ROOT/tools/c2plan/ptr_analyzer.plan" "$ROOT/tools/c2plan/translator_models.plan" "$ROOT/tools/c2plan/translator.plan" "$ROOT/tools/c2plan/main.plan" -o "$OUT/c2plan.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS \
    "$ROOT/planc/src/buffer.plan" \
    "$ROOT/planc/src/host_planetos.plan" \
    "$ROOT/planc/src/ast.plan" \
    "$ROOT/planc/src/diag.plan" \
    "$ROOT/planc/src/preproc.plan" \
    "$ROOT/planc/src/lexer.plan" \
    "$ROOT/planc/src/parser.plan" \
    "$ROOT/planc/src/asm.plan" \
    "$ROOT/planc/src/emitter.plan" \
    "$ROOT/planc/src/elf.plan" \
    "$ROOT/planc/src/dwarf.plan" \
    "$ROOT/planc/src/spirv.plan" \
    "$ROOT/planc/src/opt.plan" \
    "$ROOT/planc/src/pe.plan" \
    "$ROOT/planc/src/elem_layout.plan" \
    "$ROOT/planc/src/effects.plan" \
    "$ROOT/planc/src/ir.plan" \
    "$ROOT/planc/src/ir_x64.plan" \
    "$ROOT/planc/src/puzzle_ra.plan" \
    "$ROOT/planc/src/codegen.plan" \
    "$ROOT/planc/src/main.plan" \
    -o "$OUT/planc.elf"
run_job planc_cached "$PLANC" $OPT -D KERNEL --strict-ownership --freestanding \
    "$ROOT/planetrt/boot_mb2.plan" \
    "$ROOT/planetrt/serial.plan" \
    "$ROOT/stdlib/glib/str_rt.plan" \
    "$ROOT/stdlib/glib/float_rt.plan" \
    "$ROOT/stdlib/glib/bit.plan" \
    "$ROOT/stdlib/glib/simd.plan" \
    "$ROOT/stdlib/glib/arena.plan" \
    "$ROOT/stdlib/glib/hashtable.plan" \
    "$ROOT/stdlib/glib/memory.plan" \
    "$ROOT/stdlib/glib/atomic.plan" \
    "$ROOT/stdlib/glib/slice.plan" \
    "$ROOT/kernel/kernel_sys.plan" \
    "$ROOT/kernel/layout.plan" \
    "$ROOT/kernel/klog.plan" \
    "$ROOT/kernel/cpu.plan" \
    "$ROOT/kernel/vga.plan" \
    "$ROOT/kernel/fb.plan" \
    "$ROOT/kernel/pmm.plan" \
    "$ROOT/kernel/vmm.plan" \
    "$ROOT/kernel/acpi.plan" \
    "$ROOT/kernel/pci.plan" \
    "$ROOT/kernel/memmap.plan" \
    "$ROOT/kernel/dmap.plan" \
    "$ROOT/kernel/fbcon.plan" \
    "$ROOT/kernel/console_font.plan" \
    "$ROOT/kernel/virtio_gpu.plan" \
    "$ROOT/kernel/virtio_blk.plan" \
    "$ROOT/kernel/netdev.plan" \
    "$ROOT/kernel/virtio_net.plan" \
    "$ROOT/kernel/e1000.plan" \
    "$ROOT/kernel/env.plan" \
    "$ROOT/kernel/ramfs.plan" \
    "$ROOT/kernel/keyboard.plan" \
    "$ROOT/kernel/rtc.plan" \
    "$ROOT/kernel/mouse.plan" \
    "$ROOT/kernel/xhci.plan" \
    "$ROOT/kernel/hda.plan" \
    "$ROOT/kernel/blockdev.plan" \
    "$ROOT/kernel/ata.plan" \
    "$ROOT/kernel/nvme.plan" \
    "$ROOT/kernel/ahci.plan" \
    "$ROOT/kernel/xfs.plan" \
    "$ROOT/kernel/vfs.plan" \
    "$ROOT/kernel/syscall.plan" \
    "$ROOT/kernel/elf_loader.plan" \
    "$ROOT/kernel/sched.plan" \
    "$ROOT/kernel/smp.plan" \
    "$ROOT/kernel/main.plan" \
    -o "$OUT/planet-kernel"
wait_wave

# Wave 3: mid-tier libs + binaries using Wave 2 libs
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --format=dlib --image-base="$BASE_gio" "${GIO_SRCS[@]}" -o "$LIBDIR/gio/gio.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=cairo --format=dlib --image-base="$BASE_gdk" "${GDK_SRCS[@]}" -o "$LIBDIR/gdk/gdk.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=cairo --format=dlib --image-base="$BASE_pango" "$ROOT/stdlib/schrift.plan" "$ROOT/stdlib/pango_compat.plan" -o "$LIBDIR/pango/pango.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --format=dlib --image-base="$BASE_gmodule" "$ROOT/stdlib/gmodule_compat.plan" -o "$LIBDIR/gmodule/gmodule.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee "$ROOT/user/wc.plan" -o "$OUT/wc.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/top.plan" -o "$OUT/top.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS "$ROOT/user/colors.plan" -o "$OUT/colors.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gobject "$ROOT/user/gobject_demo.plan" -o "$OUT/gobject_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe "$ROOT/user/sys_demo.plan" -o "$OUT/sys_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee "$ROOT/user/shell.plan" -o "$OUT/shell.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee "$ROOT/user/shell.plan" -o "$OUT/vte_sh.elf"
wait_wave

# Wave 4: gsk + binaries using Wave 3 libs
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=cairo --import-lib=gdk --import-lib=spirv --import-lib=venus --format=dlib --image-base="$BASE_gsk" "${GSK_SRCS[@]}" -o "$LIBDIR/gsk/gsk.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio "$ROOT/user/gio_demo.plan" -o "$OUT/gio_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gmodule "$ROOT/user/gmodule_demo.plan" -o "$OUT/gmodule_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=gmodule "$ROOT/user/plan_demo.plan" -o "$OUT/plan_demo.b"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio "$ROOT/user/mainloop_demo.plan" -o "$OUT/mainloop_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=cairo --import-lib=gdk "$ROOT/user/cairo_demo.plan" -o "$OUT/cairo_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=spirv --import-lib=cairo --import-lib=gdk "$ROOT/user/spv_demo.plan" -o "$OUT/spv_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=cairo --import-lib=pango "$ROOT/user/pango_demo.plan" -o "$OUT/pango_demo.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio "$ROOT/user/mercury.plan" -o "$OUT/mercury.elf"
wait_wave

# Wave 5: gtk + soup + vk_demo
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio --import-lib=cairo --import-lib=gdk --import-lib=gsk --import-lib=pango --import-lib=spirv --import-lib=venus --format=dlib --image-base="$BASE_gtk" "${GTK_SRCS[@]}" -o "$LIBDIR/gtk/gtk.dlib"
mkdir -p "$LIBDIR/soup"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio --format=dlib --image-base="$BASE_soup" "${SOUP_SRCS[@]}" -o "$LIBDIR/soup/soup.dlib"
mkdir -p "$LIBDIR/gst"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio --format=dlib --image-base="$BASE_gst" "${GST_SRCS[@]}" -o "$LIBDIR/gst/gst.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=spirv --import-lib=venus --import-lib=cairo --import-lib=gdk --import-lib=gsk "$ROOT/user/vk_demo.plan" -o "$OUT/vk_demo.elf"
wait_wave

# Wave 6: pjs + gtk apps
mkdir -p "$LIBDIR/pjs"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gio --import-lib=soup --format=dlib --image-base="$BASE_pjs" "${PJS_SRCS[@]}" -o "$LIBDIR/pjs/pjs.dlib"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee --import-lib=gio --import-lib=soup "$ROOT/user/curl.plan" -o "$OUT/curl.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=gio --import-lib=cairo --import-lib=gdk --import-lib=pango --import-lib=spirv --import-lib=venus --import-lib=gsk --import-lib=gtk "${COMPOSITOR_SRCS[@]}" -o "$OUT/compositor.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee --import-lib=gio --import-lib=spirv --import-lib=venus --import-lib=cairo --import-lib=gdk --import-lib=gsk --import-lib=pango --import-lib=gtk "$ROOT/user/pcm4.plan" -o "$OUT/pcm4.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gst "$ROOT/user/mp3play.plan" -o "$OUT/mp3play.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=gee --import-lib=gio --import-lib=spirv --import-lib=venus --import-lib=cairo --import-lib=gdk --import-lib=gsk --import-lib=pango --import-lib=gtk "$ROOT/user/saturn.plan" -o "$OUT/saturn.elf"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=unsafe --import-lib=gee --import-lib=gio --import-lib=spirv --import-lib=venus --import-lib=cairo --import-lib=gdk --import-lib=gsk --import-lib=pango --import-lib=gtk "$ROOT/user/gtk_demo.plan" -o "$OUT/gtk_demo.elf"
wait_wave

# Wave 7: pweb (depends on soup + pjs)
mkdir -p "$LIBDIR/pweb"
run_job planc_cached "$PLANC" $OPT --target=planetos $LIB_FLAGS --import-lib=gee --import-lib=gio --import-lib=soup --import-lib=cairo --import-lib=pango --import-lib=gdk --import-lib=pjs --format=dlib --image-base="$BASE_pweb" "${PWEB_SRCS[@]}" -o "$LIBDIR/pweb/pweb.dlib"
wait_wave
}

build_dlib_waves
if ! python3 "$ROOT/tools/dlib_layout.py" verify "$LIBDIR"; then
    echo "Re-packing .dlib image bases with measured sizes..."
    build_dlib_waves
    python3 "$ROOT/tools/dlib_layout.py" verify "$LIBDIR"
fi

# Fails the build when the fixed low-memory window in kernel/layout.vala is
# broken (overlapping regions, image reaching into it, asm literals drifted).
python3 "$ROOT/tools/check_layout.py" "$OUT/planet-kernel"

MK_ADD=()
for add_file in ${ADD_FILES+"${ADD_FILES[@]}"}; do
    # Ports are built into the artifact directory, so a bare name like
    # `--add=doom.elf` works from the repository root, matching run-qemu.ps1.
    add_tried=""
    add_resolved=""
    add_candidates=("$add_file")
    case "$add_file" in
        /*) ;;
        *) add_candidates+=("$ROOT/$add_file" "$OUT/$add_file") ;;
    esac
    for add_cand in "${add_candidates[@]}"; do
        add_tried="$add_tried${add_tried:+, }$add_cand"
        if [ -f "$add_cand" ]; then add_resolved="$add_cand"; break; fi
    done
    if [ -z "$add_resolved" ]; then
        echo "run-qemu: --add: file not found: $add_file (tried: $add_tried; pass an absolute path if it lives elsewhere)" >&2
        exit 1
    fi
    MK_ADD+=(--add "$(basename "$add_resolved")=$add_resolved")
done
python3 "$ROOT/tools/mkdisk.py" "$OUT/disk.img" \
    "$OUT/init.elf" "$OUT/shell.elf" "$OUT/planc.elf" "$OUT/banner.elf" \
    "$OUT/worker.elf" "$OUT/wc.elf" "$OUT/cairo_demo.elf" "$OUT/frag.spv" \
    "$OUT/spv_demo.elf" "$OUT/gio_demo.elf" \
    "$ROOT/planc/tests/valid/utf8.vala" "$ROOT/planc/tests/valid/class_basic.vala" \
    "$OUT/gobject_demo.elf" "$OUT/gmodule_demo.elf" "$OUT/mainloop_demo.elf" "$OUT/compositor.elf" "$OUT/pango_demo.elf" "$OUT/vk_demo.elf" "$OUT/c2plan.elf" "$ROOT/tools/c2plan_tests/cases/arith/main.c" "$OUT/frag_pattern.spv" "$ROOT/assets/Tahoma.ttf" "$ROOT/assets/Consolas-Regular.ttf" "$ROOT/cursor.svg" "$OUT/pcm4.elf" "$OUT/mathlib.dlib" "$OUT/plan_demo.b" "$OUT/vte_sh.elf" "$OUT/pluto.elf" "$OUT/saturn.elf" "$OUT/jsmn_demo.elf" "$OUT/c2plan_sdk.plan" "$OUT/sys_demo.elf" "$OUT/mercury.elf" "$OUT/curl.elf" "$ROOT/assets/winxp.jpg" \
    --lib "$LIBDIR/glib/glib.dlib" --lib "$LIBDIR/glib/glib.hlib" \
    --lib "$LIBDIR/gee/gee.dlib" --lib "$LIBDIR/gee/gee.hlib" \
    --lib "$LIBDIR/gio/gio.dlib" --lib "$LIBDIR/gio/gio.hlib" \
    --lib "$LIBDIR/cairo/cairo.dlib" --lib "$LIBDIR/cairo/cairo.hlib" \
    --lib "$LIBDIR/gdk/gdk.dlib" --lib "$LIBDIR/gdk/gdk.hlib" \
    --lib "$LIBDIR/pango/pango.dlib" --lib "$LIBDIR/pango/pango.hlib" \
    --lib "$LIBDIR/spirv/spirv.dlib" --lib "$LIBDIR/spirv/spirv.hlib" \
    --lib "$LIBDIR/venus/venus.dlib" --lib "$LIBDIR/venus/venus.hlib" \
    --lib "$LIBDIR/gsk/gsk.dlib" --lib "$LIBDIR/gsk/gsk.hlib" \
    --lib "$LIBDIR/gtk/gtk.dlib" --lib "$LIBDIR/gtk/gtk.hlib" \
    --lib "$LIBDIR/gobject/gobject.dlib" --lib "$LIBDIR/gobject/gobject.hlib" \
    --lib "$LIBDIR/gmodule/gmodule.dlib" --lib "$LIBDIR/gmodule/gmodule.hlib" \
    --lib "$LIBDIR/unsafe/unsafe.dlib" --lib "$LIBDIR/unsafe/unsafe.hlib" \
    --lib "$LIBDIR/soup/soup.dlib" --lib "$LIBDIR/soup/soup.hlib" \
    --lib "$LIBDIR/gst/gst.dlib" --lib "$LIBDIR/gst/gst.hlib" \
    --lib "$LIBDIR/pjs/pjs.dlib" --lib "$LIBDIR/pjs/pjs.hlib" \
    --lib "$LIBDIR/pweb/pweb.dlib" --lib "$LIBDIR/pweb/pweb.hlib" \
    --add "quad_tex.spv=$OUT/quad_tex.spv" \
    --add "top.elf=$OUT/top.elf" \
    --add "colors.elf=$OUT/colors.elf" \
    --add "gtk_demo.elf=$OUT/gtk_demo.elf" \
    --add "mp3play.elf=$OUT/mp3play.elf" \
    ${MK_ADD+"${MK_ADD[@]}"}
else
    echo "Skipping build (--no-build)."
fi

if [ ! -f "$OUT/planet-kernel" ]; then
    echo "run-qemu: missing $OUT/planet-kernel (run without --no-build)" >&2
    exit 1
fi
if [ ! -f "$OUT/disk.img" ]; then
    echo "run-qemu: missing $OUT/disk.img (run without --no-build)" >&2
    exit 1
fi

# --headless forces the serial-only mode; --display forces a window. Without a
# flag: window when a display server exists, headless otherwise. Windows/MSYS2
# always has one even though $DISPLAY is unset.
if [ "$BUILD_ONLY" = "1" ]; then
    echo "PLANETOS_OUT=$OUT"
    echo "PLANETOS_QEMU=qemu-system-x86_64"
    echo "Build complete (build-only)."
    exit 0
fi

if [ "$DISPLAY_MODE" = "window" ] \
    && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${MSYSTEM:-}" ]; then
    DISPLAY_MODE="none"
fi
GPU_ARGS=(-vga none -device virtio-gpu-gl-pci,blob=on)
case "$GPU_MODE" in
    std)    GPU_ARGS=(-vga std) ;;
    virtio) GPU_ARGS=(-vga none -device virtio-gpu-pci) ;;
    venus)  GPU_ARGS=(-vga none -device virtio-gpu-gl-pci,venus=on,blob=on,hostmem=256M)
            # Most virglrenderer builds lack the render server, so venus cannot
            # come up and QEMU leaves the guest on plain virgl.
            echo "QEMU: --venus needs a virglrenderer built with the render server; if QEMU reports \"failed to initialize venus renderer\", this host cannot do venus and the guest keeps plain virgl." ;;
esac
DISP_ARGS=()
SER_ARGS=()
if [ "$DISPLAY_MODE" = "none" ]; then
    case "$GPU_MODE" in
        gl|venus)
            # A GL device needs a GL-capable display backend, and egl-headless
            # boots but fails its scanouts (VIRTIO_GPU_RESP_ERR_INVALID_PARAMETER),
            # so headless stays on the non-GL virtio-gpu: only serial matters.
            echo "QEMU: --headless has no OpenGL backend here; using virtio-gpu-pci instead of virtio-gpu-gl-pci."
            GPU_ARGS=(-vga none -device virtio-gpu-pci)
            ;;
    esac
    DISP_ARGS=(-display none)
    SER_ARGS=(-serial mon:stdio)
else
    # grab-on-hover is a GTK-only sub-option; passing it to SDL makes QEMU
    # refuse to start, so it is added only for the GTK backend.
    if [ "$WINDOW_BACKEND" = "gtk" ]; then GRAB=",grab-on-hover=on"; else GRAB=""; fi
    case "$GPU_MODE" in
        gl|venus) DISP_ARGS=(-display "$WINDOW_BACKEND,gl=on$GRAB") ;;
        virtio)   DISP_ARGS=(-display "$WINDOW_BACKEND$GRAB") ;;
        std)      if [ "$DISPLAY_MODE" = "gtk" ]; then DISP_ARGS=(-display "$WINDOW_BACKEND$GRAB"); fi ;;
    esac
    # Keep the serial console out of the terminal: QEMU's stdio backend is
    # unreliable under mintty, and the guest already draws to the VGA window.
    SER_LOG="$OUT/serial.log"
    if command -v cygpath >/dev/null 2>&1; then
        SER_LOG="$(cygpath -m "$SER_LOG")"
    fi
    SER_ARGS=(-serial "file:$SER_LOG")
    echo "Serial log: $SER_LOG"
fi

# A virtio-gpu-gl device only exists on top of an OpenGL display backend: QEMU
# refuses to start without one ("The display backend does not have OpenGL
# support enabled"), and a GL device paired with a plain backend is how a run
# silently loses virgl. Keep device and display in sync and say so out loud.
GPU_LINE="${GPU_ARGS[*]:-} ${DISP_ARGS[*]:-}"
DISP_LINE="${DISP_ARGS[*]:-}"
case "$GPU_LINE" in
    *virtio-gpu-gl*)
        case "$DISP_LINE" in
            *gl=on*) ;;
            *) echo "run-qemu: the GL device needs a gl=on display backend, got: $GPU_LINE" >&2; exit 1 ;;
        esac
        ;;
esac
echo "GPU: $GPU_MODE [$GPU_LINE]"

KVM_ARGS=(-cpu max)
if [ "$USE_KVM" = "1" ] || { [ "$USE_KVM" = "auto" ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; }; then
    KVM_ARGS=(-enable-kvm -cpu host)
fi

SMP_ARGS=()
if [ "$SMP_CPUS" -gt 1 ] 2>/dev/null; then
    SMP_ARGS=(-smp "$SMP_CPUS")
fi

case "$STORAGE_MODE" in
    ide)
        STORAGE_ARGS=(-drive "file=$OUT/disk.img,format=raw,if=ide")
        ;;
    nvme)
        STORAGE_ARGS=(-drive "file=$OUT/disk.img,format=raw,if=none,id=nvm" -device "nvme,serial=deadbeef,drive=nvm")
        ;;
    ahci)
        STORAGE_ARGS=(-device "ahci,id=ahci" -drive "file=$OUT/disk.img,format=raw,if=none,id=sata0" -device "ide-hd,drive=sata0,bus=ahci.0")
        ;;
    *)
        echo "run-qemu: unknown --storage=$STORAGE_MODE (expected ide, nvme, or ahci)" >&2
        exit 1
        ;;
esac

USB_ARGS=()
if [ "$USB_MODE" = "1" ]; then
    USB_ARGS=(-device "qemu-xhci,id=xhci" -device "usb-kbd,bus=xhci.0" -device "usb-mouse,bus=xhci.0")
fi

AUDIO_ARGS=()
if [ "$AUDIO_MODE" = "1" ]; then
    if [ "$DISPLAY_MODE" = "none" ]; then
        AUDIO_BACKEND="none"
    else
        AUDIO_BACKEND="pa"
    fi
    AUDIO_ARGS=(-audiodev "${AUDIO_BACKEND},id=snd0" -device "ich9-intel-hda" -device "hda-duplex,audiodev=snd0")
fi

case "$NET_MODE" in
    virtio) NET_DEV="virtio-net-pci,netdev=net0" ;;
    e1000)  NET_DEV="e1000,netdev=net0" ;;
    *)
        echo "run-qemu: unknown --net=$NET_MODE (expected virtio or e1000)" >&2
        exit 1
        ;;
esac

echo "Booting PlanetOS in QEMU (type 'exit' in the guest shell to quit)..."
if [ -n "$RUN_CMD" ]; then
    echo "Typing into the guest shell: $RUN_CMD"
    { sleep 10; printf '%s\n' "$RUN_CMD"; sleep "$RUN_SECONDS"; } | qemu-system-x86_64 \
    "${KVM_ARGS[@]}" \
    "${SMP_ARGS[@]}" \
    -m 1024M \
    -kernel "$OUT/planet-kernel" \
    "${STORAGE_ARGS[@]}" \
    "${USB_ARGS[@]}" \
    "${AUDIO_ARGS[@]}" \
    -netdev user,id=net0 \
    -device "$NET_DEV" \
    "${GPU_ARGS[@]}" \
    "${DISP_ARGS[@]}" \
    "${SER_ARGS[@]}" \
    -no-reboot \
    -device isa-debug-exit,iobase=0xf4,iosize=0x04
    exit 0
fi
exec qemu-system-x86_64 \
    "${KVM_ARGS[@]}" \
    "${SMP_ARGS[@]}" \
    -m 1024M \
    -kernel "$OUT/planet-kernel" \
    "${STORAGE_ARGS[@]}" \
    "${USB_ARGS[@]}" \
    "${AUDIO_ARGS[@]}" \
    -netdev user,id=net0 \
    -device "$NET_DEV" \
    "${GPU_ARGS[@]}" \
    "${DISP_ARGS[@]}" \
    "${SER_ARGS[@]}" \
    -no-reboot \
    -device isa-debug-exit,iobase=0xf4,iosize=0x04
