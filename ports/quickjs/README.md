# QuickJS on PlanetOS

Port of [QuickJS](https://bellard.org/quickjs/) (`2026-06-04`) to Plan / PlanetOS,
initially translated with `tools/c2plan` (`-D__EMSCRIPTEN__` to disable computed
gotos / `DIRECT_DISPATCH`, atomics, and OS stack checks) and maintained by hand.

## Layout

| File | What it is |
| --- | --- |
| `types.plan` | Shared enums, structs/classes, delegates, globals, and `_c2v_*` helpers (`namespace QuickJS`) |
| `cutils.plan` | `cutils.h` / `cutils.c` utilities (`namespace QuickJS`) |
| `dtoa.plan` | `dtoa.c` number formatting/parsing (`namespace QuickJS`) |
| `libregexp.plan` | `libregexp.c` regex compiler & VM (`namespace QuickJS`) |
| `libunicode.plan` | `libunicode.c` Unicode tables & properties (`namespace QuickJS`) |
| `quickjs.plan` | `quickjs.c` JS engine core (`namespace QuickJS`) |
| `tables.plan` | Global built-in tables (`c2vala_init_globals`, `namespace QuickJS`) |
| `quickjs_platform.plan` | PlanetOS platform glue, missing runtime helpers, and `main` entry point |
| `build.sh` | Compiles `qjs.elf` with `planc --target=planetos` |

## Build

```sh
./run-qemu.sh --build-only
./ports/quickjs/build.sh
```
