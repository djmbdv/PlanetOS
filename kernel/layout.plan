// Fixed low-memory layout of the kernel's non-compiler-placed structures.
//
// Everything below 0x200000 is hand-partitioned: the bootstrapper builds its
// page tables there before paging is on, and the kernel keeps its byte buffers
// in the same window. planc cannot place byte buffers in .bss (it has no
// arrays, only scalar globals), so those structures keep physical addresses;
// what changes here is that the partition is declared once instead of being
// spread over ten files as independent magic numbers.
//
// Two checks consume this table:
//   * tools/check_layout.py parses it at build time and fails the build when a
//     region leaves the window, when two regions overlap, when the produced
//     image reaches into the window, or when an address that only exists as a
//     literal inside an asm body drifts away from its constant.
//   * KernelLayout.verify () walks the same regions at boot and refuses to run
//     on a broken table. Regions are declared in ascending address order, so a
//     single cursor proves both the ordering and the disjointness.
//
// Constants below derive dependent addresses via compile-time const folding.

namespace Planet.Kernel {

    public sealed class KernelLayout : Object {
        // Address just past the last region checked by verify (), kept as a static
        // field so the walk needs no table: the language has no arrays to hold one.
        private static int layout_cursor = 0;
        // Window start (boot page tables) and end (past the FXSAVE area).
        public const int WINDOW_BASE = 0x100000;

        // The boot stack lives in [STACK_LIMIT, STACK_TOP) and grows down from
        // STACK_TOP, so nothing else may be placed above WINDOW_END.
        public const int STACK_TOP = 0x200000;
        public const int STACK_LIMIT = 0x1F0000;

        // Pmm starts handing out frames at RESERVED_END: it has to stay above
        // the window or the bitmap itself would become allocatable.
        public const int RESERVED_END = 0x600000;

        // planc --freestanding loads the image here and it grows upwards, away
        // from everything in the window.
        public const int IMAGE_BASE = 0x400000;

        // Shared-memory window: SYS_MAP_SHARED mirrors a block a task already
        // owns to a kernel-chosen virtual address in here, so no program has to
        // know (or be compiled for) the physical address of its surfaces.
        public const int SHARED_WINDOW_BASE = 0x30000000;
        public const int SHARED_WINDOW_SIZE = 0x04000000; // 64 MiB per task
        public const int SHARED_WINDOW_END = SHARED_WINDOW_BASE + SHARED_WINDOW_SIZE;
        public const int SHARED_WINDOW_PAGES = SHARED_WINDOW_SIZE / 0x1000;

        // Kernel MMIO window (model A', docs/10 §5.3): 512 MiB of 2 MiB slots
        // at PML4[384] PDPT[0], disjoint from user VA and the direct map.
        public const uint64 MMIO_WINDOW_BASE = 0xFFFFC00000000000;
        public const uint64 MMIO_WINDOW_SIZE = 0x20000000; // 512 MiB (256 x 2 MiB)

        // Non-contiguous user VA arena (HW-02, docs/10 §5.3-5.4): 240 MiB in
        // [0x2100_0000, 0x3000_0000), disjoint from low images/dlibs (< 32 MiB)
        // and SHARED_WINDOW_BASE (0x3000_0000), keeping bits 30..31 clear.
        public const int USER_ARENA_BASE = 0x21000000;
        public const int USER_ARENA_SIZE = 0x0F000000;
        public const int USER_ARENA_END = USER_ARENA_BASE + USER_ARENA_SIZE;
        // Fixed virtual base for per-process user stacks (below USER_ARENA_BASE)
        // so physical stack frames from ZONE_LOW (>= 1 GiB) still map into
        // pdpt[0] and stay below USER_LIMIT.
        public const int USER_STACK_BASE = 0x20000000;
        // One bit per window page, per task: each task has its own page tables,
        // so two tasks can mirror different blocks at the same address. Without
        // the bitmap the window had to be indexed by the block's own offset in
        // the frame pool, which left every block above ~70 MiB with nowhere to
        // go, so SYS_MAP_SHARED failed for them.
        public const int SHARED_MIRROR_TASKS = 32;      // matches TCB_TABLE
        public const int SHARED_MIRROR_WORDS = SHARED_WINDOW_PAGES / 32;

        // Every user image is linked here, so a program builds once and runs
        // from the shell or from the compositor without a per-binary base.
        // planc keeps the image below the .dlib window (0x1800000); the kernel
        // only has to know the floor.
        public const int USER_IMAGE_BASE = 0x800000;

        // --- boot asm owns these (addresses appear as literals) ------------
        public const int PAGE_TABLES = WINDOW_BASE;   // PML4 / PDPT / PD / PD3
        public const int PAGE_TABLES_SIZE = 0x4000;
        public const int PDPT = PAGE_TABLES + 0x1000;
        public const int PD = PAGE_TABLES + 0x2000;   // 2 MiB PD entries the Vmm splits
        public const int PD3 = PAGE_TABLES + 0x3000;  // Fb framebuffer PD
        public const int GDT = PAGE_TABLES + PAGE_TABLES_SIZE;
        // Not GDT+0x40: the 64-bit TSS descriptor is 16 bytes at GDT+0x38, so a
        // GDTR there overwrote its upper half and gave the TSS a garbage base.
        // `ltr` accepts that happily; the first interrupt taken from ring 3 then
        // reads rsp0 through the bad base, raises #GP, #DF and triple faults
        // (measured: TR base 0x104000004f00104100, docs/10 §5.11).
        public const int GDTR = GDT + 0x50;
        public const int TSS = GDT + 0x100;
        public const int TSS_RSP0 = TSS + 4;          // kernel rsp0, rewritten per exec
        public const int GDT_TSS_SIZE = 0x200;
        public const int IDT = 0x105000;
        public const int IDT_SIZE = 0x1000;
        public const int TICK = IDT + IDT_SIZE;       // Hal.tick counter
        public const int IDTR = TICK + 0x10;
        public const int CPUID_BUF = TICK + 0x20;     // cpuid vendor scratch
        public const int CPU_VARS_SIZE = 0x40;
        public const int MB_INFO = TICK + CPU_VARS_SIZE; // boot asm stores the EBX pointer here
        public const int MB_INFO_SIZE = 0x8;

        // --- PS/2 input rings ---------------------------------------------
        public const int KB_RING = 0x106100;          // 64 scancodes, mask 63
        public const int KB_RING_SIZE = 0x40;
        public const int KB_HEAD = KB_RING + KB_RING_SIZE;
        public const int KB_TAIL = KB_HEAD + 8;
        public const int KB_POS_SIZE = 0x10;
        public const int MOUSE_RING = 0x106300;       // 256 bytes, mask 255
        public const int MOUSE_RING_SIZE = 0x100;
        public const int MOUSE_HEAD = MOUSE_RING + MOUSE_RING_SIZE;
        public const int MOUSE_TAIL = MOUSE_HEAD + 8;
        public const int MOUSE_POS_SIZE = 0x10;

        // --- nested SYS_EXEC bookkeeping ----------------------------------
        // 32 bytes per level: saved rsp, cr3 and rsp0. The guard in
        // ElfLoader.exec_from_xfs keeps the level count inside this region.
        public const int EXEC_SLOTS = 0x106200;
        public const int EXEC_SLOT_SIZE = 0x20;
        public const int EXEC_MAX_DEPTH = 8;
        public const int EXEC_SLOTS_SIZE = EXEC_SLOT_SIZE * EXEC_MAX_DEPTH;

        // Byte buffer for SYS_READ_KEY when stdin is a ramfs file. It used to
        // sit at 0x106210, inside the first EXEC_SLOTS entry.
        public const int SYSCALL_SCRATCH = 0x106800;
        public const int SYSCALL_SCRATCH_SIZE = 0x10;

        // --- kernel tables -------------------------------------------------
        public const int FD_TABLE = 0x107000;      // 64 handles x 32 bytes
        public const int FD_TABLE_SIZE = 0x800;
        // Guarded user copy: state (0 idle, 1 active), saved rsp and rbp of the
        // copy frame. Written and read by the asm bodies in kernel/syscall.vala.
        public const int COPY_VARS = 0x107800;
        public const int COPY_VARS_SIZE = 0x18;
        public const int KLOG_RING = 0x108000;     // 128 records x 64 bytes
        public const int KLOG_RING_SIZE = 0x2000;
        // Staging buffer for SYS_READ / SYS_WRITE. It lives in the low window
        // because that window is present, as supervisor pages, in every user
        // CR3; a Pmm frame would not be mapped there.
        public const int IO_SCRATCH = 0x10A000;
        public const int IO_SCRATCH_SIZE = 0x4000; // 16 KiB
        public const int RAMFS_TABLE = 0x120000;   // 32 slots x 256 bytes
        public const int RAMFS_TABLE_SIZE = 0x2000;
        public const int SCHED_CUR = 0x123FF0;     // current tid
        public const int SCHED_ENABLED = SCHED_CUR + 8; // scheduler armed
        public const int SCHED_VARS_SIZE = 0x10;
        public const int TCB_TABLE = 0x124000;     // 32 tasks x 128 bytes
        public const int TCB_TABLE_SIZE = 0x1000;
        public const int FXSAVE_AREA = 0x125000;   // 32 tasks x 1024 bytes (XSAVE x87+SSE+AVX)
        public const int FXSAVE_AREA_SIZE = 0x8000;
        // Blocks handed to userland by SYS_ALLOC_PAGE and ELF segments, so the
        // Tasks allowed to map a grant, indexed by handle slot: 64 x 4 tids.
        // (Per-frame ownership moved to a Pmm-allocated table in R-40.)
        public const int GRANT_ACL = FXSAVE_AREA + FXSAVE_AREA_SIZE;
        public const int GRANT_ACL_SIZE = 0x400;
        // One bit per frame of the contiguous surface arena (see Pmm): 32 KiB of
        // bitmap covers 128 MiB of arena, which is more than the RAM cap.
        public const int SURFACE_ARENA_BITS = GRANT_ACL + GRANT_ACL_SIZE;
        public const int SURFACE_ARENA_BITS_SIZE = 0x1000;
        // Mirror bitmap for SYS_MAP_SHARED, one word per 32 window pages.
        public const int SHARED_MIRROR_BITS = SURFACE_ARENA_BITS + SURFACE_ARENA_BITS_SIZE;
        public const int SHARED_MIRROR_BITS_SIZE = SHARED_MIRROR_TASKS * SHARED_MIRROR_WORDS * 4;
        // AVAIL_LOW[32], AVAIL_HIGH[32], and FIB[32] live here (384 bytes).
        // The per-frame META array is placed dynamically in usable <1 GiB RAM
        // during Pmm.init () so it scales past 1 GiB without crowding the
        // low-memory window.
        public const int PMM_BITMAP = SHARED_MIRROR_BITS + SHARED_MIRROR_BITS_SIZE;
        public const int PMM_BITMAP_SIZE = 0x400;
        public const int WINDOW_END = PMM_BITMAP + PMM_BITMAP_SIZE;

        // --- legacy bootstrap stack used by ElfLoader.load_and_run --------
        public const int LEGACY_STACK = 0x1FE000;
        public const int LEGACY_ARGV = 0x1FE800;

        // Region identifiers, returned as 100 + id (out of order or
        // overlapping) or 200 + id (past WINDOW_END) by verify ().
        private const int R_PAGE_TABLES = 1;
        private const int R_GDT_TSS = 2;
        private const int R_IDT = 3;
        private const int R_CPU_VARS = 4;
        private const int R_MB_INFO = 5;
        private const int R_KB_RING = 6;
        private const int R_KB_POS = 7;
        private const int R_EXEC_SLOTS = 8;
        private const int R_MOUSE_RING = 9;
        private const int R_MOUSE_POS = 10;
        private const int R_SYSCALL_SCRATCH = 11;
        private const int R_FD_TABLE = 12;
        private const int R_KLOG_RING = 18;
        private const int R_COPY_VARS = 19;
        private const int R_IO_SCRATCH = 20;
        private const int R_PMM_BITMAP = 13;
        private const int R_RAMFS_TABLE = 14;
        private const int R_SCHED_VARS = 15;
        private const int R_TCB_TABLE = 16;
        private const int R_FXSAVE_AREA = 17;
        private const int R_GRANT_ACL = 22;
        private const int R_SURFACE_ARENA_BITS = 23;
        private const int R_SHARED_MIRROR_BITS = 24;

        private static int step (int id, int addr, int size) {
            if (size <= 0 || addr < layout_cursor)
                return 100 + id;
            if (addr + size > WINDOW_END)
                return 200 + id;
            layout_cursor = addr + size;
            return 0;
        }

        // 0 when the fixed regions are disjoint, ascending and inside the
        // window and the window itself stays clear of the boot stack, the PMM
        // and the kernel image.
        public static int verify () {
            layout_cursor = WINDOW_BASE;
            int r = step (R_PAGE_TABLES, PAGE_TABLES, PAGE_TABLES_SIZE);
            if (r != 0) return r;
            r = step (R_GDT_TSS, GDT, GDT_TSS_SIZE);
            if (r != 0) return r;
            r = step (R_IDT, IDT, IDT_SIZE);
            if (r != 0) return r;
            r = step (R_CPU_VARS, TICK, CPU_VARS_SIZE);
            if (r != 0) return r;
            r = step (R_MB_INFO, MB_INFO, MB_INFO_SIZE);
            if (r != 0) return r;
            r = step (R_KB_RING, KB_RING, KB_RING_SIZE);
            if (r != 0) return r;
            r = step (R_KB_POS, KB_HEAD, KB_POS_SIZE);
            if (r != 0) return r;
            r = step (R_EXEC_SLOTS, EXEC_SLOTS, EXEC_SLOTS_SIZE);
            if (r != 0) return r;
            r = step (R_MOUSE_RING, MOUSE_RING, MOUSE_RING_SIZE);
            if (r != 0) return r;
            r = step (R_MOUSE_POS, MOUSE_HEAD, MOUSE_POS_SIZE);
            if (r != 0) return r;
            r = step (R_SYSCALL_SCRATCH, SYSCALL_SCRATCH, SYSCALL_SCRATCH_SIZE);
            if (r != 0) return r;
            r = step (R_FD_TABLE, FD_TABLE, FD_TABLE_SIZE);
            if (r != 0) return r;
            r = step (R_COPY_VARS, COPY_VARS, COPY_VARS_SIZE);
            if (r != 0) return r;
            r = step (R_KLOG_RING, KLOG_RING, KLOG_RING_SIZE);
            if (r != 0) return r;
            r = step (R_IO_SCRATCH, IO_SCRATCH, IO_SCRATCH_SIZE);
            if (r != 0) return r;
            r = step (R_RAMFS_TABLE, RAMFS_TABLE, RAMFS_TABLE_SIZE);
            if (r != 0) return r;
            r = step (R_SCHED_VARS, SCHED_CUR, SCHED_VARS_SIZE);
            if (r != 0) return r;
            r = step (R_TCB_TABLE, TCB_TABLE, TCB_TABLE_SIZE);
            if (r != 0) return r;
            r = step (R_FXSAVE_AREA, FXSAVE_AREA, FXSAVE_AREA_SIZE);
            if (r != 0) return r;
            r = step (R_GRANT_ACL, GRANT_ACL, GRANT_ACL_SIZE);
            if (r != 0) return r;
            r = step (R_SURFACE_ARENA_BITS, SURFACE_ARENA_BITS, SURFACE_ARENA_BITS_SIZE);
            if (r != 0) return r;
            r = step (R_SHARED_MIRROR_BITS, SHARED_MIRROR_BITS, SHARED_MIRROR_BITS_SIZE);
            if (r != 0) return r;
            r = step (R_PMM_BITMAP, PMM_BITMAP, PMM_BITMAP_SIZE);
            if (r != 0) return r;

            if (WINDOW_END > STACK_LIMIT)
                return 300; // the window would run into the boot stack
            if (WINDOW_BASE < PAGE_TABLES)
                return 301;
            if (RESERVED_END < WINDOW_END)
                return 302; // Pmm would hand out frames inside the window
            if (IMAGE_BASE < WINDOW_END)
                return 303; // the image grows into the window
            if (SHARED_WINDOW_BASE < 0x2000000 || SHARED_WINDOW_END > 0x40000000)
                return 304; // shared window overlaps low reserved/dlib or >1 GiB
            return 0;
        }
    }
}
