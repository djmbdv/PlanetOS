// Kernel-wide direct map (docs/10 §5): identity over the whole memory map.
//
// The entry code identity-maps 1 GiB and the bootloader maps a direct map of
// its own, but both stop where the firmware reports RAM above 1 GiB, which is
// where the ACPI tables and (F1.4) most frames live. This walks the memory map
// after Pmm.init and fills in 2 MiB pages at the physical address itself,
// allocating the missing intermediate tables from Pmm.
//
// Identity, not HHDM, on purpose: the pages that describe the map are reached
// by physical address, so the map it builds is the one it can trust — the
// bootloader's direct map covers only the regions it chose, and extending a
// subtree it owns needs those very pages to be reachable.
//
// Nothing present is ever rewritten: the low 1 GiB, the kernel image and the
// MMIO window the framebuffer may use stay as their owners left them.

namespace Planet.Kernel {

    [AsmBody(@"
        mov (%rdi), %rax
        ret
    ")]
    private extern uint64 dmap_rd64 (uint64 addr);

    [AsmBody(@"
        mov %rsi, (%rdi)
        ret
    ")]
    private extern void dmap_wr64 (uint64 addr, uint64 val);

    [AsmBody(@"
        mov %cr3, %rax
        ret
    ")]
    private extern uint64 dmap_read_cr3 ();

    public sealed class Dmap : Object {
        private const uint64 TWO_MIB = 0x200000;
        private const uint64 IDENT_LIMIT = 0x40000000;
        // present | writable | 2 MiB page
        private const uint64 DIRECT_FLAGS = 0x83;
        // Only used to read page tables the bootloader placed above 1 GiB.
        private static uint64 dmap_hhdm = 0;
        private static int dmap_pages = 0;
        private static int dmap_tables = 0;
        private static uint64 dmap_top = 0;
        private static int dmap_failed = 0;

        public static void set_hhdm (uint64 hhdm) {
            dmap_hhdm = hhdm;
        }

        public static int pages () { return dmap_pages; }
        public static int tables () { return dmap_tables; }
        public static int top_mb () { return (int) (dmap_top >> 20); }
        public static int failed () { return dmap_failed; }

        // Page tables live wherever the loader put them: usually RAM above 1 GiB
        // under Limine, so they are reached through the HHDM when there is one.
        private static uint64 at (uint64 pa) {
            if (pa >= IDENT_LIMIT && dmap_hhdm != 0)
                return dmap_hhdm + pa;
            return pa;
        }

        // Read/write a physical address the way page tables have to be touched.
        // Public because Vmm walks tables the bootloader owns when it clones the
        // kernel's PML4 entries into a user address space.
        public static uint64 read_phys (uint64 pa) {
            return dmap_rd64 (at (pa));
        }

        public static void write_phys (uint64 pa, uint64 value) {
            dmap_wr64 (at (pa), value);
        }

        private static uint64 rd_table (uint64 pa) {
            return read_phys (pa);
        }

        private static void wr_table (uint64 pa, uint64 value) {
            write_phys (pa, value);
        }

        private static void zero_page (uint64 addr) {
            int k = 0;
            while (k < 0x1000) {
                dmap_wr64 (addr + (uint64) k, 0);
                k = k + 8;
            }
        }

        private static uint64 new_table () {
            int t = Pmm.alloc_frame ();
            if (t == 0)
                return 0;
            uint64 pa = (uint64) t;
            zero_page (pa);
            dmap_tables = dmap_tables + 1;
            return pa;
        }

        // One 2 MiB page for physical `pa`, reachable at `offset + pa`.
        private static void map_2m (uint64 offset, uint64 pa) {
            uint64 aligned = pa & ~(TWO_MIB - 1);
            uint64 va = offset + aligned;
            uint64 cr3 = dmap_read_cr3 () & ~(uint64) 0xFFF;
            int pml4_idx = (int) ((va >> 39) & 0x1FF);
            uint64 pml4e = rd_table (cr3 + (uint64) (pml4_idx * 8));
            uint64 pdpt = 0;
            if ((pml4e & 1) == 0) {
                pdpt = new_table ();
                if (pdpt == 0) {
                    dmap_failed = dmap_failed + 1;
                    return;
                }
                wr_table (cr3 + (uint64) (pml4_idx * 8), pdpt | 0x03);
            } else {
                pdpt = pml4e & ~(uint64) 0xFFF;
            }
            int pdpt_idx = (int) ((va >> 30) & 0x1FF);
            uint64 pdpte = rd_table (pdpt + (uint64) (pdpt_idx * 8));
            uint64 pd = 0;
            if ((pdpte & 1) != 0) {
                if ((pdpte & 0x80) != 0)
                    return;  // already a 1 GiB page
                pd = pdpte & ~(uint64) 0xFFF;
            } else {
                pd = new_table ();
                if (pd == 0) {
                    dmap_failed = dmap_failed + 1;
                    return;
                }
                wr_table (pdpt + (uint64) (pdpt_idx * 8), pd | 0x03);
            }
            int pd_idx = (int) ((va >> 21) & 0x1FF);
            if ((rd_table (pd + (uint64) (pd_idx * 8)) & 1) != 0)
                return;
            wr_table (pd + (uint64) (pd_idx * 8), aligned | DIRECT_FLAGS);
            dmap_pages = dmap_pages + 1;
        }

        private static void map_range (uint64 offset, uint64 lo, uint64 hi) {
            uint64 pa = lo & ~(TWO_MIB - 1);
            while (pa < hi) {
                map_2m (offset, pa);
                if (pa + TWO_MIB > dmap_top)
                    dmap_top = pa + TWO_MIB;
                pa = pa + TWO_MIB;
            }
        }

        public static void init () {
            int n = MemMap.region_count ();
            if (n <= 0) {
                print ("dmap:none\n");
                return;
            }
            int i = 0;
            while (i < n) {
                uint64 lo = MemMap.region_base (i);
                uint64 hi = lo + MemMap.region_len (i);
                if (hi == lo) {
                    i = i + 1;
                    continue;
                }
                map_range (0, lo, hi);
                i = i + 1;
            }
            vmm_write_cr3 (vmm_read_cr3 ());
            print (@"dmap:ok=1 regions=$n pages=$dmap_pages tables=$dmap_tables top_mb=$(top_mb ()) failed=$dmap_failed\n");
        }
    }
}
