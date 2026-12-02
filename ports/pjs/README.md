# PJS — PlanetOS JavaScript Engine

A clean-room JavaScript engine written natively in **Plan** for **PlanetOS**, inspired by QuickJS's bytecode/atom architecture and built on PlanetOS `GLib` (`HashTable`, `Regex`, `Math`, `StringBuilder`, `MainLoop`).

Target specification: **ECMAScript 2016 (ES7)** — see [SPEC_ES7.md](SPEC_ES7.md).

## Building

First ensure the PlanetOS SDK library is built:
```sh
./run-qemu.sh --build-only
```

Then build `pjs.elf`:
```sh
bash ports/pjs/build.sh
```

Output binary: `/tmp/planetos-qemu/pjs.elf`.
