# 10 — Hardware roadmap (from QEMU to real hardware)

Status: **proposal**. This document sets the order of work so that PlanetOS
stops depending on the hardware QEMU fabricates for it and boots on a physical
machine. It does not change any invariant in [README §2](../README.md#2-invariants);
the tensions that arise are resolved with new decisions (D-16…D-19), not by
reinterpreting the existing ones.

## 1. Goal and exit criteria

Goal of the full cycle: **a USB image that boots via UEFI, displays its console
on the framebuffer, detects the real RAM and disk, mounts a filesystem, accepts
a USB keyboard, and reaches the shell; `exit` powers off via ACPI**, without
`-kernel`, without virtio, without BGA, and without assuming 1 GiB of contiguous
RAM.

Each phase is considered closed when its acceptance criteria (§4–§10) pass in
**QEMU with the equivalent device model** and on the reference machine from §14.
The rule from [06](06-verification.md) still applies: what is not measured does
not exist. R-22 already warns that QEMU hides hardware bugs, so no phase is
closed in the emulator alone.

## 2. Priority order

| # | Phase | Why here | Depends on |
|---|---|---|---|
| 0 | **Observability enablers** (UEFI bootloader, framebuffer console, minimal ACPI, CPU check) | Not a product feature: without seeing output and being able to read `RSDP`, no other phase can be debugged on a laptop without COM1 | — |
| 1 | **Full memory map and end of the contiguous RAM assumption** | Everything else allocates memory: drivers, modules, surfaces. If `Pmm` lies about memory, every later phase fails intermittently | F0 |
| 2 | **Block: AHCI/NVMe + partition tables** | Without a disk there is no installable system or module swap; real boot needs to read the partition chosen by the firmware | F1 |
| 3 | **USB: xHCI + HID + MSC and FAT32/exFAT** | A laptop has no real PS/2 and no IDE-mode ATA. FAT32 is needed anyway to mount the firmware ESP | F1, F2 (MSC reuses the block layer) |
| 4 | **Driver loading and live kernel updates without reboot** | Requires dedicated virtual memory (F1), storage for modules (F2), and AP startup for quiesce/IPI | F1, F2 |
| 5 | **Graphics** | The compositor is already software-rendered: only the scanout target changes. Real acceleration is its own project | F1, F2 |
| 6 | **Audio** | Last by dependency: needs validated DMA, timers, and, for USB Audio, F3 | F1, F2, F3 |

The order 1→2→3→4→5→6 is both the requested sequence and the one that avoids
rework: F1 relocates the VA windows that F2–F6 will use; F2 provides the block
layer that F3 extends; F4 needs F1 to map module text and F2 to read it.

**CPU premise:** **x86-64-v3** is assumed (AVX2, BMI1/2, FMA, MOVBE, `ABM`).
That turns the use of AVX2 in `Fb.copy_fast` and `mathlib.dlib` into a valid
design decision rather than a bug; what is still missing is **checking** the
level at boot and refusing with a clear message instead of dying with `#UD`
(HW-04). Consequence of the premise: machines older than Haswell/Excavator are
out of support (D-20, R-47).

## 3. Starting point: blocking assumptions

| Assumption | Where it lives | What breaks on real hardware |
|---|---|---|
| `mem_upper` from Multiboot1, no memory map | `Pmm.init` ([kernel/pmm.vala](../kernel/pmm.vala)) | Ignores holes (`0xC0000000..0x100000000`), MMIO, and firmware regions |
| 1 GiB cap (`MAX_BYTES`) | [kernel/pmm.vala](../kernel/pmm.vala) | Metadata is 2 bytes per frame in a fixed window: 64 GiB would require a 32 MiB bitmap |
| Contiguous RAM starting at `RESERVED_END` | `Pmm.add_free_range`, `reserve_arena` | A real E820 map has 5–15 holes; the 32 MiB arena may not exist |
| Fixed low window `0x100000…` | [kernel/layout.vala](../kernel/layout.vala) | It is not reserved in the map: firmware may use that region |
| 1 GiB identity map | [planetrt/boot_mb2.vala](../planetrt/boot_mb2.vala) | RAM above 1 GiB is unreachable; `MAX_SPLIT_ADDR` = 1 GiB in `Vmm` |
| Shared window at `0x30000000` | `KernelLayout.SHARED_WINDOW_BASE` | Falls inside the identity map and inside physical RAM on any machine with ≥ 768 MiB |
| MMIO only in `0xC0000000..0xFFFFFFFF` | `Vmm.map_mmio_2m` (requires `PDPT[3]`) | A 64-bit BAR above 4 GiB cannot be mapped |
| Framebuffer = BGA/Bochs in PD3 | [kernel/fb.vala](../kernel/fb.vala) | There is no BGA; firmware hands off the framebuffer via GOP/VBE with its own *pitch* |
| Unconditional AVX2 in `Fb.copy_fast`, without checking `CPUID` | [kernel/fb.vala](../kernel/fb.vala) | Valid with x86-64-v3, but an older CPU dies with `#UD` instead of refusing with a message (HW-04) |
| 8259 PIC + 100 Hz PIT | [kernel/cpu.vala](../kernel/cpu.vala) | Without MADT/IOAPIC real IRQ routing is different; MSIs use fixed `0xFEE00000` |
| ATA PIO at `0x1F0` | [kernel/ata.vala](../kernel/ata.vala) | A laptop exposes AHCI or NVMe; IDE mode is deprecated |
| XFS at disk LBA 0 | [kernel/xfs.vala](../kernel/xfs.vala), [tools/mkdisk.py](../tools/mkdisk.py) | A real disk has GPT; the superblock is not at byte 0 |
| PCI via `0xCF8`, bus 0, `dev 0..31` | `fb.vala`, `virtio_*.vala` | Without ECAM, devices behind bridges or on bus > 0 are invisible, and functions are not enumerated |
| PS/2 as the only input | [kernel/keyboard.vala](../kernel/keyboard.vala) | USB keyboards and I2C touchpads do not go through the i8042 |
| `exit` ends with `hlt` | [kernel/syscall.vala](../kernel/syscall.vala) | There is no S5 poweroff or ACPI reset |
| Logs only on COM1 | [planetrt/serial.vala](../planetrt/serial.vala) | A laptop has no serial port |

> [docs/04-kernel.md](04-kernel.md) describes Limine, higher-half, ACPI/IOAPIC,
> and a full memory map; the actual code does none of that. For this roadmap
> the code is the source of truth: 04 is updated as each phase lands.

## 4. Phase 0 — observability enablers

Adds no product functionality; makes the following phases measurable.

1. **Bootable medium.** Multiboot2 via Limine (UEFI + BIOS), keeping `-kernel`
   intact so `tests/qemu.py` does not break: `planc --boot=limine` (`_start`
   entry point, image ≥ `0xffffffff80000000`), `.data` in `[AsmBody]` for the
   request block, `tools/mkfat32.py` for the ESP, and `run-uefi.ps1` to boot it
   under OVMF.
2. **Framebuffer console from the first line.** `print`, `panic`, and `Klog`
   write to the bootloader's framebuffer using the existing rasterizer
   ([kernel/console_font.vala](../kernel/console_font.vala)); COM1 output
   remains as a secondary channel when a UART is present.
3. **Minimal ACPI:** `RSDP` → `XSDT` → `FADT` (reset/S5), `MADT` (LAPIC/IOAPIC),
   `MCFG` (ECAM), `HPET`. Needed in F1 (reserving tables), F2 (IRQ routing), and
   F4 (hotplug).
4. **CPU verification (x86-64-v3).** Check `CPUID` (AVX2, BMI1/2, FMA, MOVBE,
   `ABM`) before executing vector code and, if anything is missing, print the
   model and detected level and halt. `Fb.copy_fast` and `mathlib.dlib` may use
   AVX2 without branches; what cannot be missing is the diagnostic.
5. **Persistent log:** dump `Klog` to a file (ESP or data partition) on `panic`
   to diagnose reboots.

**Acceptance.** The image boots via UEFI in OVMF and on real hardware, prints
version + ACPI summary on the framebuffer, and `panic` leaves a readable trace
without COM1.

### 4.1 Implementation status

| Item | Status | Verification |
|---|---|---|
| 4. CPU verification (HW-04) | **done and verified in QEMU**: `Hal.report_cpu_level` prints `cpu:v3=…` on serial and screen, and the kernel halts with a diagnostic if anything is missing | `-cpu max` → `cpu:v3=1 …` and full boot (exit 1 from `isa-debug-exit`); `-cpu Nehalem` → `cpu:v3=0 …` + `cpu:unsupported … (D-20); halting` and halt without `#UD`; with `-kernel` and via UEFI; `cpu` case in `tests/cases/` |
| 1. UEFI bootable medium | **done and verified**: `planc --boot=limine` links the kernel in the higher half, [planetrt/boot_limine.vala](../planetrt/boot_limine.vala) is the 64-bit entry point, [tools/mkfat32.py](../tools/mkfat32.py) builds the ESP, and [run-uefi.ps1](../run-uefi.ps1) boots under OVMF | `.\run-uefi.ps1` reaches `kernel:ok` with `exit=1`; the Multiboot1 path stays green (same `cpu:v3=1`, `acpi:ok=1`, `kernel:ok`) |
| 2. Framebuffer console from the first line | **done and verified**: [kernel/fbcon.vala](../kernel/fbcon.vala) renders the same `print` stream onto the firmware framebuffer (existing 10x20 font, real `pitch`, scrolling, ESC) and `__planet_console_write` calls it after COM1. 64-bit addresses because the framebuffer may live in identity (<1 GiB), in the MMIO window, or in HHDM | `fbcon:ok=1 cols=128 rows=40 lit=168 hhdm=1` with `limine:fb=1280x800 pitch=5120`; the self-test counts lit pixels, so "it drew something" is a number |
| 3. Minimal ACPI | **done and verified**: `kernel/acpi.vala` gets the RSDP from Limine's `rsdp_request` (UEFI has no EBDA) or searches the EBDA and `0xE0000..0xFFFFF`, walks XSDT/RSDT, and publishes FADT (`FACP`), MADT (`APIC`), MCFG, HPET, LAPIC, IOAPIC, and ISOs. 64-bit addresses: identity below 1 GiB, HHDM above | `-M pc`: `acpi:ok=1 tables=4 … lapic_ok=1`; `-M q35`: `mcfg=1 ecam_ok=1`; **UEFI**: `acpi:ok=1 tables=6 fadt=1 madt=1 mcfg=1 hpet=1 ioapics=1 isos=5 lapic_ok=1 ecam_ok=1 reset_sup=1` |
| 5. Persistent log | pending: needs ESP (F3) or partition (F2) | — |

### 4.2 What it took to boot via UEFI (measured)

The Limine entry point exposed seven assumptions from the Multiboot1 path; each
showed up as a concrete failure in QEMU:

1. **`lgdt` does not reload CS.** Limine enters with `CS=0x28` and `SS=0x30`,
   and our GDT placed the TSS at `0x28`: the first `iretq` from an IRQ failed
   with `#GP(0x28)`. The TSS moves to `0x38`, and `0x28`/`0x30` keep code/data
   copies for the bootloader.
2. **IDT with 32-bit addresses.** `addr_isr_*` returned `int`, so in the higher
   half the gates pointed to `0x0000000080000xxx`: the first timer tick caused
   `#PF` and then `#DF`. They now return `uint64`.
3. **The "kernel CR3" is not a constant.** `Pmm` switched to
   `KernelLayout.PAGE_TABLES` (0x100000) for zero/poison; under Limine that PML4
   is empty. `Vmm.capture_kernel_cr3 ()` saves the real CR3 and the kernel
   compares against `Vmm.kernel_cr3 ()`.
4. **IOAPIC inherited from firmware.** OVMF leaves lines routed through the
   IOAPIC; `Hal.mask_ioapics ()` masks all 24 entries before `sti`.
5. **Garbage `MB_INFO`.** Without Multiboot1, `Pmm.init` read an invalid
   pointer; the Limine entry sets it to 0.
6. **The framebuffer address arrives biased by HHDM.** Limine returns
   `hhdm + phys` (measured: `fb_pa_mb` was `hhdm+0x80000000`), so writing to it
   as a physical address caused a non-canonical `#GP`. The entry normalizes it
   by subtracting HHDM and `Fbcon` reapplies it (`hhdm=1`).
7. **A fatal fault was interrupted by the timer.** `fault_dispatch` stayed in
   `hlt` with IF=1; IRQ0 fired and its `iretq` returned onto a stack the stub
   had already realigned, producing a storm of `nested fault`. Both fatal exits
   disable interrupts before halting.

Two limits of this milestone, which belong to F1:

- ACPI tables are read with 64-bit addresses: identity below 1 GiB and HHDM
  above, and the RSDP is requested from Limine because UEFI has no EBDA. Before
  the fix, UEFI boot reported `acpi:ok=0 tables=0`.
- `Vmm.create_user_space` clones only the low window, not the kernel PML4: under
  Limine a process would not have the kernel mapped. That is why this milestone
  reaches `kernel:ok` but not the shell.

Two rules that came out of measuring the parser:

- **`Acpi.init ()` runs before `Vmm.init ()`**: the EBDA pointer lives at
  `0x40E`, inside page 0, which `Vmm.init` intentionally unmaps. Calling it
  afterward produced `#PF cr2=0x40e` on the first test.
- **The parser no longer has a 1 GiB ceiling.** Previously it only read up to
  `IDENT_LIMIT` (the reach of the entry identity map); with `-m 2048M` the
  tables sit above that (measured: RSDP at `0x7fb7e000`, in an ACPI region not
  covered by Limine's HHDM) and the kernel reported `acpi:ok=0 … skipped=1`
  instead of crashing, because `Acpi` checks the map before every read (§5.8).
  Our own direct map in §5.9 resolves this: today those same tables are read
  in identity and the report says `acpi:ok=1 … high=1` (the `high` field
  replaces the old `hhdm` and means "some table was above 1 GiB").
- On-disk signatures are not the document acronyms: the fixed table is
  **`FACP`** and the APIC table is **`APIC`** (`FADT`/`MADT` are the names in
  the specification). Comparing against `FADT`/`MADT` gives `fadt=0 madt=0` even
  when the tables are present: that was the first measured defect.
- Measured baseline results (`-M <machine>,accel=tcg`): `pc`/512M and `pc`/1G →
  `ok=1 tables=4 fadt=1 madt=1 mcfg=0 hpet=1 ioapics=1 isos=5 lapic_ok=1`;
  `q35`/1G → `tables=5 mcfg=1 ecam_ok=1 reset_sup=1`; `pc`/8G →
  `acpi:ok=0 tables=0` (tables above 1 GiB) and boot continues to `kernel:ok`.
- **Measurement trap on Windows:** bare `-accel tcg` is overridden by the
  default machine and boot ends up using WHPX, which intermittently returned
  zero for `CPUID` leaf 1 ECX (`cpu:v3` alternating between boots). The
  accelerator must be placed on the machine (`-M pc,accel=tcg`), which is what
  `tests/qemu.py` now uses. With that, 6 consecutive boots gave the same
  result.

Console status: `print` writes to COM1 and, when firmware provided a
framebuffer, also to it ([kernel/fbcon.vala](../kernel/fbcon.vala) via
`__planet_console_tap`); `Vga` remains the text path for Multiboot1 boot. On a
machine without a serial port, what appears on screen is the same `print`
stream.

## 5. Phase 1 — full memory map and end of contiguity

### 5.1 Map source

- A single memory-map interpreter: Multiboot2/Limine `mmap` (UEFI and BIOS) with
  fallback to E820 when booting via Multiboot1. Entries normalized to
  `{base, length, type}` with types RAM / reserved / ACPI-reclaimable / NVS /
  MMIO.
- `Pmm.init` stops reading `mem_upper` and walks the map: usable RAM is the sum
  of the `RAM` spans, not an interval `[0, mem_upper]`.

### 5.2 Four layout options

There are three address spaces that today are conflated into one: **physical**,
**kernel VA**, and **user VA**. Each option answers "where is the 64-bit
boundary?". The real constraint is that today every kernel address is a 32-bit
`int` (`mmio_read32(int addr)`, `KernelLayout` as literals, `invoke_syscall`
with 32-bit pointers in [05 §2](05-userland-and-abi.md)), so any option must
state what changes type and what does not.

#### A — Full higher half (64-bit physical and both VAs)

```
0x0000_0000_0000_0000–0x0000_003F_FFFF_FFFF  256 GiB  user VA (PML4[0..255])
0xFFFF_8000_0000_0000 +                               direct HHDM map (phys + K), up to max physical address in map
0xFFFF_C000_0000_0000–0xFFFF_C01F_FFFF_FFFF  512 MiB  MMIO window (2 MiB slots, above HHDM)
0xFFFF_C020_0000_0000–0xFFFF_C11F_FFFF_FFFF    4 GiB  per-task shared window
0xFFFF_FFFF_8000_0000–0xFFFF_FFFF_FFFF_FFFF    2 GiB  kernel image (RX/R/RW)
```

- **Pros:** 256 GiB of user VA, no walls or windows for 64-bit BARs.
- **Cons:** user pointers become 64-bit, so `ArgsSys`/`invoke_syscall`, image
  bases (today `0x800000` and `0x1800000`), and **all userland must be
  recompiled**.
- **When:** when an app needs more than 4 GiB of VA or a 64-bit FFI.

#### A′ — Higher half with 32-bit user VA (recommended)

Same kernel map as A, but the lower half is limited to the first 4 GiB and
preserves the current userland layout:

```
0x0000_0000_0000_0000–0x0000_0000_FFFF_FFFF    4 GiB  user VA (current ABI: 0x8 MiB images, 0x18 MiB .dlib, surface arena above)
0xFFFF_8000_0000_0000 +                               direct HHDM map (up to max physical address in map)
0xFFFF_C000_0000_0000–0xFFFF_C01F_FFFF_FFFF  512 MiB  slotted MMIO window
0xFFFF_C020_0000_0000–0xFFFF_C11F_FFFF_FFFF    4 GiB  per-task shared window
0xFFFF_FFFF_8000_0000–0xFFFF_FFFF_FFFF_FFFF    2 GiB  kernel image
```

- **Pros:** full RAM and BARs above 4 GiB without touching the ABI or
  recompiling `init/shell/pcm4/compositor`; user `int` remains valid and
  `SYS_ALLOC_PAGE` only changes *which* VA it returns, not the type.
- **Cons:** `uint64` in HAL, `Pmm`, `Vmm`, `Fb`, and driver BAR variables;
  absolute literals in `[AsmBody]` switch to `movabs` once they no longer fit
  in 32 bits; `check_layout.py` learns 64-bit constants.
- **When:** now. It is the useful destination without ABI debt.

#### B — Pure 32-bit windows (everything `int`, capped RAM)

```
0x0000_0000–0x000F_FFFF   1 MiB   BIOS/EBDA/VGA hole (never mapped)
0x0010_0000–0x00FF_FFFF  15 MiB   fixed boot window + kernel image
0x0100_0000–0x3FFF_FFFF  ~1 GiB   RAM identity map (RAM_CAP)
0x4000_0000–0x7FFF_FFFF   1 GiB   slotted MMIO window
0x8000_0000–0xBFFF_FFFF   1 GiB   per-task shared window
0xC000_0000–0xFFFF_FFFF   1 GiB   user VA (images, heap, stacks, surfaces)
```

- **Pros:** smallest possible diff; no types change; can be done in days and is
  easy to audit with `check_layout.py` as-is.
- **Cons:** explicit `RAM_CAP` (1 GiB, or 2 GiB by sacrificing user VA); RAM
  above it is lost or needs a *bounce* window; two large BARs compete for the
  MMIO window; the 4 GiB wall remains forever.
- **When:** only if the goal were "boot and demo", not as a destination.

#### C — No direct map: frame → VA on demand

`Pmm` hands out frames; `Vmm.map_frame` maps them into a VA *arena* and unmaps
them on free. No identity map, no HHDM.

- **Pros:** aliasing disappears by construction: using a freed frame is a `#PF`,
  not a silent write; uncapped RAM; trivial 64-bit MMIO and DMA.
- **Cons:** every RAM access requests a VA (performance and TLB); IRQs cannot
  allocate VAs, so per-CPU pre-mapped scratch is required; the kernel cannot
  store physical addresses as pointers, which rewrites the style of all driver
  code.
- **When:** never in full; yes as a **debug mode** (`--strict-frames`) that
  unmaps freed frames so a *use-after-free* blows up immediately.

| Criterion | A | **A′** | B | C |
|---|---|---|---|---|
| Usable RAM | all | all | ≤ 2 GiB | all |
| BAR > 4 GiB (framebuffer) | yes | yes | only inside 1 GiB window | yes |
| User VA | 256 GiB | 4 GiB (current ABI) | 1 GiB | entire lower half |
| 64-bit physical addresses | yes | yes | no | yes |
| Changes syscall ABI | **yes** | no | no | no |
| Recompile userland | **yes** | no | no | no |
| Implementation cost | high | medium | low | high |
| Possible aliasing bugs | no | no | **yes** | no |
| Safe in IRQs without prep | yes | yes | yes | **no** |
| Wasted work if migrating later | no | — | yes | — |

**Recommendation:** **A′ now**, with C available as a debug mode and A as an
extension when user VA runs short (F4 with large modules or F5 with multi-plane
4K surfaces). B is only justified if hardware support is needed in weeks and
throwing away the layout later is acceptable.

**Decided: A′** (D-21). This roadmap is implemented on the map in §5.3; A and C
remain extensions and B is discarded.

### 5.3 Chosen model (A′, decided in D-21): what changes and what does not

| Region | Contents | Replaces |
|---|---|---|
| `HHDM + phys` | direct map of all RAM, including `Pmm` frames | 1 GiB identity map in `boot_mb2.vala` |
| `0xFFFF_FFFF_8000_0000` | kernel image (`.text` RX, `.rodata` R, `.data/.bss` RW) | `IMAGE_BASE = 0x400000` |
| `0xFFFF_C000_0000_0000` | refcounted 2 MiB-slot MMIO window | fixed `PDPT[3]` in `Vmm.map_mmio_2m` |
| `0xFFFF_C020_0000_0000` | per-task shared window with current bitmap | `SHARED_WINDOW_BASE = 0x30000000` |
| `0x8 MiB … 0x1FFF_FFFF` | unchanged user VA (images, `.dlib`, heap) | — |
| arena `0x4000_0000…0xFFFF_FFFF` | surfaces and buffers currently returned by `SYS_ALLOC_PAGE` as identity | identity `map_user_4k(addr)` |

Types that change (**physical and kernel VA**): `mmio_*`, `port_*`, `pci_cfg_*`,
`rdmsr64`/`wrmsr64` primitives, `Fb`, `Pmm` (frame → `phys` via `frame << 12` in
64-bit), `Vmm` page-table walks, and each driver's BAR variable.

What does **not** change: `invoke_syscall`/`SYS_*` (32-bit user pointers),
`ArgsSys`, the `0x800000`/`0x1800000` bases, and the `.dlib` format.

Conventions that become mandatory:

- A single `phys_to_virt` / `virt_to_phys` pair (add/subtract `K`); no module
  ever writes `phys + 0xFFFF…` by hand again.
- Absolute literals in `[AsmBody]` (PS/2 rings, `TICK`, syscall table, boot
  tables) are written as `movabs` with the kernel VA; those that only exist
  before paging (PML4/PDPT/PD, boot stack) stay physical and are documented as
  such in `KernelLayout`.
- `KernelLayout` becomes `{phys: uint64, size}` and its accessors add `K`;
  `Pmm` indexes **frames** (`int`, covers 16 TiB) rather than bytes.
- `check_layout.py` compares in 64-bit, continues enforcing disjointness, and
  now also verifies that no kernel VA falls inside a reserved range of the map.

### 5.4 End of contiguity

- `alloc_contiguous` stops being the path for surfaces: a surface is a list of
  frames mapped contiguously in user VA inside the user window (`Vmm` gains
  `map_frames_va`). `SYS_ALLOC_PAGE`/`SYS_MAP_SHARED` keep their interface; what
  changes is that the VA is stable and the physical address no longer matters.
- The `Pmm.reserve_arena` arena (32 MiB contiguous at boot) becomes a region
  requested from the allocator when the map allows, or disappears once
  frame-based mapping makes it unnecessary. `docs/paging-analysis.md` defects 2
  and 5 are closed here.
- `reserve_arena`, `res_start/res_end` (8–16 MiB), `dlib` (24–32 MiB), and
  `RESERVED_END` become reservations derived from the map and layout, not
  constants.

### 5.5 Mandatory reservations

Firmware (E820 "reserved"), ACPI tables, `MCFG`/MMIO, ECAM, LAPIC/IOAPIC, the
bootloader itself and its structures (including any modules Limine loads in the
low window), the fixed low data window, the kernel image, the MMIO window
itself, and the stacks. `tools/check_layout.py` is extended: in addition to
window disjointness, it verifies that every declared region appears as reserved
in the boot map.

### 5.6 Fine-grained placement: what moves and why

The changes in §5.3 are the skeleton; these remove the remaining assumptions
that cause intermittent failures today:

1. **`Pmm` zones.** `DMA` (< 16 MiB, for devices that only address 32 bits),
   `normal` (< 4 GiB), and `high` (the rest). `alloc_frame(zone)` always returns
   a frame the requested device can address; without this, a 32-bit `PRDT`/`PRP`
   holding a high frame corrupts memory.
2. **Per-zone metadata.** Each zone keeps its frame bitmap at the start of the
   zone it describes; its size comes from the map. `PMM_BITMAP` (fixed `0x80200`)
   disappears, and with it the 1 GiB cap.
3. **Minimal fixed window.** Before paging, only PML4/PDPT/PD and the boot stack
   are needed; everything else (IDT, PS/2 rings, `TICK`, exec slots, fd table)
   is declared `{phys,size}` and accessed through `HHDM`. Once the compiler
   gains static buffers in `.bss`, the rest moves to symbols and `KernelLayout`
   becomes almost empty.
4. **Per-CPU `IO_SCRATCH`** (16 KiB each) instead of a global buffer in the low
   window: today two CPUs would copy through the same staging buffer.
5. **Dynamic `ALLOC_TABLE`.** The 4096-entry frame-ownership table is what R-40
   saw run out; it becomes a per-zone bitmap indexed by frame, with no slots.
6. **Dynamic stacks and TCBs.** `TCB_TABLE` (16) and `FXSAVE_AREA` (16) stop
   being fixed arrays; they are allocated with a limit and diagnostic, and each
   stack carries a guard page.
7. **Framebuffer.** Only the visible region is mapped into the MMIO window, with
   the real `pitch`; the double buffer lives in RAM and is mapped into user VA,
   never at a physical address.
8. **`.dlib` and surfaces in user VA.** The `0x1800000..0x2000000` window stops
   being a reserved physical hole: `.dlib` files are loaded *read-only* in user
   VA and surfaces come from the arena in §5.3. That lets `Pmm` use all low RAM
   without reserving 8 MiB for nothing.
9. **First MiB never mapped** (neither in kernel nor in user space): turns
   `NULL` and wild pointers into `#PF` right from boot. `0xB8000` only exists on
   the BIOS/`-vga std` path.

### 5.7 TLB and foreign address spaces

`map_user_*` on a `cr3` that is not the current one needs a TLB *shootdown*
(IPI in F4) or a documented CR3 reload; today it only executes `invlpg` when CR3
matches (`docs/paging-analysis.md`, defect 4).

### 5.8 Slice 1: the allocator feeds from the real map (measured)

`Pmm` no longer invents RAM from `mem_upper`: [kernel/memmap.vala](../kernel/memmap.vala)
normalizes the map from both boot paths and [kernel/pmm.vala](../kernel/pmm.vala)
builds the free-frame list by walking it.

- **UEFI (Limine `memmap`).** `MemMap.set_response` saves the response;
  `pmm:source=1`. With `-m 1024M` → `ram_mb=1022 total_frames=261702` and
  `pmm:free=237242` (≈926 MiB usable, vs. 1535 frames under the old contiguous
  model). With `-m 2048M` → `ram_mb=1024 total_frames=262144` because the
  `MAX_BYTES` cap is still 1 GiB: the frames above exist in the map but are not
  used yet (F1.4).
- **Multiboot1 (`mmap` from the info block).** `pmm:source=2`; with `-m 512M` →
  `ram_mb=511 total_frames=131040 pmm:free=117215`, with `-m 1024M` →
  `ram_mb=1023 total_frames=262112 pmm:free=248287`. If the block has no `mmap`
  (bit 6 clear), `Pmm` falls back to `mem_upper` and reports `source=0`.
- **Entry stride is not what the spec says.** Multiboot1 entries are documented
  as `{size, base, len, type}` with `size=20` and stride `size+4`; QEMU/SeaBIOS
  delivers 20 bytes per entry, so that stride read garbage
  (`size=2810351720595476`) and only the first entry was valid:
  `ram_mb=0 total_frames=159 pmm:free=0`, booting with no memory. `MemMap` now
  infers the stride from the data (`mb_step`): if the bytes at `+24` look like a
  valid `size`, it uses 24; otherwise 20.
- **Cuts applied by the allocator.** Each usable range is clipped to
  `[RESERVED_END, MAX_BYTES]` and has the two kernel-reserved windows subtracted
  (8–16 MiB for user images, 24–32 MiB for shared `.dlib`s) before entering the
  buddy lists; the 2-byte-per-frame bitmap still lives in
  `KernelLayout.PMM_BITMAP`. That the `.dlib` window had been leaking in was
  caught by comparison: without subtracting it, `pmm:free` was 119263 instead of
  117215 with `-m 512M`, i.e., 8 MiB too many in the pool.
- **Coverage above 1 GiB: the limit that motivated §5.9.** With `-m 2048M`
  under UEFI, firmware places the RSDP and tables at `0x7fb7e000`, above the
  1 GiB identity map and in an ACPI region that Limine's HHDM does not cover:
  the first attempt died with `#PF … cr2=0xffff80007fb7e014` in `acpi_rd8`. It
  was contained with `Acpi.readable`, which only accepts addresses inside the
  identity map or a map range, checked by every reader (`rd8`, `rd16`, `rd32`,
  `rd64`) before dereferencing (`acpi:ok=0 … skipped=1` instead of crashing).
  The direct map in §5.9 closes this completely: today that boot reports
  `acpi:ok=1 tables=6 … high=1`.

### 5.9 Custom direct map: identity over the whole map (measured)

[kernel/dmap.vala](../kernel/dmap.vala) walks the map **after** `Pmm.init` — it
needs frames for intermediate page tables — and **before** `Acpi.init`, filling
2 MiB pages for every region in the map at its own physical address, allocating
missing tables from `Pmm` and never overwriting a present entry (the low 1 GiB,
kernel image, and framebuffer MMIO window remain untouched).

**Identity rather than HHDM** was chosen for a measured reason, not aesthetics:
the pages describing the map are reached by physical address. Extending the
bootloader's HHDM subtree requires reading its tables, which live above 1 GiB,
through that same HHDM that does not cover all regions (probing gave `hhdm_1g=1
hhdm_2g=0` with the RSDP sitting right in the gap). Identity, by contrast, is
built from our own tables below 1 GiB, reachable without help. The bootloader's
HHDM is kept only for two things: reading Limine responses early on and reaching
the tables it created above.

Measured (`accel=tcg`):

| Boot | RAM | `dmap:` | `acpi:` |
|---|---|---|---|
| UEFI | 1 GiB | `pages=130 tables=1 top_mb=3840` | `ok=1 tables=6 … high=0` |
| UEFI | 2 GiB | `pages=642 tables=2 top_mb=3840` | `ok=1 tables=6 … high=1` |
| UEFI | 4 GiB | `pages=1666 tables=4 top_mb=6144` | `ok=1 tables=6 … high=1` |
| Multiboot1 | 512 MiB / 1 GiB | `pages=0 tables=0` (all below 1 GiB) | `ok=1 tables=4` |
| Multiboot1 | 2 GiB | `pages=512 tables=1 top_mb=2048` | `ok=1 tables=4 … high=1` |
| Multiboot1 | 4 GiB | `pages=1024 tables=2 top_mb=3072` | `ok=0 tables=0` |

`pages` counts newly added 2 MiB pages, `tables` counts allocated intermediate
tables (≈1 per GiB of RAM plus 1 per high PML4 entry). The two `Multiboot1`
cases at 512 MiB and 1 GiB show `pages=0` because the entry already mapped the
full identity region: the map adds nothing, exactly as it should.

Two limits that remain, and who owns them:

- **`MAX_BYTES` is still 1 GiB** (`total_frames=262144` with `-m 2048M`): frames
  above *can now be addressed*, but the 2-byte-per-frame bitmap does not fit in
  `PMM_BITMAP` (`0x80200`) for 4 GiB. Raising the ceiling requires
  moving/enlarging that window in `KernelLayout` — that is F1.4.
- **Multiboot1 with 4 GiB cannot find the RSDP**: its map lists 4 regions and
  firmware places the RSDP outside the EBDA and the `0xE0000..0xFFFFF` area we
  scan, so it reports `acpi:ok=0` and boot continues. This is a legacy
  limitation of the BIOS path, not of the direct map; the target path (UEFI)
  does find it.

Verification of both slices (all with `-cpu max`/`Haswell`, `accel=tcg`):
`python tests/qemu.py` → 26/27 in two consecutive runs, with a different case
failing each time (`binary-ext`, `directories`, `c2plan`): all three are shell
cases and also fail in isolation and on the tree without these changes, so it is
a race in the harness on this machine (the shell never reaches the prompt), not
a regression. `check_layout.py` stays clean (22 regions, image
`0x4000e8..0x4868d0`).

### 5.10 User address spaces with the kernel mapped inside (measured)

`Vmm.create_user_space` cloned only the low window: the new PML4 was left with
entry 0 and nothing else. Under Multiboot1 that was enough because the kernel
lives in that same window; under Limine it is not, because the image is in the
higher half (`PML4[511]`), and the frames `Pmm` hands out above 1 GiB were not
reachable from a user `CR3` either. The first `syscall` from a ring 3 task
died there.

Now [kernel/vmm.vala](../kernel/vmm.vala) also copies, with the user bit clear:

- entries `1..511` of the low PDPT (`KernelLayout.PDPT`), which are the direct
  map above 1 GiB built by Dmap (§5.9);
- **all** present entries of the kernel PML4 (`PML4[1..511]`): the image in
  the higher half and the HHDM mapped by the bootloader.

Those entries point to kernel tables and are shared: they are never freed in
`destroy_user_space`, and the low window remains private (copies of its tables
with the user bit clear, granted only by `map_user_*`).

**Boot proof, not faith.** `main` builds an address space, switches to it, and
keeps printing: `print` itself is the test, because reaching the console
requires kernel code, stack, buffers, and framebuffer (HHDM or identity).
Measured: `usp:on-user-cr3=1` and `usp:ok=1 kernel_reads=1 high=2` with UEFI at
1 GiB and 2 GiB (`high=2` = higher-half image + HHDM), and `high=0` with
Multiboot1, where the kernel was already in the low window. New `usp` case in
`tests/cases/`.

`run-uefi.ps1` gains `-Disk` and `-Machine`: with a data disk, the UEFI path
mounts XFS and reaches the same point as BIOS. The disk must be attached via ATA
(the driver and therefore XFS are PIIX IDE), so those runs use `-Machine pc` —
with `q35` there is no IDE and boot stops at `xfs:mounted=0`.

**The shell took longer, but the clone was not the cause.** With a disk, boot
reached `kernel:ok` and the shell did not print the prompt: in ring 3, at
`0x805229` (`banner.elf`'s entry point), `#GP(0)` occurred and its delivery
failed again (`check_exception old: 0xd new: 0xd`) → `#DF` → triple fault, with
no `[fault]` line because the handler never got to run. It reproduced the same
way on the tree without these changes and under Multiboot1 too: the culprit was
the TSS descriptor, in §5.11.

### 5.11 The TSS had a garbage base: GDTR overlapped its descriptor

`QEMU -d int` exposed it: the task register printed as
`TR =0038 4000004f00104100 …`, meaning the TSS — which lives at `0x104100` — was
described with a garbage base in its upper half.

[kernel/layout.vala](../kernel/layout.vala) had

```
GDT  = 0x104000
GDTR = GDT + 0x40     <-- right where the upper half of the TSS descriptor goes
TSS  = GDT + 0x100
```

and the 64-bit TSS descriptor takes **16 bytes**: `GDT+0x38..0x47`.
`Hal.init_gdt_tss` wrote the descriptor and then the GDTR (`GDT+0x40`, limit
`0x4F` + base `0x104000`), which overwrote those 8 bytes and left the TSS base
non-canonical. `ltr` accepts that descriptor without complaint, so the bug does
not appear until **the CPU reads `rsp0` to enter ring 0**, and that only
happens on the first exception or interrupt taken from ring 3: `#GP`, `#DF`,
triple fault. That is why the shell booted "almost always" and failed depending
on when the timer arrived: the race that made a different case fail on each
harness run.

Fix: `GDTR = GDT + 0x50` (free area; the TSS starts at `GDT+0x100`) and the
descriptor is written field by field with its upper half explicitly zero, with
no 64-bit folds on 32-bit constants (R-37). Verified with `-d int`:
`TR =0038 0000000000104100 00000067 …`.

**Measured result.** With the fix:

- `tests/qemu.py` → **28/28** (previously 26/27 and 27/28, with a different
  shell case failing on each run: it was this exact defect).
- UEFI with disk (`.\run-uefi.ps1 -Machine pc -Disk …`), 1 GiB and 2 GiB:
  reaches the banner and the `PlanetOS Shell v0.2 … 🪐 :` prompt, and waits for
  input. The UEFI path runs real user code in ring 3, with the kernel mapped by
  the clone from §5.10.

**Acceptance.**

- `-m 8G` (QEMU q35) reports ~2 M frames and `Pmm.free_frames` matches the map
  minus reservations; same for `-m 1G` (no regression).
- A 1280×720 surface is built from non-contiguous frames and the compositor
  draws it without a failed `surface-alloc`.
- Boot on hardware with the `0xC0000000..0x100000000` hole and with 16 GiB with
  no *page fault* or double allocation.
- No user, shared, or MMIO VA overlaps the direct map (collision test in
  `check_layout.py` + assertion in `KernelLayout.verify`).

## 6. Phase 2 — block: AHCI/NVMe and partition tables

### 6.1 Block layer

`BlockDev` (`read_sector`, `write_sector`, `count`, `flush`, `id`) with
implementations `Ata`, `VirtioBlk`, `Ahci`, `Nvme`, and later `UsbMsc`.
`Xfs.mount` stops calling `Ata` and takes a `BlockDev` with its partition
offset. Sector counters become 64-bit: today `Ata.init` computes
`(hi << 32) | lo`, which restriction R-37 truncates to 32 bits.

### 6.2 Real PCI enumeration

- `MCFG` → per-segment ECAM; fallback to `0xCF8` if there is no MCFG.
- Full bus/device/function scan, multifunction (`header type`), recursive
  PCI-PCI bridges, and 64-bit `BAR`s above 4 GiB assigned into the MMIO window
  from §5.3.
- A device table by class/vendor: AHCI (`0x01/0x06`), NVMe (`0x01/0x08`), xHCI
  (`0x0C/0x03`), HDA (`0x04/0x03`), network, GPU.

### 6.3 AHCI

ABAR (BAR5), `CAP/CAP2`, `GHC` (AE, IE), `PxCMD` ports (ST, FRE, CR, FR),
`PxCLB/PxCLBU/PxFB`, 32-header command list, 20-byte `H2D` FIS, `PRDT` with `I`
on the last entry, `PxCI`/`PxIS`/`PxIE`, MSI or MSI-X. `IDENTIFY DEVICE`,
`READ DMA EXT`/`WRITE DMA EXT` (48-bit), `FLUSH CACHE EXT`.

### 6.4 NVMe

`CAP`, `CC` (EN, CSS, IOSQES, IOCQES, MPS), `AQA`, `ASQ/ACQ`, `DOORBELL`, admin
and I/O queues, `Identify Controller/Namespace`, `Create I/O CQ/SQ`, `Read`/
`Write` (PRP1/PRP2 or PRP list), `Flush`, per-vector MSI-X, `CSTS.RDY`.

### 6.5 Partitions

- **GPT** (protective MBR at LBA 0, header at LBA 1, entries at LBA 2..33,
  header and table CRC32, backup at the end) and classic **MBR** as fallback.
- Discovery by `PARTUUID`, mounting of the `ESP` (FAT32, requires F3 for full
  read support) and of the data partition.
- `XFS`: two explicit paths — (a) our own deterministic formatter, the one the
  driver already understands, run by the installer; (b) reading real XFS v5
  (`mkfs.xfs`: CRC, multiple AGs, `dir3`). Option (a) is chosen for this phase
  and (b) is scheduled when reading foreign disks is needed. Mount by UUID and
  `read-only` by default until (b) exists.

### 6.6 Installer

Writes GPT, ESP (bootloader), data partition using our formatter, and the
`init/shell/planc/library/…` tree currently built by `tools/mkdisk.py`;
registers the UEFI boot entry. Does not touch disks without explicit
confirmation and writes the `PARTUUID` into the bootloader configuration.

**Acceptance.**

- QEMU q35 with NVMe and with AHCI (`ich9-ahci`) boots, mounts, and runs the
  full `system` case.
- A disk with GPT+ESP+data generated by the installer boots via UEFI.
- Sectors > 2 TiB (full LBA48, 4 TiB sparse image) are read without truncation.
- `xfs` mounts by `PARTUUID` and `Ata` continues working as a fallback.

## 7. Phase 3 — USB (xHCI, HID, MSC) and FAT32/exFAT

### 7.1 xHCI

`CAPLENGTH/HCIVERSION/HCSPARAMS1/2/HCCPARAMS1/DBOFF/RTSOFF`, `USBCMD`
(R/S, HCRST, INTE), `USBSTS` (HCH, EINT), `CONFIG`, `PORTSC` (CCS, CSC, PR, PLS,
speed), device slots (`SLOTID`, `DEVCTX`, `INPUT_CTX`), command ring (Enable
Slot, Address Device, Configure Endpoint, Reset Device), event ring, per-endpoint
transfer rings (normal/link TRB, `IOC`), control transfers on EP0
(`SETUP/DATA/STATUS`), and `ERST`.

### 7.2 HID

Configuration/interface/endpoint descriptors, `SET_PROTOCOL(Boot)` when present,
minimal HID report descriptor, keyboard (8-byte boot report) and mouse (3–5
bytes). PS/2 fallback is kept for machines with EC-emulated i8042.

### 7.3 MSC (USB mass storage)

`BOT`: `CBW` (31 bytes) → data → `CSW` (13 bytes); `READ(10)`, `WRITE(10)`,
`INQUIRY`, `TEST UNIT READY`, `REQUEST SENSE`, `READ CAPACITY(10/16)`. Exposed
as a `BlockDev` and plugged into the layer from §6.1. `UAS` is out of scope.

### 7.4 FAT32

BPB (`bytes/sector`, `sectors/cluster`, `reserved`, `num FATs`, `root cluster`,
`FSInfo`), 32-bit FAT table with `EOC`, 32-byte directory entries, UTF-16LE LFNs
with checksum, `cluster chain` validation, best-effort `fsinfo`. This phase is
not just for USB sticks: **the firmware ESP is FAT32**, and without FAT32 read
support there is no installable bootloader or persistent log in F0.

### 7.5 exFAT

`EXFAT` boot sector, `FAT offset/length`, `cluster heap`, `root directory
cluster`, `volume length`, `upcase table`, `allocation bitmap`, 32-byte
directory entries (`0x85` file, `0x81` stream extension, `0xC0` UTF-16 name),
contiguous allocation with `NoFatChain`. Implemented from the public
specification (Microsoft OSP); no third-party GPL code is copied (§7 of
[07](07-risks-and-decisions.md)).

### 7.6 Lifecycle

Mount/unmount by volume (`PARTUUID`/`label`), cache invalidation on removal
(detection via `CSC`/`PR`), and never write to the device without
`synchronize cache`.

**Acceptance.**

- QEMU `qemu-xhci` + `usb-kbd` + `usb-storage` (64 MiB FAT32 and exFAT images)
  boots, receives keystrokes, mounts `/mnt/usb`, reads and writes files, and
  unmounts without corruption.
- The installer reads and writes the real FAT32 ESP.
- On real hardware: USB keyboard and USB stick work; `chkdsk`/`fsck.fat` reports
  no errors on the volume after use.

## 8. Phase 4 — driver loading and live kernel updates without reboot

This phase collides head-on with written non-requirements
([00 §9](00-requirements.md)): *"Multiple object formats or dynamic linking:
one format, one linker, static"* and *"C-compatible ABI, `dlopen`, FFI"*. They
are not reinterpreted: this section defines **what** is allowed and under what
criteria, in three levels of increasing risk.

### 8.1 Level 1 — restartable userland drivers (recommended first)

This is the path compatible with the design: the kernel keeps MMIO/DMA/doorbell
and the logical driver lives in a process (`mercury`/`atlas`). "Loading a driver
without rebooting" = starting/restarting a service, which is already possible.
Requirements: D-15 (IOMMU) so the driver can touch its BAR without writing
foreign memory, and supervised restart (if the service dies, it is relaunched
and the kernel reclaims its resources via `release_allocs`). This covers
networking, USB audio, and, in the future, user-space GPU drivers.

### 8.2 Level 2 — loadable ring-0 modules (decision D-16)

Hot-loaded privileged code, **outside** the C/`dlopen` model:

- format: our own `ET_REL` that `planc` can already emit (TC-01/TC-03), loaded
  by an internal `ModuleLoader` that applies its own relocations (`planc`'s
  linker is reused as a library, not as an external process);
- versioned kernel ABI: `SYS_ABI_VERSION` (61) is extended with `KABI_VERSION`
  and a table of exported symbols with per-symbol versioning; a module with a
  mismatched ABI is rejected before executing code, just like the `.dlib` loader
  does today (`ensure_shared_dlib_ino` → *unsupported ABI version*);
- integrity: hash and toolchain signature (D-17), no `dlopen` and no FFI;
- lifecycle: `insmod`/`rmmod` with reference counting on *hooks* (IRQ, `Fuente`,
  `BlockDev`), module memory allocated and mapped RW→RX (W^X, KR-03); `rmmod`
  is rejected if live code, a registered IRQ, or in-flight DMA remains;
- concurrency: `insmod`/`rmmod` under quiesce (stop-the-world via IPI, requires
  F4.4) or under a documented temporary *big kernel lock*.

### 8.3 Level 3 — live kernel patching (decision D-18, research)

Changing already-loaded code without rebooting. Honest minimum scope: replacing
a complete function with another of the same signature, with all CPUs quiesced,
`CR0.WP` disabled only during the copy, `invlpg`/flush, and rollback if
`addr2line`/checksum fails. Patching of structs or semantics is not promised.
Preferred alternative once level 2 exists: **reincarnating the whole kernel**
(loading the new image and jumping to it with minimal serialized state) — far
simpler to reason about and test.

### 8.4 Hotplug and system updates

- PCIe hotplug via ACPI `_OSC` + `SHPC`/`PCIe PM` (F0 already has `FADT/MCFG`).
- USB hotplug already covered by F3 (`PORTSC.CSC`).
- Updates: two A/B slots on the data partition holding versioned kernel and
  `library/`; the bootloader picks the last one that passed boot
  (`boot-count`/`good`), with automatic rollback.

### 8.5 Prerequisites

Real SMP (AP startup via `INIT`/`SIPI`, per-CPU IDT/GDT/TSS/FXSAVE, IPIs, TLB
shootdown). Today the kernel runs on one CPU even though docs promise SMP:
without it, neither `rmmod` nor patching is safe.

**Acceptance.**

- Loading/unloading a test module 100 times in a row without leaking frames or
  IRQ slots; a second `rmmod` with a live IRQ returns an error, not a panic.
- A module with a mismatched `KABI_VERSION` is rejected with a diagnostic.
- Restarting the userland network driver (killing the process) leaves networking
  operational without rebooting.
- Live patching: a replaced function behaves differently and rollback restores
  it, with 4 CPUs and concurrent IRQ traffic.

## 9. Phase 5 — graphics

1. **Scanout from the bootloader.** Framebuffer with `base`, `width`, `height`,
   `pitch` (not `width*4`), `bpp`, `pixel format` (RGB/BGR). `Fb.info` publishes
   the real `pitch`; the compositor respects it.
2. **`Scanout` abstraction.** `present(rect, src)` implemented by GOP/BGA
   (software), GPU blitter, and eventually a hardware plane. `Fb` stops calling
   `bga_write`.
3. **Modes.** On BIOS, `VBE` `SET_MODE`; on UEFI, `GOP` with `SetMode` (or stay
   on the firmware mode). Backlight via ACPI (`_BCM`/`_BQC`) when available.
4. **Real acceleration (explicit scope).** A complete Intel/AMD/NVIDIA driver
   (modeset + memory + engines) is a larger project than everything above
   combined. Realistic order: (a) software scanout over GOP; (b) 2D *blit* via
   a copy engine if the hardware exposes it simply; (c) Vulkan on real hardware
   only if we decide to write our own ICD (D-13 remains open). Until then,
   `virtio-gpu`/Venus remains the QEMU testbed.
5. **Reference CPU:** x86-64-v3 is the minimum (premise from §2), so the vector
   path needs no branches; only the F0 boot check.

**Acceptance.** The compositor draws on real hardware in the firmware-provided
mode, without BGA or virtio, and with `pitch != width*4` on a panel that
requires it. The `graphics` case stays green in QEMU with `-vga std`.

## 10. Phase 6 — audio

1. **HDA** (Intel, class `0x04/0x03`): BAR0 `MMIO`, `GCAP/GCTL/STATESTS`,
   `CORB/RIRB` (or immediate commands in `ICOI/ICII/ICIS`), codec enumeration,
   widget graph (`AFG`, `DAC`, `ADC`, `PIN`, `MIX`), `SET_STREAM_FORMAT`, `BDL`
   (buffer descriptor list) per output stream, per-stream MSI.
2. **USB Audio** on top of F3 (class `0x01`, isochronous `OUT`, `SET_INTERFACE`,
   `sampling freq`), for USB headsets.
3. **I/O contract:** the device is "framed" ([08](08-io-data-path.md)):
   kernel-validated ring, mixing and format policy in userland.
4. **Timing:** pacing via `HPET`/TSC-deadline; without it there is audible
   *underrun*.

**Acceptance.** Plays a 48 kHz WAV with no *xrun* for 60 s, with software volume
control and without rebooting when switching devices.

## 11. Proposed new requirements

Added to [00](00-requirements.md) as section 10 when each phase starts; in the
meantime they live here with their verification.

| ID | Requirement | Phase | Verification |
|---|---|---|---|
| **HW-01** | The kernel MUST obtain memory from a bootloader memory map and MUST reserve firmware, ACPI, MMIO, bootloader, and its own structures | 1 | `/info/mem` matches the map; `check_layout.py` verifies reservations |
| **HW-02** | No user allocation MUST require physically contiguous frames | 1 | 1280×720 surface from scattered frames; no failed `surface-alloc` |
| **HW-03** | No user, shared, or MMIO VA MUST overlap the direct map | 1 | Boot assertion + collision test |
| **HW-04** | The kernel MUST check x86-64-v3 (`AVX2`, `BMI1/2`, `FMA`, `MOVBE`, `ABM`) at boot and MUST refuse to continue with a diagnostic if anything is missing | 0 | `-cpu Haswell` boots; `-cpu Nehalem` prints the rejection on the framebuffer and halts without `#UD` |
| **HW-05** | All disk access MUST go through `BlockDev` with a partition offset and 64-bit LBA | 2 | `system` case on GPT+NVMe and on GPT+AHCI |
| **HW-06** | The system MUST mount FAT32 and exFAT, and MUST read the ESP | 3 | Test volumes mounted and verified with `fsck` |
| **HW-07** | The system MUST enumerate PCI via ECAM with bridges and multifunction devices | 2 | Device behind a bridge visible |
| **HW-08** | Loading or unloading a module MUST be reversible without reboot and without leaks | 4 | 100 `insmod`/`rmmod` cycles |
| **HW-09** | A module with a mismatched KABI MUST be rejected before executing code | 4 | Negative test case |
| **HW-10** | `exit` and reboot MUST use ACPI (S5/reset) | 0 | Machine powers off and reboots from the shell |
| **HW-11** | The system MUST boot via UEFI from removable media | 0 | USB image on the reference machine |
| **HW-12** | Scanout MUST respect the firmware's `pitch` and pixel format | 5 | Panel with `pitch > width*4` renders correctly |
| **HW-13** | Every panic MUST leave a readable trace without COM1 | 0 | Triggered panic and log recovered after reboot |
| **HW-14** | Audio output MUST NOT depend on bounded spinning | 6 | 60 s with no `xrun` |

## 12. New risks and decisions

| ID | Risk / decision | Signal | Response |
|---|---|---|---|
| **R-42** | Firmware varies (GOP without a usable mode, broken ACPI, missing `MCFG`) and the same binary fails to boot on two similar machines | Works on one and not the other | "Diagnostic" mode: dump map, tables, and devices before initializing drivers; documented per-model fallbacks |
| **R-43** | Secure Boot blocks the bootloader | Firmware does not list the entry | Sign the loader (`shim`/MOK) or document disabling SB; never depend on SB being off |
| **R-44** | A buggy ring-0 module corrupts the kernel just like a monolithic kernel | `panic` on load/unload | Signatures, KABI, reference counting, and prefer level 1 (userland) |
| **R-45** | Live patching with IRQs in flight leaves a CPU executing freed code | Intermittent failure after patch | Mandatory IPI quiesce; without it, the function is not patched |
| **R-46** | Buggy exFAT/FAT32 writes corrupt the USB stick | `fsck` reports errors | Write only after `synchronize cache`; test on disposable volumes |
| **D-16** | Ring-0 modules: allowed as our own `ET_REL` with versioned KABI and signature; not as `dlopen`/FFI | — | Closed when `insmod`/`rmmod` pass HW-08/HW-09 and the audited symbol table shows no C |
| **D-17** | Module trust: toolchain signature + hash | — | Closed when a tampered module fails to load |
| **D-18** | Live patching scope: full function with rollback, or whole-kernel reincarnation | — | Closed when either path is green in extended HW-08 |
| **D-19** | On-disk data format: our own formatter vs real XFS v5 | — | Closed when the installer produces a volume mountable by the driver and readable by `xfs_db` (or declared as a custom format and documented) |
| **R-47** | The fleet includes pre-v3 CPUs and the system does not boot on them | Explicit rejection on screen | This is a support decision, not a bug: document the minimum (D-20) and offer a diagnostic binary that only reports the detected level |
| **D-20** | Minimum CPU: x86-64-v3 assumed, no SSE2 fallback path | — | Closed when HW-04 passes in both directions (boots on v3, rejects with a message on v2) |
| **D-21** | Memory layout: option **A′** from §5.2 is adopted — 64-bit higher half for kernel and physical, 32-bit user VA with current ABI | — | Closed when HW-01, HW-02, and HW-03 are green at `-m 8G` and `-m 16G`, with no regression at `-m 1G` |

## 13. Amendments to existing documents

| Document | Change |
|---|---|
| [00](00-requirements.md) | New section 10 with HW-01…HW-14 as each phase starts; §9 gains the explicit D-16 exception and the D-20 CPU minimum |
| [04](04-kernel.md) | 2.1 changes Limine from "used" to "used starting in F0"; 3.3 adds IOAPIC/ECAM; 4 adds real memory map and HHDM; 5 adds HPET/TSC; 6 adds SMP |
| [05](05-userland-and-abi.md) | User VA window (§5.3) and `KABI_VERSION` alongside `SYS_ABI_VERSION` |
| [06](06-verification.md) | New cases: `memmap`, `ahci`, `nvme`, `gpt`, `usb`, `fat32`, `exfat`, `module`, `scanout`, `audio` |
| [07](07-risks-and-decisions.md) | R-42…R-46 and D-16…D-19 |
| [08](08-io-data-path.md) | `BlockDev` as the common block contract; audio as a "framed" device: ring in kernel, mixing in userland |
| [paging-analysis.md](paging-analysis.md) | Defects 2, 4, and 5 close in F1; defect 1 (buffers in `.bss`) still depends on the compiler |

## 14. Reference hardware matrix

| Axis | Minimum supported | Target | Test |
|---|---|---|---|
| Firmware | BIOS+CSM or UEFI | UEFI without CSM | USB image on both |
| CPU | x86-64-v3 (AVX2, BMI1/2, FMA, MOVBE, ABM) | same, no vector branches | `-cpu Haswell` and `-cpu max` |
| Unsupported CPU | — | rejection with diagnostic, never `#UD` | `-cpu Nehalem` (HW-04) |
| RAM | 1 GiB | 16 GiB with holes | `-m 1G`, `-m 8G`, `-m 16G` |
| Disk | AHCI SATA | NVMe | q35 + `ich9-ahci` / `nvme` |
| Video | Linear GOP | GPU with 2D blit | OVMF, panel with unusual `pitch` |
| Input | PS/2 (if EC present) | xHCI + HID | `usb-kbd`, `usb-tablet` |
| Network | — | Intel `e1000e`/`igb` or Realtek `r8169` | P2, does not block exit |
| Audio | — | HDA or USB Audio | `ich9-intel-hda`, `usb-audio` |

## 15. Suggested order of work

| Milestone | Contents | Unblocks |
|---|---|---|
| M-0 | Multiboot2/UEFI + framebuffer console + minimal ACPI + CPU dispatch + persistent panic | Measuring everything else |
| M-1 | Real map, HHDM, VA windows, end of contiguity, verified reservations | Drivers and modules on a sound base |
| M-2 | `BlockDev` + ECAM/bridges + AHCI + NVMe + GPT + installer | Installable system |
| M-3 | xHCI + HID + MSC + FAT32 (ESP) + exFAT | Usable laptop and USB install |
| M-4 | SMP/IPI → ring-0 modules (D-16/D-17) → patching or reincarnation (D-18) | Updating drivers and kernel without reboot |
| M-5 | `Scanout` via GOP and firmware mode | Desktop on real hardware |
| M-6 | HDA and/or USB Audio | Multimedia |

Each milestone gets its case in `tests/cases/` and its row in §11; a milestone
without a test case is not marked done ([VE-06](00-requirements.md)).

## 16. Out of scope for this roadmap

Wi-Fi (firmware + WPA supplicant), Bluetooth, suspend to RAM, full IOMMU beyond
what D-15 requires, full 3D GPU drivers, and any form of Linux binary
compatibility. Scheduled after M-6 or when a phase genuinely needs them.

## 17. Current work-in-progress status

Summary of integrated progress and remaining items after the first tests on a
real UEFI laptop (16 GiB RAM, `ecam=1`, `nvme=1`, `xhci=2`, `s5=1`):

- **Completed and verified in QEMU (`acpi`, `system`, `exec`, `fault`, `run-uefi.ps1 -Mem 8192M`):**
  - **F1.4 (`layout.vala`, `dmap.vala`, `pmm.vala`):** removed the 1 GiB cap, dynamic `META` in `<1 GiB`, `ZONE_LOW`/`ZONE_HIGH`, `alloc_frame64`/`free_frame64`, and 64-bit read/write in `Dmap`.
  - **HW-02 / VA windows (`vmm.vala`, `syscall.vala`, `elf_loader.vala`, `saturn.plan`):** `MMIO_WINDOW_BASE` (`0xFFFFC00000000000`), user arena (`USER_ARENA_BASE = 0x21000000..0x30000000`), fixed user stack (`USER_STACK_BASE = 0x20000000`), and on-demand table creation in `ensure_pt_in_pd` for `user_dir`.
  - **HW-10 (`acpi.vala`, `syscall.vala`, `shell.plan`):** `_S5_` parser in DSDT, `RESET_REG` in FADT, `Acpi.poweroff`/`reset` (`SYS_POWER`), and `poweroff`/`reboot` commands.
  - **Partial Phase 2 (`pci.vala`, `blockdev.vala`, `ata.vala`, `xfs.vala`):** PCI enumeration via ECAM with recursive bridges and 64-bit BARs, `BlockDev`/`PartBlockDev` abstraction, LBA48 `AtaBlockDev`, and `Xfs.mount_dev`.
  - **Real UEFI boot + `MemBlockDev` (`boot_limine.vala`, `limine.vala`, `main.vala`, `sched.vala`, `mouse.vala`, `cpu.vala`, `keyboard.vala`, `serial.vala`):** loading `disk.img` as a Limine module into `MemBlockDev` when no IDE/ATA disk is present, clearing scheduler state at boot, guards against `0xFF` reads without UART/PS2 (`serial_rx_ready`, `serial_try_read`, `ps2_drain`, `Mouse.init`), and adjusting `user_range_ok` for kernel pointers in `ZONE_LOW` (`<= 0x80000000`).
  - **Compiler (`planc/src/codegen.vala`):** fix for `@(uint64[] ...)` to preserve `ElemLayout.SLOT`.
- **Remaining to close real hardware:**
  - **M-2:** AHCI / NVMe drivers and GPT on top of `BlockDev` for persistent storage without relying on `disk.img` in RAM.
  - **M-3:** xHCI + HID (USB keyboard/mouse) and FAT32/exFAT support to read from the real USB drive.
  - **M-5:** `DisplayBackend` backend on top of UEFI GOP (`FbCon`) in `kernel/fb.vala` to enable the compositor (`saturn`) and graphical apps (`doom`) on real hardware.
