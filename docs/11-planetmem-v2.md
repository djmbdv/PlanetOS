# PlanetMem v2 — Hybrid Memory Architecture Proposal

Status: **All Phases (A–D) complete**.

This document records the design for evolving PlanetOS's memory subsystem by
combining ideas from:

1. **TraCT** (*Disaggregated LLM Serving with CXL Shared Memory KV Cache at
   Rack-Scale*, VTechWorks): pointer-free/offset-based shared object
   directories, software-managed visibility protocols, and two-tier
   coordination across coherence domains without global atomics.
2. **The Constellation Project (CARAT)**: compiler-, runtime-, and
   kernel-cooperative memory management leveraging PlanetOS's full-stack
   control over `planc`, `planetrt`, `kernel/`, and `user/compositor/`.

---

## 1. Current Baseline & Lessons Learned

During compositor and `pweb` hardening, two real defects exposed the limits
of the current layout:

- **Mixed address domains in `owner_table_base`**: `owner_slot_of(addr)`
  treated any address `>= USER_ARENA_BASE (0x21000000)` as a virtual arena
  address and rejected `>= USER_ARENA_END (0x3C000000)`. On 1 GiB RAM QEMU
  boots, the PMM contiguous surface arena sits at `0x3D4E0000..0x3F4E0000`,
  causing `pmm:alloc_track_full` and `Sys.grant` failures when launching
  large clients like `pweb` (`1024×680`).
- **Contiguous-only surface allocations**: `Sys.alloc_pages(n)` requires an
  unbroken run of physical frames. Fragmentation can cause OOM even when
  most of RAM is free, and forces a fixed 32 MiB contiguous arena
  (`ARENA_WANT = 8192`).
- **Fixed-frame retirement grace**: `wm.plan` retires old resize blocks after
  `RETIRE_GRACE = 120` frames rather than on a client-confirmed epoch.
- **Coarse leak observability**: `SYS_MEM_STATS` (83) tracks global PMM
  counters (`alloc_ops`, `free_ops`, `min_free`, `double_free`,
  `invalid_free`), without yet breaking down active physical vs. virtual
  arena ownership, live grants, or denied cross-process accesses.

---

## 2. Target Architecture (4 Pillars)

### Pillar A — Strict Address-Domain Separation
- **`PhysOwnerTable`**: indexed exclusively by `phys >> 12` (`uint64`),
  covering low and `ZONE_HIGH` frames without colliding with virtual user
  ranges.
- **`VirtSpace` (per-`CR3` VMAs)**: tracks `(va_start, len, perms, kind,
  backing_obj_id)` so protection (`R/W/X`, `NX`, user vs. supervisor) is
  enforced directly from page metadata.
- **Longer-term encoding**: pack `map_refcount` and `subsystem_tag` alongside
  the 4 KiB-aligned `owner_cr3` (or in a parallel compact table).

### Pillar B — Pointer-Free `MemObject` & Epoch Reclamation (TraCT-inspired)
- Introduce an opaque kernel `MemObject` (id, byte size, page list, mapping
  `refcount`, epoch).
- Shared headers (`SharedSurface`, `SharedSelection`, IPC rings) store only
  **relative offsets** and **epoch numbers**, never raw physical or virtual
  addresses.
- Reclaim retired resize blocks when the client advances `client_epoch` and
  `refcount == 0`, replacing `RETIRE_GRACE = 120`.

### Pillar C — Scatter-Gather Virtual Allocations
- `SYS_ALLOC_PAGE` already backs `[USER_ARENA_BASE, USER_ARENA_END)` with
  **non-contiguous** physical frames (`Vmm.map_frames_va`, including
  rollback on partial OOM).
- All kernel domain checks (`release_owned_pages`, `SYS_FREE_PAGE`,
  `SYS_GRANT`, `SYS_MAP_SHARED`) now use `in_user_arena(addr)` so high-low
  physical frames (`>= USER_ARENA_END`) are never misclassified as arena
  virtual addresses.
- Reserve the contiguous PMM arena exclusively for hardware DMA
  (VirtIO-GPU, HDA, NVMe, e1000).

### Pillar D — Compiler–Runtime–Kernel Cooperation (CARAT-inspired)
- Use `planc`'s `[NoAlloc]` and `--strict-ownership` to enforce that IRQ/IPC
  hot paths do not allocate or leak shared-region references.
- Attach lightweight subsystem tags (`TAG_KERNEL`, `TAG_COMPOSITOR`,
  `TAG_SURFACE`, `TAG_GRANT`, `TAG_IPC`, `TAG_DMA`) surfaced via
  `SYS_MEM_STATS` and `top.elf`.

---

## 3. Incremental Roadmap

| Phase | Scope | Status |
| :--- | :--- | :--- |
| **Phase A** | Separate physical vs. arena slot helpers, add ownership/grant/security telemetry to `SYS_MEM_STATS` (83) and `top.elf` (backwards-compatible 64B / 96B ABI). | **Done** |
| **Phase B** | `in_user_arena` domain guard audit across `release_owned_pages`, `SYS_FREE_PAGE`, `SYS_GRANT`, `SYS_MAP_SHARED`; verified scatter-gather rollback in `Vmm.map_frames_va`. | **Done** |
| **Phase C** | Explicit epoch fields (`OFF_EPOCH`/`OFF_EPOCH_ACK`) in `SharedSurface`; client acknowledges new epoch right after `apply_configure()`, compositor reclaims retired blocks immediately on epoch ack (keeping `RETIRE_GRACE` only as stalled-client fallback). | **Done** |
| **Phase D** | Desktop **Task Manager** (`Kind.SYSMON`) in Start Menu displaying live `SYS_MEM_STATS` (96B), ownership/grants/denied counters, `SHM` epoch reclamation stats, and running process list (`SYS_PROC_INFO`). | **Done** |

---

## 4. References

1. **TraCT — *Disaggregated LLM Serving with CXL Shared Memory KV Cache at Rack-Scale*** (Virginia Tech, VTechWorks):
   - https://vtechworks.lib.vt.edu/items/8facd7f3-67eb-46e4-82bc-95395de06350
   - Relevant ideas: pointer-free / offset-based shared object directories, software-managed cache coherence/visibility across domains without global atomics, and two-tier coordination protocols.
2. **The Constellation Project — *CARAT: A Case for Virtual Memory through Compiler- and Runtime-Based Address Translation*** (and related Constellation Project research):
   - https://constellation-project.net/papers/faculty-index.pdf *(provided by user; direct PDF was not publicly indexed during drafting)*
   - https://constellation-project.net
   - Relevant ideas: compiler-, runtime-, and kernel-cooperative memory management, flexible allocation/protection granularity, and software-assisted tracking to reduce reliance on hardware TLB/page-walk overhead.
3. **PlanetOS internal references**:
   - [docs/paging-analysis.md](paging-analysis.md) — baseline analysis of PlanetOS identity mapping, layout verification, and `USER_ARENA` design.
   - [docs/planc/memory-safety.md](planc/memory-safety.md) — `planc` ownership, borrow-tracking, and `--strict-ownership` guarantees.
   - [SECURITY-REVIEW.md](../SECURITY-REVIEW.md) — memory-safety audit of `planc` runtime and allocator hardening.
