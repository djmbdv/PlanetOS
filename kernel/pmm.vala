// Physical Memory Manager (PMM): Fibonacci Buddy System over 4 KiB frames (TAOCP Vol. 1, Sec. 2.5).
//
// Metadata lives in the KernelLayout.PMM_BITMAP window (0x130000..0x151000):
//   +0x0000..+0x1FFFF: META[0..65535] (16 bits per frame: free, is_root, order, lbc)
//   +0x20000..+0x2005F: AVAIL[0..25]  (32-bit head frame index per Fibonacci order, -1 = empty)
//   +0x20100..+0x20167: FIB[0..25]    (32-bit precomputed Fibonacci block sizes in 4 KiB pages)
// Doubly-linked free-list pointers (next, prev) are stored in the first 8 bytes of each free page.

namespace Planet.Kernel {

    [AsmBody(@"
        mov (%rdi), %eax
        ret
    ")]
    public extern int mmio_read32 (int addr);

    [AsmBody(@"
        mov %esi, (%rdi)
        ret
    ")]
    public extern void mmio_write32 (int addr, int val);

    [AsmBody(@"
        # zero_page(phys_addr in rdi)
        mov %rdi, %rax
        mov $512, %rcx
        xor %rdx, %rdx
    _zp_loop:
        mov %rdx, (%rax)
        add $8, %rax
        dec %rcx
        jnz _zp_loop
        ret
    ")]
    public extern void zero_page_4k (int phys_addr);

    // Fills a freed 4 KiB page with 0xAA poison pattern to catch use-after-free.
    // Precondition: phys_addr is 4 KiB-aligned and mapped RW in the active CR3
    // (callers enter Vmm.kernel_cr3 () with IF=0 via cpu_irq_save).
    [AsmBody(@"
        # poison_page_4k(phys_addr in rdi) with 0xAA
        mov %rdi, %rax
        mov $512, %rcx
        mov $0xAAAAAAAAAAAAAAAA, %rdx
    _pp_loop:
        mov %rdx, (%rax)
        add $8, %rax
        dec %rcx
        jnz _pp_loop
        ret
    ")]
    public extern void poison_page_4k (int phys_addr);

    public sealed class Pmm : Object {
        private static int pmm_total_frames = 0;
        private static int pmm_free_count = 0;
        private static int pmm_double_free_count = 0;
        private static int pmm_ram_bytes = 0;
        private static int pmm_from_map = 0;
        private const int PAGE_SIZE = 4096;
        private const int MAX_BYTES = 0x40000000;  // 1 GiB cap (262144 frames)
        private const int MAX_FRAMES = MAX_BYTES / PAGE_SIZE;
        private const int MAX_ORDER = 29;          // F[28] = 317811 > 262144
        // 16 bits per frame: 2 bytes x MAX_FRAMES.
        private const int META_SIZE = MAX_FRAMES * 2;

        // Contiguous surface arena. A compositor surface is a flat pixel buffer
        // on both sides (the WM wraps it, the client maps it as one block), so it
        // has to be physically contiguous. The buddy allocator serves that only
        // while a large block is still free, and after a few windows are opened
        // and closed the biggest free block is well under a full-screen surface
        // (a maximized 1280x720 double buffer is ~6.5 MiB). A slice is therefore
        // set aside at boot, while the pool is still unfragmented, and handed out
        // from a bitmap with first-fit: four times smaller blocks never fail.
        private static int arena_start = 0;   // first arena frame
        private static int arena_pages = 0;   // frames in the arena, 0 = none
        private const int ARENA_BITS = KernelLayout.SURFACE_ARENA_BITS;
        // Largest slice worth taking: 32 MiB, which covers four maximized
        // windows with two planes each.
        private const int ARENA_WANT = 8192;
        private const int ARENA_MIN = 1024;

        private const int META_BASE = KernelLayout.PMM_BITMAP;
        private const int AVAIL_BASE = META_BASE + META_SIZE;
        private const int FIB_BASE = AVAIL_BASE + 0x100;

        // 16-bit META layout per frame:
        // bit 15: free (1 = head of free block, 0 = allocated or interior)
        // bit 14: is_root (1 = Zeckendorf root boundary, do not coalesce left past it)
        // bits 11..7: order (0..22)
        // bits 6..0:  lbc (Left-Buddy Count)
        private const int META_FREE = 0x8000;
        private const int META_ROOT = 0x4000;
        private const int NIL = 0; // frame 0 is always reserved (< RESERVED_END), safe 32-bit sentinel

        private static int read_meta (int frame) {
            int addr = META_BASE + (frame & ~1) * 2;
            int w = mmio_read32 (addr);
            if ((frame & 1) != 0)
                return (w >> 16) & 0xFFFF;
            return w & 0xFFFF;
        }

        private static void write_meta (int frame, int val) {
            int addr = META_BASE + (frame & ~1) * 2;
            int w = mmio_read32 (addr);
            if ((frame & 1) != 0)
                w = (w & 0xFFFF) | ((val & 0xFFFF) << 16);
            else
                w = (w & ~0xFFFF) | (val & 0xFFFF);
            mmio_write32 (addr, w);
        }

        private static int pack_meta (bool is_free, bool is_root, int order, int lbc) {
            int v = (order & 0x1F) << 7;
            v = v | (lbc & 0x7F);
            if (is_free)
                v = v | META_FREE;
            if (is_root)
                v = v | META_ROOT;
            return v;
        }

        private static bool meta_is_free (int m) { return (m & META_FREE) != 0; }
        private static bool meta_is_root (int m) { return (m & META_ROOT) != 0; }
        private static int meta_order (int m) { return (m >> 7) & 0x1F; }
        private static int meta_lbc (int m) { return m & 0x7F; }

        private static int fib_size (int order) {
            return mmio_read32 (FIB_BASE + order * 4);
        }

        private static int avail_head (int order) {
            return mmio_read32 (AVAIL_BASE + order * 4);
        }

        private static void set_avail_head (int order, int frame) {
            mmio_write32 (AVAIL_BASE + order * 4, frame);
        }

        // Frame zeroing, poisoning and free-list pointer updates are scratch accesses
        // to physical pages. A user CR3 may have those pages unmapped, so switch to
        // the kernel identity map and restore the caller's CR3 afterwards.
        private static int kernel_cr3_enter () {
            int cur = vmm_read_cr3 ();
            if (cur != Vmm.kernel_cr3 ())
                vmm_write_cr3 (Vmm.kernel_cr3 ());
            return cur;
        }

        private static void kernel_cr3_leave (int saved) {
            if (saved != Vmm.kernel_cr3 ())
                vmm_write_cr3 (saved);
        }

        private static void poison_frame (int phys) {
            int saved = kernel_cr3_enter ();
            poison_page_4k (phys);
            kernel_cr3_leave (saved);
        }

        private static void list_insert (int frame, int order, bool is_root, int lbc) {
            write_meta (frame, pack_meta (true, is_root, order, lbc));
            int head = avail_head (order);
            int phys = frame * PAGE_SIZE;
            int saved = kernel_cr3_enter ();
            mmio_write32 (phys, head);
            mmio_write32 (phys + 4, NIL);
            if (head != NIL)
                mmio_write32 (head * PAGE_SIZE + 4, frame);
            kernel_cr3_leave (saved);
            set_avail_head (order, frame);
        }

        private static void list_remove (int frame, int order) {
            int phys = frame * PAGE_SIZE;
            int saved = kernel_cr3_enter ();
            int next = mmio_read32 (phys);
            int prev = mmio_read32 (phys + 4);
            if (prev != NIL)
                mmio_write32 (prev * PAGE_SIZE, next);
            else
                set_avail_head (order, next);
            if (next != NIL)
                mmio_write32 (next * PAGE_SIZE + 4, prev);
            kernel_cr3_leave (saved);
        }

        private static void add_free_range (int start_f, int end_f) {
            int cur = start_f;
            while (cur < end_f) {
                int rem = end_f - cur;
                int k = MAX_ORDER - 1;
                while (k > 0 && fib_size (k) > rem)
                    k = k - 1;
                int sz = fib_size (k);
                list_insert (cur, k, true, 0);
                pmm_free_count = pmm_free_count + sz;
                cur = cur + sz;
            }
        }

        // Adds one usable physical range, clipped to the frame cap and to the
        // windows this kernel keeps out of the pool (8-16 MiB user images,
        // 24-32 MiB shared .dlibs), as frames.
        private static void add_usable_range (uint64 rbase, uint64 len) {
            if (len == 0)
                return;
            uint64 lo = rbase;
            uint64 hi = rbase + len;
            if (hi > MAX_BYTES)
                hi = MAX_BYTES;
            if (lo < KernelLayout.RESERVED_END)
                lo = KernelLayout.RESERVED_END;
            if (lo >= hi)
                return;
            uint64 win1_lo = 0x800000;
            uint64 win1_hi = 0x1000000;
            uint64 win2_lo = 0x1800000;
            uint64 win2_hi = 0x2000000;
            if (hi <= win1_lo || lo >= win2_hi) {
                add_free_frames (lo, hi);
                return;
            }
            if (lo < win1_lo)
                add_free_frames (lo, win1_lo);
            uint64 s1 = (lo > win1_hi) ? lo : win1_hi;
            uint64 e1 = (hi < win2_lo) ? hi : win2_lo;
            if (s1 < e1)
                add_free_frames (s1, e1);
            uint64 s2 = (lo > win2_hi) ? lo : win2_hi;
            if (s2 < hi)
                add_free_frames (s2, hi);
        }

        private static void add_free_frames (uint64 lo, uint64 hi) {
            int first = (int) ((lo + 0xFFF) / PAGE_SIZE);
            int last = (int) (hi / PAGE_SIZE);
            if (first < last)
                add_free_range (first, last);
        }

        public static void init () {
            int mb = mmio_read32 (KernelLayout.MB_INFO);
            int mem_bytes = 0x2000000; // default 32 MiB fallback
            if (mb != 0) {
                int flags = mmio_read32 (mb);
                if ((flags & 1) != 0) {
                    int mem_upper_kb = mmio_read32 (mb + 8);
                    int calc = 0x100000 + mem_upper_kb * 1024;
                    if (calc > KernelLayout.RESERVED_END)
                        mem_bytes = calc;
                }
            }
            if (mem_bytes > MAX_BYTES)
                mem_bytes = MAX_BYTES;

            pmm_total_frames = mem_bytes / PAGE_SIZE;
            pmm_free_count = 0;
            pmm_ram_bytes = mem_bytes;
            pmm_from_map = 0;

            // Multiboot1 carries the map too (bit 6 of the flags): use it when
            // there is no Limine response, so both boot paths feed the same
            // allocator from the same kind of source.
            if (mb != 0 && (mmio_read32 (mb) & 0x40) != 0)
                MemMap.set_multiboot (mmio_read32 (mb + 48), mmio_read32 (mb + 44));

            // Precompute Fibonacci sizes F[0]=1, F[1]=1, F[k]=F[k-1]+F[k-2]
            mmio_write32 (FIB_BASE, 1);
            mmio_write32 (FIB_BASE + 4, 1);
            for (int k = 2; k < MAX_ORDER; k++) {
                int f = mmio_read32 (FIB_BASE + (k - 1) * 4) + mmio_read32 (FIB_BASE + (k - 2) * 4);
                mmio_write32 (FIB_BASE + k * 4, f);
            }

            // Initialize AVAIL heads to NIL and clear META table
            for (int k = 0; k < MAX_ORDER; k++)
                set_avail_head (k, NIL);
            for (int w = 0; w < MAX_FRAMES / 2; w++)
                mmio_write32 (META_BASE + w * 4, 0);

            int first_free = KernelLayout.RESERVED_END / PAGE_SIZE;
            int res_start = 0x800000 / PAGE_SIZE;
            int res_end = 0x1000000 / PAGE_SIZE;

            // Prefer the bootloader's memory map: it is the only source that
            // knows which holes are firmware, ACPI or MMIO. Multiboot1 carries
            // its own map in the info structure; `mem_upper` remains as the
            // fallback for a loader that gives none.
            int map_entries = MemMap.usable_count ();
            if (map_entries > 0) {
                pmm_from_map = 1;
                uint64 top = 0;
                int j = 0;
                while (j < map_entries) {
                    uint64 hi = MemMap.usable_base (j) + MemMap.usable_len (j);
                    if (hi > top)
                        top = hi;
                    j = j + 1;
                }
                if (top > MAX_BYTES)
                    top = MAX_BYTES;
                pmm_ram_bytes = (int) top;
                pmm_total_frames = (int) (top / PAGE_SIZE);
                int i = 0;
                while (i < map_entries) {
                    add_usable_range (MemMap.usable_base (i), MemMap.usable_len (i));
                    i = i + 1;
                }
            } else if (MemMap.mb_count () > 0) {
                pmm_from_map = 2;
                int mbc = MemMap.mb_count ();
                uint64 top = 0;
                int j = 0;
                while (j < mbc) {
                    uint64 hi = MemMap.mb_base (j) + MemMap.mb_len (j);
                    if (hi > top)
                        top = hi;
                    j = j + 1;
                }
                if (top > MAX_BYTES)
                    top = MAX_BYTES;
                pmm_ram_bytes = (int) top;
                pmm_total_frames = (int) (top / PAGE_SIZE);
                int i = 0;
                while (i < mbc) {
                    add_usable_range (MemMap.mb_base (i), MemMap.mb_len (i));
                    i = i + 1;
                }
            } else {
                // Add free ranges excluding reserved 8..16 MiB static userland ELF load bases
                if (first_free < res_start) {
                    int top1 = (pmm_total_frames < res_start) ? pmm_total_frames : res_start;
                    add_free_range (first_free, top1);
                }
                if (pmm_total_frames > res_end) {
                    int bot2 = (first_free > res_end) ? first_free : res_end;
                    int dlib_start = 0x1800000 / PAGE_SIZE;
                    int dlib_end = 0x2000000 / PAGE_SIZE;
                    if (bot2 < dlib_start) {
                        int top2 = (pmm_total_frames < dlib_start) ? pmm_total_frames : dlib_start;
                        add_free_range (bot2, top2);
                    }
                    if (pmm_total_frames > dlib_end) {
                        int bot3 = (bot2 > dlib_end) ? bot2 : dlib_end;
                        add_free_range (bot3, pmm_total_frames);
                    }
                }
            }
            reserve_arena ();
            print (@"pmm:source=$(pmm_from_map) ram_mb=$(pmm_ram_bytes >> 20) total_frames=$pmm_total_frames\n");
        }

        public static bool from_map () { return pmm_from_map != 0; }
        public static int ram_bytes () { return pmm_ram_bytes; }

        // Split block `frame` of `order` into 1-page leaves for the first `want` pages
        // (marked allocated) and return any remaining `F[order] - want` pages to AVAIL.
        private static void assign_split (int frame, int order, bool is_root, int lbc, int want) {
            if (want <= 0) {
                list_insert (frame, order, is_root, lbc);
                return;
            }
            if (order <= 1) {
                write_meta (frame, pack_meta (false, is_root, order, lbc));
                return;
            }
            int left_sz = fib_size (order - 1);
            if (want <= left_sz) {
                assign_split (frame, order - 1, is_root, lbc + 1, want);
                list_insert (frame + left_sz, order - 2, false, 0);
            } else {
                assign_split (frame, order - 1, is_root, lbc + 1, left_sz);
                assign_split (frame + left_sz, order - 2, false, 0, want - left_sz);
            }
        }

        // --- contiguous surface arena --------------------------------------

        // 32-bit words of 32 frames each; the bitmap lives in the kernel window.
        [NoAlloc]
        private static bool arena_used (int i) {
            int w = mmio_read32 (ARENA_BITS + (i >> 5) * 4);
            return (w & (1 << (i & 31))) != 0;
        }

        [NoAlloc]
        private static void arena_set (int i, bool used) {
            int addr = ARENA_BITS + (i >> 5) * 4;
            int bit = 1 << (i & 31);
            int w = mmio_read32 (addr);
            if (used)
                w = w | bit;
            else
                w = w & ~bit;
            mmio_write32 (addr, w);
        }

        // Carves the arena out of the pool. Called once at boot, before anything
        // has fragmented the free lists.
        public static void reserve_arena () {
            int want = ARENA_WANT;
            while (want >= ARENA_MIN) {
                int addr = alloc_contiguous (want);
                if (addr > 0) {
                    arena_start = addr / PAGE_SIZE;
                    arena_pages = want;
                    for (int k = 0; k < KernelLayout.SURFACE_ARENA_BITS_SIZE / 4; k++)
                        mmio_write32 (ARENA_BITS + k * 4, 0);
                    print (@"pmm:arena base=$addr pages=$want\n");
                    return;
                }
                want = want / 2;
            }
            print ("pmm:arena none\n");
        }

        [NoAlloc]
        private static bool in_arena (int frame) {
            // Hoisted into locals: the [NoAlloc] checker cannot type an
            // expression that adds two class fields and assumes a string
            // concatenation, which reads as an allocation.
            int first = arena_start;
            int count = arena_pages;
            if (count <= 0)
                return false;
            if (frame < first)
                return false;
            return frame < first + count;
        }

        // First fit inside the arena: the surfaces a compositor asks for are few
        // and large, so a linear scan over the bitmap is cheaper than an index.
        [NoAlloc]
        private static int arena_alloc (int num_pages) {
            int first_frame = arena_start;
            int count = arena_pages;
            if (count <= 0 || num_pages <= 0 || num_pages > count)
                return 0;
            int run = 0;
            for (int i = 0; i < count; i++) {
                if (arena_used (i)) {
                    run = 0;
                    continue;
                }
                run = run + 1;
                if (run == num_pages) {
                    int first = i - num_pages + 1;
                    for (int k = 0; k < num_pages; k++)
                        arena_set (first + k, true);
                    int start_frame = first_frame + first;
                    // Zeroing a physical frame needs the kernel's own page
                    // tables: a caller in user CR3 may not have it mapped.
                    int saved = kernel_cr3_enter ();
                    for (int k = 0; k < num_pages; k++)
                        zero_page_4k ((start_frame + k) * PAGE_SIZE);
                    kernel_cr3_leave (saved);
                    return start_frame * PAGE_SIZE;
                }
            }
            return 0;
        }

        [NoAlloc]
        private static void arena_free (int frame) {
            int first = arena_start;
            int count = arena_pages;
            int i = frame - first;
            if (i < 0 || i >= count)
                return;
            arena_set (i, false);
        }

        public static int alloc_frame () {
            return alloc_contiguous (1);
        }

        public static void free_frame (int phys) {
            if (phys < KernelLayout.RESERVED_END || (phys & 4095) != 0)
                return;
            int frame = phys / PAGE_SIZE;
            if (frame >= pmm_total_frames)
                return;
            if (in_arena (frame)) {
                uint64 saved_irq = cpu_irq_save ();
                arena_free (frame);
                cpu_irq_restore (saved_irq);
                return;
            }
            uint64 irq = cpu_irq_save ();
            int m = read_meta (frame);
            if (meta_is_free (m)) {
                pmm_double_free_count = pmm_double_free_count + 1;
                print ("pmm:double_free\n");
                cpu_irq_restore (irq);
                return;
            }
            poison_frame (phys);
            pmm_free_count = pmm_free_count + 1;

            int order = meta_order (m);
            bool is_root = meta_is_root (m);
            int lbc = meta_lbc (m);

            // Coalesce with Fibonacci buddy while possible
            while (order < MAX_ORDER - 1) {
                if (lbc == 0 && is_root)
                    break;
                if (lbc > 0) {
                    // Left buddy: right buddy is at frame + F[order] with order - 1
                    int b_order = order - 1;
                    int buddy = frame + fib_size (order);
                    if (buddy >= pmm_total_frames)
                        break;
                    int bm = read_meta (buddy);
                    if (!meta_is_free (bm) || meta_order (bm) != b_order || meta_lbc (bm) != 0)
                        break;
                    list_remove (buddy, b_order);
                    write_meta (buddy, 0);
                    order = order + 1;
                    lbc = lbc - 1;
                } else {
                    // Right buddy (lbc == 0, !is_root): left buddy is at frame - F[order + 1]
                    int b_order = order + 1;
                    int buddy = frame - fib_size (b_order);
                    if (buddy < 0)
                        break;
                    int bm = read_meta (buddy);
                    if (!meta_is_free (bm) || meta_order (bm) != b_order || meta_lbc (bm) == 0)
                        break;
                    list_remove (buddy, b_order);
                    write_meta (frame, 0);
                    frame = buddy;
                    order = order + 2;
                    is_root = meta_is_root (bm);
                    lbc = meta_lbc (bm) - 1;
                }
            }
            list_insert (frame, order, is_root, lbc);
            cpu_irq_restore (irq);
        }

        public static int alloc_contiguous (int num_pages) {
            if (num_pages <= 0)
                return 0;

            int req_order = 0;
            while (req_order < MAX_ORDER && fib_size (req_order) < num_pages)
                req_order = req_order + 1;
            if (req_order >= MAX_ORDER)
                return 0;

            uint64 irq = cpu_irq_save ();
            int j = req_order;
            while (j < MAX_ORDER && avail_head (j) == NIL)
                j = j + 1;
            if (j >= MAX_ORDER) {
                cpu_irq_restore (irq);
                // No single free block that big: the contiguous arena is exactly
                // for this case (a surface larger than the largest free extent).
                int av = arena_alloc (num_pages);
                if (av != 0)
                    return av;
                print (@"pmm:no_block want=$num_pages free=$pmm_free_count arena=$arena_pages\n");
                return 0;
            }

            int frame = avail_head (j);
            int m = read_meta (frame);
            list_remove (frame, j);

            assign_split (frame, j, meta_is_root (m), meta_lbc (m), num_pages);
            pmm_free_count = pmm_free_count - num_pages;

            int saved = kernel_cr3_enter ();
            for (int k = 0; k < num_pages; k++)
                zero_page_4k ((frame + k) * PAGE_SIZE);
            kernel_cr3_leave (saved);
            cpu_irq_restore (irq);
            return frame * PAGE_SIZE;
        }

        public static void reserve_range (int start_addr, int size) {
            // Initial static reservations (0x800000..0x1000000) are excluded in init().
            // Kept for API compatibility.
            if (size <= 0 || start_addr < 0)
                return;
        }

        public static int free_frames () {
            return pmm_free_count;
        }

        public static int total_frames () {
            return pmm_total_frames;
        }
    }
}
