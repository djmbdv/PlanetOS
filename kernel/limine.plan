// Limine handoff: validates what the bootloader gave us and restores the low
// memory window the rest of the kernel assumes (docs/10 §5.2, option A').
//
// The Multiboot1 path builds its own identity map in 32-bit code before paging
// is on. Limine enters already in 64-bit long mode with paging on, so the
// identity map for [0, 1 GiB) is installed here instead: one PML4 entry, one
// PDPT entry and 512 2 MiB pages, written through the direct map Limine calls
// HHDM. The kernel's own higher-half mapping is not touched, so its W^X flags
// stay as the bootloader set them.
//
// The window is only claimed when the memory map says it is usable RAM; if the
// firmware or the bootloader owns it, the kernel stops with a message instead
// of overwriting them.

using Planet.Rt;

namespace Planet.Kernel {

    [AsmBody(@"
        mov %rsi, (%rdi)
        ret
    ")]
    public extern void lm_wr64 (uint64 addr, uint64 val);

    [AsmBody(@"
        mov (%rdi), %rax
        ret
    ")]
    public extern uint64 lm_rd64 (uint64 addr);

    [AsmBody(@"
        mov %cr3, %rax
        ret
    ")]
    public extern uint64 lm_cr3 ();

    [AsmBody(@"
        mov %rdi, %cr3
        ret
    ")]
    public extern void lm_set_cr3 (uint64 cr3);

    public sealed class Limine : Object {
        private static int lm_hhdm = 0;
        private static int lm_fb_bpp = 0;
        private static uint64 lm_fb_base = 0;
        private static int lm_fb_w = 0;
        private static int lm_fb_h = 0;
        private static int lm_fb_pitch = 0;
        private static int lm_fb_ready = 0;
        private static uint64 lm_hhdm_value = 0;
        private static uint64 lm_memmap = 0;

        public static bool has_hhdm () { return lm_hhdm != 0; }

        // --- usable physical ranges, for the frame allocator -----------------
        // Limine's memmap is the only source that distinguishes firmware,
        // ACPI, MMIO and usable RAM; `mem_upper` cannot. The response stays
        // valid for the lifetime of the kernel, so the allocator walks it
        // directly instead of copying it into a fixed window.
        public static int usable_count () {
            if (lm_memmap == 0)
                return 0;
            uint64 count = lm_rd64 (lm_memmap + 8);
            uint64 entries = lm_rd64 (lm_memmap + 16);
            int n = 0;
            uint64 i = 0;
            while (i < count) {
                uint64 e = lm_rd64 (entries + i * 8);
                if (lm_rd64 (e + 16) == 0 && lm_rd64 (e + 8) > 0)
                    n = n + 1;
                i = i + 1;
            }
            return n;
        }

        public static uint64 usable_base (int index) {
            uint64 e = usable_entry (index);
            if (e == 0)
                return 0;
            return lm_rd64 (e);
        }

        public static uint64 usable_len (int index) {
            uint64 e = usable_entry (index);
            if (e == 0)
                return 0;
            return lm_rd64 (e + 8);
        }

        private static uint64 usable_entry (int index) {
            if (lm_memmap == 0 || index < 0)
                return 0;
            uint64 count = lm_rd64 (lm_memmap + 8);
            uint64 entries = lm_rd64 (lm_memmap + 16);
            int n = 0;
            uint64 i = 0;
            while (i < count) {
                uint64 e = lm_rd64 (entries + i * 8);
                if (lm_rd64 (e + 16) == 0 && lm_rd64 (e + 8) > 0) {
                    if (n == index)
                        return e;
                    n = n + 1;
                }
                i = i + 1;
            }
            return 0;
        }

        private static void halt_now () {
            while (true) {
                cpu_hlt ();
            }
        }

        // [0x100000, WINDOW_END) has to sit inside one USABLE (type 0) entry.
        private static bool window_usable (uint64 memmap) {
            uint64 count = lm_rd64 (memmap + 8);
            uint64 entries = lm_rd64 (memmap + 16);
            uint64 want_lo = KernelLayout.WINDOW_BASE;
            uint64 want_hi = KernelLayout.WINDOW_END;
            uint64 i = 0;
            while (i < count) {
                uint64 entry = lm_rd64 (entries + i * 8);
                uint64 ent_base = lm_rd64 (entry);
                uint64 len = lm_rd64 (entry + 8);
                uint64 type = lm_rd64 (entry + 16);
                if (type == 0 && ent_base <= want_lo && ent_base + len >= want_hi)
                    return true;
                i = i + 1;
            }
            return false;
        }

        // PML4[0] -> PDPT -> PD, 512 x 2 MiB identity pages, RW and NX.
        private static bool map_low_gib (uint64 hhdm) {
            uint64 cr3 = lm_cr3 () & 0xFFFFFFFFFFFFF000;
            uint64 pml4 = cr3;
            if ((lm_rd64 (hhdm + pml4) & 1) != 0) {
                print ("limine:err pml4-slot-0-busy\n");
                return false;
            }
            int p = KernelLayout.PAGE_TABLES;
            int k = 0;
            while (k < KernelLayout.PAGE_TABLES_SIZE) {
                lm_wr64 (hhdm + (uint64) (p + k), 0);
                k = k + 8;
            }
            lm_wr64 (hhdm + (uint64) (p + 0x1000), (uint64) (p + 0x2000) | 0x03);
            lm_wr64 (hhdm + pml4, (uint64) (p + 0x1000) | 0x03);
            int i = 0;
            while (i < 512) {
                lm_wr64 (hhdm + (uint64) (p + 0x2000 + i * 8),
                         ((uint64) i << 21) | 0x83);
                i = i + 1;
            }
            lm_set_cr3 (cr3);
            return true;
        }

        private static void read_framebuffer (uint64 resp, uint64 hhdm) {
            // limine_framebuffer_response: {revision, count, framebuffers**},
            // and each entry is a pointer to limine_framebuffer:
            // {address, width, height, pitch, bpp, memory_model, ...}
            uint64 count = lm_rd64 (resp + 8);
            if (count == 0) {
                print ("limine:fb none\n");
                return;
            }
            uint64 arr = lm_rd64 (resp + 16);
            uint64 fb = lm_rd64 (arr);
            uint64 raw = lm_rd64 (fb);
            // Limine may hand the address already biased by the direct map
            // (hhdm + phys). Normalise it back to a physical address; Fbcon
            // re-applies the HHDM when that is the only mapping it has.
            lm_fb_base = raw;
            if (hhdm != 0 && raw > hhdm)
                lm_fb_base = raw - hhdm;
            int w = (int) lm_rd64 (fb + 8);
            int h = (int) lm_rd64 (fb + 16);
            int pitch = (int) (lm_rd64 (fb + 24) & 0xFFFFFFFF);
            uint64 bpp = lm_rd64 (fb + 32) & 0xFFFF;
            lm_fb_bpp = (int) bpp;
            print (@"limine:fb=$(w)x$(h) pitch=$pitch bpp=$bpp\n");
            print (@"limine:fb_pa_mb=$((int) (lm_fb_base >> 20))\n");
            // The console itself is installed from main () once the IDT is up,
            // so a bad framebuffer address shows up as a reported #PF instead
            // of a triple fault before main starts.
            Fbcon.stash (hhdm, lm_fb_base, w, h, pitch, (int) bpp);
        }

        // Called from `_start` (planetrt/boot_limine.vala) before the kernel's
        // own main (). The three arguments are the *responses*, not the request
        // structs: Limine writes one response pointer per request it accepts.
        public static void boot (uint64 hhdm_resp, uint64 memmap_resp, uint64 fb_resp, uint64 rsdp_resp, uint64 mod_resp) {
            serial_init ();
            print ("limine:base-revision-3\n");
            if (hhdm_resp == 0) {
                print ("limine:err no-hhdm-response\n");
                halt_now ();
            }
            if (memmap_resp == 0) {
                print ("limine:err no-memmap-response\n");
                halt_now ();
            }
            // limine_hhdm_response: {revision, offset}
            uint64 hhdm = lm_rd64 (hhdm_resp + 8);
            lm_hhdm = 1;
            lm_memmap = memmap_resp;
            MemMap.set_response (memmap_resp);
            // Firmware tables often live above the 1 GiB identity map; Dmap extends
            // the identity map over the whole memory map in main, before Acpi.init,
            // and the bootloader HHDM is kept only to reach its own page tables.
            Dmap.set_hhdm (hhdm);
            if (rsdp_resp != 0)
                Acpi.set_hint ((int) lm_rd64 (rsdp_resp + 8));
            print (@"limine:rsdp_hint=1\n");
            if (mod_resp != 0) {
                uint64 mcnt = lm_rd64 (mod_resp + 8);
                if (mcnt > 0) {
                    uint64 marr = lm_rd64 (mod_resp + 16);
                    uint64 mf0 = lm_rd64 (marr);
                    uint64 maddr = lm_rd64 (mf0 + 8);
                    uint64 msize = lm_rd64 (mf0 + 16);
                    MemBlockDev.register_boot_module (maddr, msize);
                    print (@"limine:mod0 size_kb=$((int) (msize >> 10))\n");
                }
            }
            // Multiboot1 stores its info pointer here; with Limine there is no
            // Multiboot info, so clear it before Pmm.init reads it.
            lm_wr64 (hhdm + (uint64) KernelLayout.MB_INFO, 0);
            if (fb_resp != 0)
                read_framebuffer (fb_resp, hhdm);
            else
                print ("limine:fb none\n");
            if (!window_usable (memmap_resp)) {
                print (@"limine:err window-not-usable 0x$(KernelLayout.WINDOW_BASE)..0x$(KernelLayout.WINDOW_END)\n");
                halt_now ();
            }
            print ("limine:window-usable\n");
            if (!map_low_gib (hhdm)) {
                halt_now ();
            }
            print ("limine:map-ok\n");
        }

        public static void bad_revision () {
            serial_init ();
            print ("limine:err unsupported-base-revision\n");
        }
    }

    public void limine_boot (uint64 hhdm, uint64 memmap, uint64 fb, uint64 rsdp, uint64 mods) {
        Limine.boot (hhdm, memmap, fb, rsdp, mods);
    }

    public void limine_bad_revision () {
        Limine.bad_revision ();
    }
}
