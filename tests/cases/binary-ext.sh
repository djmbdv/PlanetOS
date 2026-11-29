# Binary extension: `.b` is the canonical PlanetOS executable extension. A bare
# name resolves to name.b (then name.elf for artifacts not yet renamed), and the
# file itself is a normal ELF64 ET_EXEC.
plan_demo
exec plan_demo.b
ls /
