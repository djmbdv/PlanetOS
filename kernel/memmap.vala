// The physical memory map the bootloader handed over (docs/10 §5.1).
//
// Multiboot1 exposes it through the multiboot info structure and Limine through
// a `memmap_request`; both end up here as a list of usable ranges. `mem_upper`
// cannot answer the questions the frame allocator has (which holes are
// firmware, ACPI, MMIO?), so this is the only source it trusts when present.
//
// The entries stay in bootloader memory, which the kernel never reclaims, so
// they are read through a pointer instead of being copied into a fixed window.
// Addresses are 64-bit and physical; the readers go through the identity map
// when the entry is below 1 GiB.

namespace Planet.Kernel {

    [AsmBody(@"
        mov (%rdi), %rax
        ret
    ")]
    public extern uint64 memmap_rd64 (uint64 addr);

    public sealed class MemMap : Object {
        private const uint64 IDENT_LIMIT = 0x40000000;
        // Limine's memmap_response: {revision, entry_count, entries**}
        private static uint64 map_resp = 0;
        // Multiboot1 mmap fallback: {size, base, length, type} at mmap_addr.
        private static uint64 mb_mmap = 0;
        private static int mb_mmap_len = 0;
        // Firmwares disagree on whether `size` counts the size field itself, so
        // the stride is read from the data (20 vs 24 bytes) instead of assumed.
        private static int mb_stride = 0;

        public static void set_response (uint64 resp) {
            if (resp != 0)
                map_resp = resp;
        }

        public static bool available () {
            return map_resp != 0 || mb_mmap != 0;
        }

        private static uint64 ptr (uint64 pa) {
            return (pa >= IDENT_LIMIT) ? pa : pa;
        }

        private static uint64 rd (uint64 pa) {
            return memmap_rd64 (ptr (pa));
        }

        private static string source () {
            return (map_resp != 0) ? "limine" : ((mb_mmap != 0) ? "multiboot" : "none");
        }

        public static string describe () {
            return source ();
        }

        // --- Limine map ------------------------------------------------------
        public static int usable_count () {
            if (map_resp == 0)
                return 0;
            uint64 count = rd (map_resp + 8);
            uint64 entries = rd (map_resp + 16);
            int n = 0;
            uint64 i = 0;
            while (i < count) {
                uint64 e = rd (entries + i * 8);
                if (rd (e + 16) == 0 && rd (e + 8) > 0)
                    n = n + 1;
                i = i + 1;
            }
            return n;
        }

        // --- every RAM region, for the direct map ----------------------------
        // Limine describes RAM and nothing else (usable, reserved, ACPI, loader,
        // framebuffer), so all of its entries count. Multiboot1 interleaves them
        // with MMIO holes: types 1..4 are memory (5 is "bad memory").
        private static uint64 region_entry (int index) {
            if (map_resp == 0 || index < 0)
                return 0;
            uint64 count = rd (map_resp + 8);
            if ((uint64) index >= count)
                return 0;
            uint64 entries = rd (map_resp + 16);
            uint64 e = rd (entries + (uint64) index * 8);
            if (rd (e + 8) == 0)
                return 0;
            return e;
        }

        private static int mb_region_offset (int index) {
            if (mb_mmap == 0 || index < 0)
                return -1;
            int pos = 0;
            int n = 0;
            while (pos + 20 <= mb_mmap_len) {
                int size = (int) rd (mb_mmap + (uint64) pos);
                if (size < 20 || pos + mb_step (pos) > mb_mmap_len)
                    return -1;
                uint64 type = rd (mb_mmap + (uint64) pos + 20) & 0xFFFFFFFF;
                if (type >= 1 && type <= 4) {
                    if (n == index)
                        return pos;
                    n = n + 1;
                }
                pos = pos + mb_step (pos);
            }
            return -1;
        }

        public static int region_count () {
            if (map_resp != 0) {
                uint64 count = rd (map_resp + 8);
                uint64 entries = rd (map_resp + 16);
                int n = 0;
                uint64 i = 0;
                while (i < count) {
                    if (rd (rd (entries + i * 8) + 8) > 0)
                        n = n + 1;
                    i = i + 1;
                }
                return n;
            }
            if (mb_mmap != 0) {
                int n = 0;
                while (mb_region_offset (n) >= 0)
                    n = n + 1;
                return n;
            }
            return 0;
        }

        public static uint64 region_base (int index) {
            if (map_resp != 0) {
                uint64 e = region_entry (index);
                return (e == 0) ? 0 : rd (e);
            }
            int pos = mb_region_offset (index);
            return (pos < 0) ? 0 : rd (mb_mmap + (uint64) pos + 4);
        }

        public static uint64 region_len (int index) {
            if (map_resp != 0) {
                uint64 e = region_entry (index);
                return (e == 0) ? 0 : rd (e + 8);
            }
            int pos = mb_region_offset (index);
            return (pos < 0) ? 0 : rd (mb_mmap + (uint64) pos + 12);
        }

        // True when [pa, pa + len) lies inside a single region of the map, i.e.
        // inside memory the direct map covers.
        public static bool covers_any (uint64 pa, uint64 len) {
            if (len == 0)
                return false;
            int n = region_count ();
            int i = 0;
            while (i < n) {
                uint64 lo = region_base (i);
                uint64 hi = lo + region_len (i);
                if (pa >= lo && pa + len <= hi)
                    return true;
                i = i + 1;
            }
            return false;
        }

        public static uint64 usable_base (int index) {
            uint64 e = usable_entry (index);
            if (e == 0)
                return 0;
            return rd (e);
        }

        public static uint64 usable_len (int index) {
            uint64 e = usable_entry (index);
            if (e == 0)
                return 0;
            return rd (e + 8);
        }

        private static uint64 usable_entry (int index) {
            if (map_resp == 0 || index < 0)
                return 0;
            uint64 count = rd (map_resp + 8);
            uint64 entries = rd (map_resp + 16);
            int n = 0;
            uint64 i = 0;
            while (i < count) {
                uint64 e = rd (entries + i * 8);
                if (rd (e + 16) == 0 && rd (e + 8) > 0) {
                    if (n == index)
                        return e;
                    n = n + 1;
                }
                i = i + 1;
            }
            return 0;
        }

        // --- Multiboot1 fallback ---------------------------------------------
        // mmap entries: {size, base_lo, base_hi, len_lo, len_hi, type}; `size`
        // counts everything after itself (20, or 24 with a trailing zero), and
        // the next entry starts at pos + size + 4.
        public static void set_multiboot (int addr, int len) {
            if (addr > 0 && len > 0) {
                mb_mmap = (uint64) addr;
                mb_mmap_len = len;
                mb_stride = 0;
            }
        }

        private static int mb_step (int pos) {
            int size = (int) (rd (mb_mmap + (uint64) pos) & 0xFFFFFFFF);
            if (mb_stride == 0) {
                int at24 = (int) (rd (mb_mmap + 24) & 0xFFFFFFFF);
                mb_stride = ((at24 == 20 || at24 == 24) && mb_mmap_len >= 44) ? 24 : 20;
            }
            if (mb_stride == 24)
                return size + 4;
            return size;
        }

        public static int mb_count () {
            if (mb_mmap == 0)
                return 0;
            int pos = 0;
            int n = 0;
            while (pos + 20 <= mb_mmap_len) {
                int size = (int) rd (mb_mmap + (uint64) pos);
                if (size < 20 || pos + mb_step (pos) > mb_mmap_len)
                    break;
                if ((rd (mb_mmap + (uint64) pos + 20) & 0xFFFFFFFF) == 1)
                    n = n + 1;
                pos = pos + mb_step (pos);
            }
            return n;
        }

        public static uint64 mb_base (int index) {
            int pos = mb_offset (index);
            if (pos < 0)
                return 0;
            return rd (mb_mmap + (uint64) pos + 4);
        }

        public static uint64 mb_len (int index) {
            int pos = mb_offset (index);
            if (pos < 0)
                return 0;
            return rd (mb_mmap + (uint64) pos + 12);
        }

        private static int mb_offset (int index) {
            if (mb_mmap == 0 || index < 0)
                return -1;
            int pos = 0;
            int n = 0;
            while (pos + 20 <= mb_mmap_len) {
                int size = (int) rd (mb_mmap + (uint64) pos);
                if (size < 20 || pos + mb_step (pos) > mb_mmap_len)
                    return -1;
                if ((rd (mb_mmap + (uint64) pos + 20) & 0xFFFFFFFF) == 1) {
                    if (n == index)
                        return pos;
                    n = n + 1;
                }
                pos = pos + mb_step (pos);
            }
            return -1;
        }
    }
}
