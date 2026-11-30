# HW-04 / D-20: the kernel states its x86-64-v3 verdict on the serial console
# before it runs any vector code. The harness boots with -cpu max, which meets
# the level, so the boot line must say v3=1 and the refusal line must not
# appear. Run `-cpu Nehalem` by hand to see the refusal path.
