# DOOM on PlanetOS

[doomgeneric](https://github.com/ozkl/doomgeneric) translated to Plan with
`c2vala` and then maintained by hand; it compiles with `planc`. It boots on the
stock PlanetOS image, loads a WAD from XFS, renders with the software renderer
and presents through virtio-gpu.

```
[doom] init
[doom] D_DoomMain...
I_InitGraphics: framebuffer: RGBA: 8888, red_off: 16, green_off: 8, blue_off: 0
[doom] loop
[doom] frame 100 tic=130 free=232660
```

## Layout

| File | What it is |
| --- | --- |
| `upstream/` | doomgeneric sources (GPL-2.0, see `upstream/LICENSE`), unmodified |
| `doom.plan` | the port itself (c2vala output, ported and maintained by hand) |
| `doom_platform.plan` | hand-written backend: window, present, keys, zone stubs |
| `exclude.txt` | C files c2vala skipped in the original translation |
| `build.ps1`, `build.sh` | compile to `doom.elf` |

## Build

```powershell
.\run-qemu.ps1 -BuildOnly      # the SDK the port links against
.\ports\doom\build.ps1         # -> <msys64>\tmp\planetos-qemu\doom.elf
```

```sh
./run-qemu.sh --build-only     # the SDK the port links against
./ports/doom/build.sh          # -> /tmp/planetos-qemu/doom.elf
```

`build.ps1` compiles `doom.plan` directly, so it does not need `c2vala`.
`-Regenerate` is rejected: the port no longer matches c2vala's output, so
re-translating `upstream/` would discard the fixes. To take a new upstream file,
translate it with `c2vala` and port the result into `doom.plan` by hand.

`build.sh` links against the SDK named by `PLANETOS_OUT` and compiles with the
compiler named by `PLANC`, the same two overrides `run-qemu.sh` accepts, so the
port can be built against an image that a different compiler produced:

```sh
./run-qemu-self.sh --build-only                        # SDK from planc-planc
PLANC=$PWD/planc/build/planc-self ./ports/doom/build.sh # same compiler, same SDK
```

## Run

`freedoom1.wad` is not in the repository (28 MB). Any Doom IWAD works; for the
free one:

```sh
curl -LO https://github.com/freedoom/freedoom/releases/download/v0.13.0/freedoom-0.13.0.zip
unzip freedoom-0.13.0.zip freedoom1.wad
```

Then add it to the image and let the launcher type the command:

```powershell
.\run-qemu.ps1 -Headless -Add doom.elf,freedoom1.wad `
    -Run 'doom.elf -iwad /freedoom1.wad' -RunSeconds 60
```

```sh
./run-qemu.sh --headless --add=doom.elf --add=freedoom1.wad \
    --run='doom.elf -iwad /freedoom1.wad' --run-seconds=60
```

Without `-Run`, boot normally, put the WAD in the image with `-Add`, and type
`doom.elf -iwad /freedoom1.wad` at the shell.

## How the port works

`doomgeneric` asks the backend for a frame buffer, a present call, a clock and
key events; `doom_platform.plan` provides those and stubs the rest:

* **Frames** — `I_VideoBuffer` (320x200 indices) is expanded into
  `DG_ScreenBuffer` (640x480 ARGB) by building one 640-pixel scanline per source
  row and copying it into one or two destination rows: 2x across, 6/5x down, so
  the 4:3 picture Doom was drawn for is not stretched by the square pixels. It
  is then handed to the window with `present_argb32`. When the window content is
  exactly 640x480 (the compositor sizes the doom window that way) the hand-off
  is a single linear blit.
* **Zone** — `Z_Malloc` returns a planc array; `Z_Free` is a no-op because the
  runtime frees by refcount, and `W_CacheLumpNum` caches each lump once.
* **Sound/music/joystick/wipes** — built with `-D PLANETOS_NOSOUND` and stubbed.
* **Keys** — `DG_GetKey` maps GDK keyvals to Doom key codes (arrows, use, fire,
  run, enter, escape).

## Port notes

The translator emits valid Plan, but doomgeneric relies on C idioms that have
to be expressed differently. The ones that matter for correctness:

* byte views of structs (`patch_t`, `post_t`) are `T.at (buf, off)` objects, so
  advancing through a picture is `(post_t *)((byte *)p + n)` re-based on the
  same buffer instead of a copy;
* `p = buffer + i + j` keeps the buffer plus an offset (`_off_p`), so drawing a
  patch no longer duplicates half a screen per call;
* `p->field[i]` on an inline array (`patch_t.columnofs`) uses the generated
  `field_at (i)` accessor: the property would materialise the whole lump;
* `ylookup[y]` becomes `int[] ylookup_off` so the renderer writes into
  `I_VideoBuffer` instead of a per-row copy;
* `R_GetColumn` returns the texture buffer and hands the offset back in
  `_off_rget`;
* a few constructs c2vala cannot express yet (a table of pointers to globals,
  `sha1sum` arrays, savegame-only initialisers) are rewritten locally;
* loops that rely on a C `char *` terminator (`messageString[start] != '\0'`,
  the savegame description scan) test the string/array length instead, because
  planc strings and arrays are bounds-checked and have no trailing NUL slot to
  read;
* **text is `string`, bytes are `uint8[]`.** Wherever the C original only moves
  text around the port keeps a `string` and uses its methods (`has_suffix`,
  `has_prefix`, `strip`, `substring`, `index_of`, `last_index_of`, `printf`)
  instead of a heap `char *`. So the command line (`myargv`), IWAD discovery,
  config/savegame paths, the message/chat strings, the window title and the
  banner are all `string`; `c_str_to_bytes` is confined to the lump-name
  parameters that are genuinely fixed-size byte fields (`W_CacheLumpName`,
  `R_FlatNumForName`, ...), which keep the `*Str` string variants where they
  exist;
* formatting is `"fmt".printf (...)` rather than `M_snprintf`: planc checks the
  format against the arguments at compile time, and the translated
  `M_vsnprintf` was a stub that produced empty strings, so every `M_snprintf`
  site was silently broken before;
* copies keep their semantics explicit: `M_StringCopy` puts a `string` into a
  byte buffer, `M_BufCopy` copies one byte buffer into another
  (lump names, chat lines, save slots) and `M_BufToStr` reads a NUL-terminated
  field out of a byte buffer. None of them cast a buffer view to `string`;
* no redundant `(int)` casts: an identifier that is already `int` (or an
  integer literal) is used directly; the remaining casts are enum-to-index
  conversions inside array subscripts, which planc requires;
* `thinker.owner_mobj` holds the `mobj_s` of a mobj thinker, and
  `thinker.owner` the special thinker object, so `P_RunThinkers` does not need
  an invalid cast;
* the lookup tables that ship as data in `upstream/tables.c` (64 KiB of
  `.rodata`) are generated in `R_InitTables()` instead. `finesine` and
  `finetangent` come out bit-identical to the C tables (six near-integer
  entries are pinned where a 1993 libm differs from a modern one), and
  `tantoangle` differs by at most 16 units of 2^32, below every consumer's
  quantization.

## Performance notes

The port is built with `-O2`: the register allocator plus the bounds-check
elimination that planc now also runs at `-O1`. In a headless QEMU run of the same
wall-clock window this gives **175-200 frames / ~165 game tics** at `-O2` against
`~150 frames / 147 tics` at `-O1` (the renderer keeps up with the 35 Hz game
clock at `-O2` and drops frames at `-O1`). Before packed 16-bit arrays and the
`-O1` bounds-check work, `-O1` managed 75 frames in the same window.

The port never calls `resize`: c2vala turns `malloc`/`realloc` into `new T[n]`,
which is the cheapest growth pattern (one allocation, no copies). A `resize` per
frame would cost ~157 µs for a 64 KB buffer, because `resize` always allocates a
new block and copies every element.

Element packing is what makes the buffers cheap: `uint8[]` is one byte per
element and `int16[]` two, so a 320x200 screen is 64 KB plus a 16-byte header and
DOOM's `int16` tables are a quarter of the 8-byte slot size. Both widths are
indexed directly by the register allocator (`movzx`/`movsx` loads and 8/16-bit
stores), and the bounds checks are hoisted out of the canonical `for` loops, so
the byte loops in the rasteriser no longer pay a check per pixel. What remains is
the software rasteriser itself and QEMU's TCG, which emulates every instruction.
Sound, music and wipes are not implemented, and the attract-mode demo takes a
long time to appear at these frame rates.
