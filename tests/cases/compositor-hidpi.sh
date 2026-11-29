# HiDPI end to end: the compositor allocates the client surface at 2x (two
# 1440x920 planes, ~10.6 MiB, above the old 4 MiB per-call and 8 MiB mapping
# ceilings), the client lays out in logical pixels and publishes device-pixel
# damage, and the compositor downsamples when it composites. Typed keys drive
# the client's input path, which sleeps on the shared wake word.
compositor --scale 2 --ext saturn.elf --keys abcd --frames 400
ls /tmp
