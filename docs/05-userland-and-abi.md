# 05 — Userland and syscall ABI

## 1. Execution model

| Concept | Decision |
|---|---|
| Binaries | static ELF64 `ET_EXEC`; `PT_INTERP` is rejected (US-01) |
| Processes | own address space, one main thread, isolation from the start (US-02) |
| Creation | `proc_spawn(ruta, argv, entorno)`; **there is no `fork`** (US-03) |
| Threads | `thread_create(funcion, argumento)` with its own 64 KiB stack |
| I/O | synchronous with a time limit; the event loop multiplexes over channels |
| IPC | message passing channels (`chan_*`) |
| Identity | a single user, `uid=1000`; no `setuid` |
| Libraries | static; there is no dynamic linker and no `dlopen` |

### 1.1 Load window

Every executable links at `0x800000` and must end below `0x1800000`, the window
the shared `.dlib` modules are packed into. `planc` refuses an image that does
not fit instead of letting the kernel fail the load. There is **one** base for
all programs: a binary built once runs from `shell.elf`, from `pcm4` and from
the compositor, and nothing in userland may assume where its own code or its
heap landed.

Two consequences follow:

- Surfaces and grants are attached with `SYS_MAP_SHARED` (74), which returns the
  client-side address; see [§12.1](#121-shared-window-surfaces-implemented). No
  program is built for, or passes around, the physical address of a block.
- The physical frames in `0x800000..0x1000000` and `0x1800000..0x2000000` stay
  out of the frame pool, because an identity-mapped allocation (`SYS_ALLOC_PAGE`)
  would otherwise alias the window. `Pmm.init` reserves them.

## 2. Syscall ABI

| Resource | Convention |
|---|---|
| Number | `rax` |
| Arguments | `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9` |
| Return | `rax`: `>= 0` success; `-1 … -4095` is `-CodigoError` |
| Clobbered | `rcx`, `r11` (managed by the *trampoline*) |
| Stack | no red zone; aligned to 16 on entry |

The syscall ABI uses `r10` as the fourth argument because `syscall` clobbers `rcx`. The function ABI uses `rcx` (§3.1 of [01](01-architecture.md#31-function-call)). They are two conventions documented separately.

Two forms of invocation, both in `Planet.Sistema`:

```vala
// fast path: up to 6 scalars
public extern int64 sys_llamar(uint64 numero, uint64 a1, uint64 a2, uint64 a3,
                               uint64 a4, uint64 a5, uint64 a6);

// extensible path: versioned structure
public extern int64 sys_llamar_v(uint64 numero, ArgsSys* args);
```

`ArgsSys` includes `abi_version` in its first word, which allows adding fields without breaking already compiled binaries.

### 2.1 Catalog

| Group | Calls |
|---|---|
| Process | `proc_spawn`, `proc_exit`, `proc_wait`, `proc_info` |
| Thread | `thread_create`, `thread_exit`, `thread_join`, `thread_yield` |
| Memory | `mem_map`, `mem_unmap`, `mem_protect`, `mem_brk` |
| File | `file_open`, `file_close`, `file_read`, `file_write`, `file_seek`, `file_stat`, `file_readdir`, `file_unlink`, `file_mkdir` |
| Channel | `chan_create`, `chan_send`, `chan_recv`, `chan_close` |
| Time | `time_mono`, `time_real`, `timer_sleep` |
| Debugging | `sys_info`, `sys_debug_write` |

There is no `socket`, `select`, BSD `signal` or `fork`. Readiness is reported per
handle by `SYS_POLL` (IO-06); blocking is `SYS_WAIT_ADDR` on a futex-like word or
`chan_recv` over channels, which is what the runtime event loop consumes.

The device calls of [08](08-io-data-path.md) (`handle_*`, `grant`, `ring_kick`)
are part of the numeric catalog below from 63 up; the `chan_*` and `mem_*`
names remain the design target. The catalog implemented today is the `switch` in
[kernel/syscall.vala](../kernel/syscall.vala); it is frozen per version by
`SYS_ABI_VERSION`.

### 2.2 Implemented integration calls (`int 0x80`)

The running kernel dispatches through `SYS_*` numbers in [kernel/syscall.vala](../kernel/syscall.vala); 1–53 are the original console/memory/file/GPU calls and these are the ones added for the GLib layer:

| Number | Call | Purpose |
|---|---|---|
| 54 | `SYS_ERRNO()` | errno of the calling task, set by the last failing syscall |
| 55 | `SYS_STAT_EX(path, len, out16)` | kind (1 file, 2 dir) and byte size; `SYS_STAT` keeps `0 = absent` |
| 56 | `SYS_KLOG_WRITE(cat, level, ptr, len)` | userland record into the kernel ring (category 7 = user) |
| 57 | `SYS_WAIT_ADDR(addr, expected, timeout_ms)` | futex-style park: returns when the word changes, `-1`/`ETIMEDOUT` on deadline |
| 58 | `SYS_WAKE_ADDR(addr, count)` | wakes blocked tasks parked on the same address |
| 59 | `SYS_POLL(fds, nfds, timeout_ms)` | ready bitmask for up to 30 handles (`0` = stdin console, `1/2` = console out) |
| 60 | `SYS_SLEEP_MS(ms)` | tick-accurate sleep (10 ms granularity) |
| 61 | `SYS_ABI_VERSION()` | integer the `.dlib` consumers compare at load |
| 62 | `SYS_TID()` | kernel task id of the caller |
| 63 | `SYS_GRANT(start, len)` | capability handle over a block the caller owns (A2) |
| 64 | `SYS_GRANT_SHARE(handle, tid)` | adds a task id to the grant's ACL |
| 65 | `SYS_RING_ATTACH(grant, entries, dev_kind)` | binds a `KIND_RING` handle to a validated header (`PLNR`) |
| 66 | `SYS_RING_KICK(ring)` | validates and runs the ready descriptors; `-1` on a malformed one |
| 67 | `SYS_BLK_READ(buf, sector, count)` | virtio-blk read through the validated ring (C2) |
| 68 | `SYS_BLK_STATS()` | `late << 24 \| wakes << 16 \| capacity` in MiB |
| 69 | `SYS_NET_MAC(out6)` | MAC of the virtio-net device (C3) |
| 70 | `SYS_HANDLE_SEND(tid, handle)` | sends a handle to another task, returns the receiver's value |
| 71 | `SYS_HANDLE_RECV()` | receives a handle sent to the caller |
| 72 | `SYS_HANDLE_INFO(handle, out16)` | kind plus rights of a handle the caller owns |
| 73 | `SYS_MEM_FREE()` | free 4 KiB frames left in the user pool (`Sys.free_pages ()`), for watching a program's footprint |
| 74 | `SYS_MAP_SHARED(start, size)` | mirrors a block the caller owns (or a live grant over it) at a kernel-chosen address in `0x30000000..0x34000000`; returns that address. The slot comes from a per-task bitmap over the window, so any block in the frame pool can be mirrored and unmapping returns the slot |
| 75 | `SYS_UNMAP_SHARED(addr, size)` | drops a `SYS_MAP_SHARED` mapping; refused outside the shared window, so it cannot unmap the caller's own image |

Failures still return `-1` (the existing `== -1` checks keep working); the cause is read with `SYS_ERRNO` and mirrors Linux numbering (`ENOENT = 2`, `EACCES = 13`, `EISDIR = 21`, `ETIMEDOUT = 110`, …). `Planet.Sys` exposes them as `Sys.ENOENT`, `Sys.errno_code ()` and `Sys.strerror ()`.

## 3. Userland `_start`

```vala
namespace Planet.Sistema.Arranque {

    [AsmBody(@"
        .global _start
    _start:
        xor     %rbp, %rbp
        mov     (%rsp), %rdi          # argc
        lea     8(%rsp), %rsi         # argv
        lea     16(%rsp,%rdi,8), %rdx # environment
        and     $-16, %rsp
        call    planet_iniciar_usuario
        mov     %rax, %rdi
        call    planet_salir
        hlt
    ")]
    private static extern void _start();
}
```

`planet_iniciar_usuario` (Vala, `user` profile) initializes the environment, the per-thread error code, the allocator and calls the application's `main`. There is no `__libc_start_main` or equivalent.

## 4. ELF loader

### 4.0 Binary extension: `.b`

Every compiled PlanetOS executable is identified by the extension **`.b`**
(`shell.b`, `saturn.b`, `plan_demo.b`). It is a container-agnostic marker — the
file inside is an ELF64 `ET_EXEC` — and `.dlib` keeps its own extension for
shared modules. `.plan`/`.vala` are **source** extensions and never name an
executable; the old `plan_demo.plan` was exactly that mistake.

The extension is a convention enforced by the tools, not by the loader (which
reads the ELF header):

| Place | Behaviour |
|---|---|
| `run-qemu.sh` / `run-qemu.ps1` | new artifacts build as `*.b`; the existing `*.elf` targets are being renamed gradually |
| `tools/mkdisk.py` | `*.b` and `*.elf` image members are made executable (`0x81ED`); everything else is a data file |
| shell | a bare name resolves as `name.b`, then `name.elf`, then `name` (case-insensitive) |
| `pcm4` | lists and runs both `.b` and `.elf`; the icon is chosen from either |

Diagnostics and docs should say `.b`; `.elf` remains accepted so an older image
or a port built before the rename still runs.

### 4.1 Header validation

```
1. Read the ELF64 header. Verify ET_EXEC, EM_X86_64, absence of PT_INTERP.
2. Create a PML4 by copying the kernel's upper half.
3. For each PT_LOAD:
     - round to pages;
     - reserve frames;
     - map with p_flags permissions (R, W, X, NX);
     - copy content and zero the rest of the segment.
4. Create the stack: 8 MiB of virtual space, guard page below.
5. Write argv, environment and ArgsArranque.
6. Create the main thread with rip = e_entry and rsp at the top of the stack.
```

User space layout:

```
0x0000_0000_0000_0000  ┌──────────────────────────┐
                       │ reserved                 │  64 KiB, unmapped
0x0000_0000_0001_0000  ├──────────────────────────┤
                       │ .text / .rodata          │  R-X / R--
                       ├──────────────────────────┤
                       │ .data / .bss             │  RW-
                       ├──────────────────────────┤
                       │ heap (brk) ↑             │
                       │        …                 │
                       │ mmap ↓                   │
                       ├──────────────────────────┤
                       │ stack ↓   guard page     │
0x0000_7fff_ffff_ffff  ├──────────────────────────┤
0xffff_8000_0000_0000  ├──────────────────────────┤
                       │ kernel (shared)          │
0xffff_ffff_ffff_ffff  └──────────────────────────┘
```

```vala
public struct ArgsArranque {
    public uint32 abi_version;
    public uint32 tamano_pagina;
    public char[16] sistema;      // "PlanetOS"
    public char[16] version;
    public int64 monotono_al_inicio_ns;
}
```

## 5. Processes and threads

```vala
public class Proceso : Object {
    public int32        pid        { get; }
    public string       ruta       { get; }
    public Estado       estado     { get; }
    public signal void  termino(int codigo);
}

public class Hilo : Object {
    public int32        tid        { get; }
    public Proceso      proceso    { get; }
    public signal void  termino(int codigo);
}
```

- `proc_wait` notifies whoever waits; there are no orphan processes without a destination: when `init` exits, the system stops in an orderly fashion.
- A process that dies releases its frames, its channels and its threads.
- There are no process groups or sessions: the shell keeps its own table of children.

## 6. Channels

```vala
public class Canal : Object {
    public static Canal crear(uint32 capacidad) throws Error;
    public void enviar(uint8[] mensaje) throws Error;
    public ssize_t recibir(uint8[] destino, int64 timeout_ns) throws Error;
    public void cerrar();
}
```

- Messages of a size bounded by the channel capacity; no copying between processes when the receiver already has the buffer mapped.
- The closed write end makes `recibir` return 0, just like an end of file.
- It is the mechanism on top of which the shell implements pipes and on top of which the runtime implements futex.

## 7. `init` and services

`/system/bin/init` is the first process. There is no external dependency tree: the service model is an object tree.

```vala
public class Servicio : Object {
    public string nombre { get; construct; }
    public string ruta   { get; construct; }
    public bool   activo { get; private set; default = false; }
    public signal void cayo(int codigo);

    public void arrancar() throws Error {
        var p = Proceso.crear(ruta, null);
        p.termino.connect((c) => { activo = false; cayo(c); });
        activo = true;
    }
}

public static int main(string[] args) {
    var registro = new Registro();
    registro.cargar("/system/etc/servicios.conf");
    registro.arrancar_todos();

    var shell = new Servicio("shell", "/system/bin/shell");
    shell.cayo.connect(() => Sistema.detener());
    shell.arrancar();

    Planet.Eventos.Principal.ejecutar();
    return 0;
}
```

## 8. Shell

`/system/bin/shell`, in Vala, on top of `Planet.Shell`:

| Capability | Detail |
|---|---|
| Line reading | in-memory history, basic editing |
| Execution | `proc_spawn` with arguments |
| *Builtins* | `cd`, `export`, `exit`, `set` |
| Redirection | `<`, `>`, `>>` over file descriptors |
| Pipes | `\|` over channels |
| Expansion | globs `*`, `?`, variables `$VAR` |
| Sequences | `;`, `&&`, `\|\|` |
| Quoting | single, double and escapes |
| Job control | suspend, continue, background |

The command-line parser is its own (`Planet.Shell`), it does not lean on any external library: it produces an AST of pipes and redirections, and variables are expanded in the shell process.

## 9. Filesystems

Own layout, without FHS:

```
/                    root (pfs)
├── system/
│   ├── bin/         system executables
│   ├── lib/         static SDK libraries
│   └── etc/         key-value configuration
├── apps/
│   └── <name>/      application, data and manifest
├── data/            user data
├── dev/             devices
├── tmp/             ramfs
└── info/            introspection
    ├── version
    ├── mem
    ├── irq
    └── <pid>/
```

`/info` replaces `/proc` and `/sys` together, with a single stable format (`key: value`) consumable by `Planet.Config` (US-07).

### 9.1 `/dev` and device handles (implemented for byte devices)

`/dev` is a devfs view generated on enumeration, never a stored tree. Opening
`/dev/<name>` returns a **per-process handle with rights**, not a global integer
([08](08-io-data-path.md)). The handle is the only way to reach the device: a
process that was not granted it cannot name it.

- Byte devices (`/dev/serial0`, `/dev/console`, `/dev/null`) are
  `Gio.InputStream`/`OutputStream` objects that also implement
  `PollableInputStream`/`PollableOutputStream` and `FileDescriptorBased`. Filter
  chains and line discipline run in the library, not in ring 0.
- Framed devices (block, network, GPU) are a descriptor ring plus a doorbell.
  The kernel validates every descriptor; userland owns buffers and protocol.

Current state: `SYS_OPEN` resolves `/dev/console`, `/dev/serial0` and `/dev/null`
to `KIND_DEV` handles that carry no seek right; create, mkdir and rename are
refused inside `/dev`
([kernel/vfs.vala](../kernel/vfs.vala), [kernel/syscall.vala](../kernel/syscall.vala)).
The fd table is per process with ownership, generation and rights
(`kernel/syscall.vala`). Remaining from B1 of [08](08-io-data-path.md): `cat`
through `/dev/serial0` driven by readiness instead of a blocking read.

## 10. SDK

The SDK is the toolchain itself (US-05):

```
planet-sdk/
├── bin/planc
├── lib/planetrt-<profile>.a
├── vapi/planet-*.vapi
└── docs/dialecto/
```

### 10.1 Minimal program

```vala
using Planet;

public class Hola : Aplicacion {
    public override int activar(string[] args) {
        print(@"hello from PlanetOS, $args.length arguments");
        return 0;
    }
}

public static int main(string[] args) {
    return new Hola().ejecutar(args);
}
```

```bash
planc build hola.vala -o hola --perfil user
planc install hola --destino /apps/hola
hola uno dos
```

### 10.2 `Aplicacion`

Minimal replacement for `GApplication`, without GIO:

```vala
namespace Planet {
    public abstract class Aplicacion : Object {
        public abstract int activar(string[] args);
        public virtual void terminar() {}
        public int ejecutar(string[] args) {
            int codigo = activar(args);
            terminar();
            return codigo;
        }
        public signal void abrir(string[] archivos);
    }
}
```

## 11. Packages

`ppkg` format: a single file with manifest and content.

```
manifiesto.plan
  nombre = hola
  version = 1.0
  ejecutable = bin/hola
  depende = planetrt >= 0.1
bin/hola
share/…
```

`ppkg instalar` unpacks into `/apps/<name>/`, checks dependencies against `/system/lib` and leaves the executable in `/apps/<name>/bin`. `ppkg listar` walks `/apps`. There is no central database: the manifest is the database.

## 12. Graphical interface

Outside the scope of the current specification, but with the decisions that must not be contradicted later:

| Aspect | Decision |
|---|---|
| Backend | virtio-gpu or VBE framebuffer; no acceleration |
| Model | object tree with properties and signals, like the rest of the system |
| Compositing | one compositor process; applications draw on surfaces shared through `mem_map` |
| Widget kit | own Vala library on top of `planetrt` |
| Rejected | Wayland, X11, GTK, and any toolkit that depends on C |

### 12.1 Shared window surfaces (implemented)

The compositor allocates one block per external window and exports its base
address as `PLANET_WIN_SHM`. The client does not attach that address: it calls
`SYS_MAP_SHARED (74)` and the kernel maps the same frames at a virtual address
of its choosing (inside `0x30000000..0x34000000`), so a surface can never land
on top of the client's own image and one binary runs unmodified from the shell,
from `pcm4` or from the compositor. `SYS_MAP_USER_AT` remains as a fallback.
The block is one 4 KiB header page followed by *one or two* ARGB pixel planes
(`Gdk.SharedSurface`):

| Offset | Word | Meaning |
|---|---|---|
| `+0` | magic | `0x4D48534F` ("OSHM") |
| `+4` / `+8` | width / height | pixel dimensions of the client surface |
| `+12` | seq | frame counter, written last by the client |
| `+16` | fb ack | newest frame the compositor finished drawing |
| `+20` | planes | 1 or 2 pixel planes in the block |
| `+24` | plane | plane holding the newest published frame |
| `+28` | dcount | rectangles in this frame (1..4) |
| `+32`..`+44` | dx / dy / dw / dh | damage rectangle 0, window-local |
| `+48`..`+95` | rect 1..3 | three more `x, y, w, h` groups, 16 bytes each |
| `+96` | title seq | bumped by the client after it rewrites the title |
| `+100` | title len | UTF-8 bytes in the title buffer (<= 56) |
| `+104` | title | NUL-terminated UTF-8 title |
| `+160` / `+164` | min w / min h | client size limits, 0 = no limit |
| `+168` / `+172` | max w / max h | client size limits, 0 = no limit |
| `+176` | flags | client -> compositor requests (close, resize) |
| `+180` / `+184` | req w / req h | requested content size |
| `+188` | ev seq | last input event the compositor wrote |
| `+192` | ev ack | last input event the client consumed |
| `+196`..`+2243` | ev slots | 128 slots x `type, p1, p2, p3` (16 bytes each) |
| `+2248` | scale | device pixels per logical pixel (1..3) |
| `+2252` | win id | this window's compositor id |
| `+2256` | parent | transient parent id, 0 = none |
| `+2260` | modal | 1 = modal dialog |
| `+2264` | type | 0 normal, 1 dialog, 2 menu |
| `+2268` | ev wake | futex word bumped on every queued event |
| `+2272` | cursor | pointer shape this window wants (`Gdk.Cursor`) |
| `+2276` | notify seq | bumped by the client after it rewrites a notification |
| `+2280` | notify len | UTF-8 bytes in the notification buffer (<= 120) |
| `+2284` | notify text | NUL-terminated UTF-8 one-line toast |
| `+2408` / `+2412` | app id len / app id | GApplication id (<= 64 bytes) |

The metadata words live **after** the ring (which ends at 2244), so a slot can
never alias one of them.

**Double buffering.** When the block fits two planes within the kernel's
page budget and the contiguous arena (`SharedSurface.max_planes` and
`Compositor.alloc_surface_block`), the client draws frame
`N` into plane `(N - 1) & 1` (frame 1 goes to plane 0, as the header says) and
publishes `seq`, `plane` and its damage rectangles.
The compositor blits that plane and then writes `fb ack = seq`. Before starting
frame `N+1` the client reads `fb ack` and only reuses a plane the compositor has
already finished with, so the blit can never read pixels being redrawn. A block
too large for two planes reports `planes = 1` and the client never flips. The
wait is a bounded spin with `yield_cpu`, so a paused compositor costs latency,
never a freeze.

The damage rectangles are kept apart when they are far from each other (four at
most, then they collapse into one bounding box), so a keystroke repaints the
edited line and the status label instead of the whole window and the gap between
them.

**Input.** The ring has 128 slots and both sides only need the header, so an
event costs no syscall. A slot index is `seq % 128`. Consecutive motion events
coalesce into the newest slot; if the ring is ever full, only motion is
sacrificed, so key and button events are never dropped. The compositor also
reports `enter`/`leave` for the window under the pointer and `focus in`/`focus
out` on activation, and `EV_CLOSE` asks the client to run its own close path.
The client can request a close or a new content size through the `flags` word.

**Wake-up without polling.** `GtkWindow.run` does not spin on the CPU when it
has nothing to draw: it calls `Gdk.Window.wait_events_since`, which parks the
task with `SYS_WAIT_ADDR` on `ev wake`, a word the compositor bumps in
`push_ext_event` and then wakes with `SYS_WAKE_ADDR`. The client samples the word
*before* draining the ring, so an event queued during the drain makes the
predicate stale and the wait returns immediately: no lost wakeup and no
polling. The wait has a 16 ms timeout, which bounds timer-driven work (a
non-composited framebuffer window sleeps instead). The double-buffer ack uses
the same primitive on `fb ack`.

**HiDPI.** The compositor exports `scale` and multiplies the surface by it: a
client with a 720x460 logical window gets two 1440x920 planes and lays out in
logical pixels, while events arrive in logical coordinates and the client scales
them once when it turns them into device-pixel positions. The compositor
downsamples each plane with a 2x2 box filter (`Context.blit_surface_scaled`)
when it composites. The per-call frame budget is 16 MiB (`SYS_ALLOC_PAGE`,
`SharedSurface.MAX_PAGES`), which a 2x double buffer no longer fit in the old
4 MiB; a window too large even for that degrades to the next scale down
(`effective_scale`) instead of failing to attach.

**Transient and modal windows.** The client publishes `parent` and `modal` after
it attaches. While any modal is up the compositor routes input only to that
window and its transient children (`top_at`), refuses focus outside that chain
(`focus`, `cycle`), keeps children stacked above their parent (`raise`), and
closes a window's dialogs with it (`close_win`). `GtkWindow.set_transient_for
(parent, modal)` is the toolkit side of it.

**Window metadata.** The client publishes its title, its minimum and maximum
size, and its resize/close requests in the header. The compositor only copies
the title when `title seq` changes (never in the frame path) and never reallocates
the shared block on a resize request: it fits the window chrome around the size
the client asked for, and the client's surface is clipped 1:1 into the content
area.

**Negotiated resize.** A client can only lay out for the size it was told, so the
surface follows the frame: a maximize, a restore, a tiling, a resize drag or a
client `request_resize` re-allocates the block at the new content size and the
compositor announces it with `EV_CONFIGURE` on the *old* ring. `p1` is the new
block with the plane count in bit 30 (a user address never reaches it), `p2`/`p3`
are its device width and height; the scale comes from the new block's own header.
The client maps exactly that many planes (`SYS_MAP_SHARED`), drops its view of the
old block (`SYS_UNMAP_SHARED`, restricted to the shared window), rebuilds its
context and repaints in full. The title, size limits, application id, cursor
shape and transiency are copied into the new header, so a resize loses no
metadata. Until the client publishes its first frame in the new block, the old
frames stay reserved (released on that first `seq`, or after a 120-frame grace if
the client is gone). If even a single plane cannot be allocated the old surface
stays and the window is merely clipped, which is the only failure mode left.

Because the plane count is exported (`PLANET_WIN_PLANES` at launch, bit 30 of
`EV_CONFIGURE` afterwards) rather than predicted, a surface the frame allocator
could only serve with one plane is mapped as one plane instead of reading past
its own block.

**Server-side decoration.** A composited GTK client does not draw its own title
bar: the compositor already draws one, and a client drawing another shows two
headers and lays its content out inside a rectangle the WM had reserved. A
`GtkWindow` therefore starts undecorated when its `Gdk.Window` is composited,
unless the application called `set_decorated`. On the bare framebuffer it keeps
its header, because there is no window manager there.

**Cursor.** Each window publishes the shape it wants while the pointer is over
it (`Gdk.Cursor.SHAPE_ARROW`, `IBEAM`, `HAND`, `CROSSHAIR`, `MOVE`, `WAIT`,
`FORBIDDEN`). The compositor switches at the window boundary, so a text view
shows an I-beam without an event per pointer sample, and an unknown value falls
back to the arrow instead of being drawn. Shapes are vector paths: only the
arrow uses the `cursor.svg` bitmap, and the hardware cursor path keeps using the
bitmap it was initialised with.

**Clipboard.** The compositor allocates one *selection block* per process and
exports it as `PLANET_SEL_SHM`, granting it to every client it spawns. The
client maps it with `SYS_MAP_SHARED` and copies text in and out, so a copy or a
paste is a `memcpy` and no message:

| Offset | Word | Meaning |
|---|---|---|
| `+0` | magic | `0x4C43534F` ("OSCL") |
| `+4` | owner | window id that wrote the text, 0 = none |
| `+8` | seq | bumped after every write, the publication point |
| `+12` | len | UTF-8 bytes (<= 64 KiB) |
| `+4096` | text | the text, with a NUL terminator |

The model is the "one clipboard buffer" one (Windows-like) rather than X11's
owner-answers-protocol: the text is copied in when it is set, so it survives the
copying application exiting. The text area ends exactly on a page boundary and
readers load whole words, so a bad `len` cannot read outside the mapping.
`GtkWindow` maps Ctrl+C/X/V over the focused widget (`Widget.get_selected_text`,
`delete_selection`, `insert_text`; `Gtk.Entry` implements all three).

**Drag and drop.** A client starts a text drag with `Gdk.Window.begin_drag`,
which writes the payload into the clipboard block and sets `FLAG_DRAG_BEGIN`
(bit 2 of `flags`). The compositor then tracks the pointer, draws a ghost with
the payload's first characters, and on release delivers `EV_DROP` to the window
under the pointer (p1/p2 = window-local logical coordinates). The receiving
client reads the text from the clipboard block, so a drop costs one event and no
copy. `GtkWindow` exposes it as the `drop_received (x, y)` signal.

**Notifications.** The client writes a one-line text and bumps `notify seq`; the
compositor shows a toast under the top bar for four seconds. The client never
waits for it, so a busy or paused display server costs a dropped toast and never
a frozen application. `Gio.Notification` + `Gio.Application.send_notification`
are the toolkit side, and `GtkApplication` routes them through the active window.

**Application id.** A client publishes its `GApplication` id, which is what lets
the compositor and the launcher group windows by application instead of matching
titles (`Compositor.app_id_of`, `count_app`). `pcm4` exports
`X-PlanetOS-AppId` from a `.desktop` entry (deriving `org.planetos.<stem>` from
`Exec` when the key is absent) as `PLANET_APP_ID`, and a GTK client that did not
set an id picks it up at first show.

There is **one** transport: if the block cannot be allocated the window is not
created, instead of silently falling back to a file-proxy protocol. The old
`PLANET_WIN_FILE`/`PLANET_WIN_EV` transports (`flush_to_comp_file`,
`PWIN` headers, the event file, and the 16-slot in-process ring) are gone.

On the client side `Gtk` widgets queue damage rectangles
(`Widget.damage_box`/`gather_damage`): `GtkWindow.run` repaints and publishes the
accumulated rectangles (at most four), and falls back to a full repaint whenever
an input handler reports a change without damage, so a missed damage call costs
speed but never correctness.

There is no requirement of compatibility with existing graphical applications, and therefore there is no restriction that pushes towards a foreign toolkit.
