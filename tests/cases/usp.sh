# F1 (docs/10 §5.10): a user address space must contain the kernel, or the first
# syscall from a user task faults. The kernel builds one at boot, switches to it
# and keeps printing there: the print itself is the test, because the code, the
# stack, the console buffers and the framebuffer all have to be reachable.
#
# `high` counts the kernel PML4 entries above slot 0 that were cloned: 0 under
# Multiboot1 (the kernel sits in the low window) and 1+ under Limine (the
# higher-half image). The harness boots with -kernel, so 0 is the expected value.
usp:on-user-cr3=1
usp:ok=1
!fault:
