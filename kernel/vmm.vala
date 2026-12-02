// Virtual Memory Manager (4 KiB page-table splitting, null-page unmap, guard pages).
//
// boot_mb2.vala identity-maps 1 GiB (512 x 2 MiB pages) in PD at 0x102000.
// Vmm splits any 2 MiB PD entry into 512 x 4 KiB PT entries on demand so
// individual 4 KiB pages (page 0x0 for NULL-deref protection, and per-process
// stack guard pages) can be unmapped in hardware.

namespace Planet.Kernel {

    [AsmBody(@"
        invlpg (%rdi)
        ret
    ")]
    private extern void vmm_invlpg (int addr);

    [AsmBody(@"
        invlpg (%rdi)
        ret
    ")]
    private extern void vmm_invlpg64 (uint64 addr);

    [AsmBody(@"
        mov %cr3, %rax
        ret
    ")]
    public extern int vmm_read_cr3 ();

    [AsmBody(@"
        mov %rdi, %cr3
        ret
    ")]
    public extern void vmm_write_cr3 (int cr3);

    public sealed class Vmm : Object {
        private const int MAX_SPLIT_ADDR = 0x40000000; // 1 GiB identity map
        // The CR3 the kernel runs on. It is not a constant any more: with
        // Multiboot1 it is the PML4 this kernel builds at KernelLayout.PAGE_TABLES,
        // with Limine it is the bootloader's own PML4 (docs/10 §4). Every
        // "am I in kernel space?" test compares against this value.
        private static int vmm_kernel_cr3 = 0;
        // Kernel PML4 entries above slot 0 that the last user space inherited:
        // 0 under Multiboot1 (the kernel is in the low window) and at least one
        // under Limine (the higher-half image).
        private static int vmm_high_entries = 0;
        private static uint64 mmio_pd_pa = 0;
        private static int mmio_next_slot = 0;
        private const int MMIO_SLOTS = 256;
        private const int MMIO_PML4_IDX = 384; // 0xFFFF_C000_0000_0000
        private const uint64 PTE_PCD = 0x10;

        public static int kernel_cr3 () {
            return vmm_kernel_cr3;
        }

        public static int high_entries () {
            return vmm_high_entries;
        }

        // Records the CR3 the kernel boots on. Called before anything can
        // allocate or switch address spaces (Pmm.init runs before Vmm.init).
        public static void capture_kernel_cr3 () {
            vmm_kernel_cr3 = vmm_read_cr3 ();
        }
        private const uint64 PTE_PRESENT   = 0x01;
        private const uint64 PTE_WRITABLE  = 0x02;
        private const uint64 PTE_USER      = 0x04;
        private const uint64 PTE_PS        = 0x80;
        private const uint64 PTE_SUP_RW    = PTE_PRESENT | PTE_WRITABLE;
        private const uint64 PTE_USER_RO   = PTE_PRESENT | PTE_USER;
        private const uint64 PTE_USER_RW   = PTE_PRESENT | PTE_WRITABLE | PTE_USER;
        private const uint64 PTE_ADDR_MASK = ~0xFFF;

#if PLANC
        [NoAlloc]
#endif
        private static bool ensure_pt_in_pd (int pd_base, int addr, bool user_dir, out int pt_base) {
            pt_base = 0;
            if (addr < 0 || addr >= MAX_SPLIT_ADDR)
                return false;
            int pd_idx = addr >> 21;
            int pde_addr = pd_base + pd_idx * 8;
            uint64 pde = (uint64) mmio_read64 (pde_addr);
            if ((pde & PTE_PRESENT) == 0) {
                if (!user_dir)
                    return false;
                int new_pt = Pmm.alloc_frame ();
                if (new_pt == 0)
                    return false;
                for (int i = 0; i < 512; i++)
                    mmio_write64 (new_pt + i * 8, 0);
                mmio_write64 (pde_addr, (int) ((uint64) new_pt | PTE_USER_RW));
                pt_base = new_pt;
                return true;
            }
            // Already split into a 4 KiB PT (PS bit 7 == 0)
            if ((pde & PTE_PS) == 0) {
                if (user_dir && (pde & PTE_USER) == 0)
                    mmio_write64 (pde_addr, (int) (pde | PTE_USER_RW));
                pt_base = (int) (pde & PTE_ADDR_MASK);
                return true;
            }
            // Split 2 MiB page into 512 x 4 KiB pages (supervisor-only by default)
            int pt = Pmm.alloc_frame ();
            if (pt == 0)
                return false;
            uint64 region_base = (uint64) (pd_idx << 21);
            for (int i = 0; i < 512; i++) {
                mmio_write64 (pt + i * 8, (int) ((region_base + (uint64) (i * 4096)) | PTE_SUP_RW));
            }
            mmio_write64 (pde_addr, (int) ((uint64) pt | (user_dir ? PTE_USER_RW : PTE_SUP_RW)));
            pt_base = pt;
            return true;
        }

        private static bool ensure_pt (int addr, out int pt_base) {
            return ensure_pt_in_pd (KernelLayout.PD, addr, false, out pt_base);
        }

        // A user address space is the low window plus the kernel's own high
        // PML4 entries, so a task runs with the kernel mapped: under Limine the
        // image lives in the higher half (PML4[511]) and Pmm frames can sit
        // above the 1 GiB identity map, and without those entries the first
        // syscall from a user task would fault (docs/10 §5.10).
        //
        // The low window is private: it gets copies of the low page tables with
        // the user bit cleared, and a mapping only becomes user-accessible when
        // map_user_* grants it. Everything above is shared with the kernel and
        // supervisor-only, so destroy_user_space never frees it.
        public static int create_user_space () {
            int pml4 = Pmm.alloc_frame ();
            int pdpt = Pmm.alloc_frame ();
            int pd = Pmm.alloc_frame ();
            if (pml4 == 0 || pdpt == 0 || pd == 0) {
                if (pml4 != 0) Pmm.free_frame (pml4);
                if (pdpt != 0) Pmm.free_frame (pdpt);
                if (pd != 0) Pmm.free_frame (pd);
                return 0;
            }
            for (int i = 0; i < 512; i++) {
                int pde = mmio_read64 (KernelLayout.PD + i * 8);
                if ((pde & 0x01) != 0 && (pde & 0x80) == 0) {
                    // Clone already-split 4 KiB PT (e.g. page 0 unmapped)
                    int src_pt = pde & ~0xFFF;
                    int dst_pt = Pmm.alloc_frame ();
                    if (dst_pt == 0) {
                        mmio_write64 (pd + i * 8, 0);
                        continue;
                    }
                    for (int j = 0; j < 512; j++) {
                        mmio_write64 (dst_pt + j * 8, mmio_read64 (src_pt + j * 8) & ~0x04);
                    }
                    mmio_write64 (pd + i * 8, dst_pt | 0x03);
                } else {
                    mmio_write64 (pd + i * 8, pde & ~0x04);
                }
            }
            mmio_write64 (pdpt + 0, pd | 0x07);
            // PDPT[1] (1..2 GiB) is reserved as each user space's private VA
            // arena (allocated on demand by map_user_4k_phys64); PDPT[2..511]
            // inherit the direct map above 2 GiB (supervisor-only).
            mmio_write64 (pdpt + 8, 0);
            for (int i = 2; i < 512; i++) {
                uint64 e = Dmap.read_phys ((uint64) (KernelLayout.PDPT + i * 8));
                mmio_write64 (pdpt + i * 8, (int) (e & ~PTE_USER));
            }
            mmio_write64 (pml4 + 0, pdpt | 0x07);
            vmm_high_entries = 0;
            int kernel = vmm_kernel_cr3;
            if (kernel != 0) {
                for (int i = 1; i < 512; i++) {
                    uint64 e = Dmap.read_phys ((uint64) (kernel + i * 8));
                    if ((e & PTE_PRESENT) != 0) {
                        mmio_write64 (pml4 + i * 8, (int) (e & ~PTE_USER));
                        vmm_high_entries = vmm_high_entries + 1;
                    }
                }
            }
            return pml4;
        }

        public static void destroy_user_space (int cr3) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return;
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            if (pdpt != 0) {
                int pd = mmio_read64 (pdpt) & ~0xFFF;
                if (pd != 0) {
                    for (int i = 0; i < 512; i++) {
                        int pde = mmio_read64 (pd + i * 8);
                        if ((pde & 0x01) != 0 && (pde & 0x80) == 0) {
                            int pt = pde & ~0xFFF;
                            if (pt != 0)
                                Pmm.free_frame (pt);
                        }
                    }
                    Pmm.free_frame (pd);
                }
                // Free private user VA arena PD/PTs in PDPT[1] if allocated.
                uint64 pd1_e = Dmap.read_phys ((uint64) (pdpt + 8));
                if ((pd1_e & PTE_PRESENT) != 0 && (pd1_e & PTE_PS) == 0) {
                    uint64 pd1 = pd1_e & ~(uint64) 0xFFF;
                    for (int i = 0; i < 512; i++) {
                        uint64 pde1 = Dmap.read_phys (pd1 + (uint64) (i * 8));
                        if ((pde1 & PTE_PRESENT) != 0 && (pde1 & PTE_PS) == 0) {
                            uint64 pt1 = pde1 & ~(uint64) 0xFFF;
                            if (pt1 != 0)
                                Pmm.free_frame64 (pt1);
                        }
                    }
                    Pmm.free_frame64 (pd1);
                }
                Pmm.free_frame (pdpt);
            }
            Pmm.free_frame (cr3);
        }

        // Boot-time proof that a user address space can run kernel code: called
        // while the CPU is on a freshly built PML4, so the print (kernel code,
        // stack, console buffers, framebuffer) is the test.
        public static void self_test_mark () {
            print ("usp:on-user-cr3=1\n");
        }

        // A write/read roundtrip on kernel memory from this space.
        public static int self_test_reads () {
            mmio_write32 (KernelLayout.TICK, 0x5A5A1234);
            if (mmio_read32 (KernelLayout.TICK) == 0x5A5A1234)
                return 1;
            return 0;
        }

        public static uint64 virt_to_phys64 (int cr3, uint64 vaddr) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return vaddr;
            if (vaddr >= (uint64) 0x80000000)
                return 0;
            int saved = vmm_read_cr3 ();
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (vmm_kernel_cr3);
            uint64 pdpt = Dmap.read_phys ((uint64) cr3) & ~(uint64) 0xFFF;
            uint64 res = 0;
            if (pdpt != 0) {
                int pdpt_idx = (int) ((vaddr >> 30) & 0x1FF);
                uint64 pdpte = Dmap.read_phys (pdpt + (uint64) (pdpt_idx * 8));
                if ((pdpte & PTE_PRESENT) != 0) {
                    uint64 pd = pdpte & ~(uint64) 0xFFF;
                    int pd_idx = (int) ((vaddr >> 21) & 0x1FF);
                    uint64 pde = Dmap.read_phys (pd + (uint64) (pd_idx * 8));
                    if ((pde & PTE_PRESENT) != 0) {
                        if ((pde & PTE_PS) != 0) {
                            res = (pde & ~(uint64) 0x1FFFFF) | (vaddr & (uint64) 0x1FFFFF);
                        } else {
                            uint64 pt = pde & ~(uint64) 0xFFF;
                            int pt_idx = (int) ((vaddr >> 12) & 0x1FF);
                            uint64 pte = Dmap.read_phys (pt + (uint64) (pt_idx * 8));
                            if ((pte & PTE_PRESENT) != 0)
                                res = (pte & ~(uint64) 0xFFF) | (vaddr & (uint64) 0xFFF);
                        }
                    }
                }
            }
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (saved);
            return res;
        }

        public static bool map_user_4k_phys64 (int cr3, uint64 vaddr, uint64 paddr, int flags = 0x07) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return false;
            if (vaddr >= (uint64) 0x80000000)
                return false;
            uint64 va = vaddr & ~(uint64) 0xFFF;
            uint64 pa = paddr & ~(uint64) 0xFFF;
            uint64 pf = (flags == 0x05) ? PTE_USER_RO : ((flags == 0x03) ? PTE_SUP_RW : PTE_USER_RW);
            int pdpt_idx = (int) ((va >> 30) & 0x1FF);
            if (pdpt_idx == 0) {
                int saved0 = vmm_read_cr3 ();
                if (saved0 != vmm_kernel_cr3)
                    vmm_write_cr3 (vmm_kernel_cr3);
                uint64 pdpt0 = Dmap.read_phys ((uint64) cr3) & ~(uint64) 0xFFF;
                uint64 pd0 = Dmap.read_phys (pdpt0) & ~(uint64) 0xFFF;
                int pt_base = 0;
                bool ok = ensure_pt_in_pd ((int) pd0, (int) va, true, out pt_base);
                if (ok) {
                    int pt_idx0 = (int) ((va >> 12) & 0x1FF);
                    Dmap.write_phys ((uint64) pt_base + (uint64) (pt_idx0 * 8), pa | pf);
                }
                if (saved0 != vmm_kernel_cr3)
                    vmm_write_cr3 (saved0);
                if (ok && vmm_read_cr3 () == cr3)
                    vmm_invlpg64 (va);
                return ok;
            }
            // Private user VA arena in PDPT[1] (0x4000_0000..0x7FFF_FFFF)
            int saved = vmm_read_cr3 ();
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (vmm_kernel_cr3);
            uint64 pdpt = Dmap.read_phys ((uint64) cr3) & ~(uint64) 0xFFF;
            bool ok1 = false;
            if (pdpt != 0) {
                uint64 pdpte = Dmap.read_phys (pdpt + 8);
                uint64 pd1 = 0;
                if ((pdpte & PTE_PRESENT) == 0) {
                    pd1 = Pmm.alloc_frame64 ();
                    if (pd1 != 0)
                        Dmap.write_phys (pdpt + 8, pd1 | PTE_USER_RW);
                } else {
                    pd1 = pdpte & ~(uint64) 0xFFF;
                }
                if (pd1 != 0) {
                    int pd_idx = (int) ((va >> 21) & 0x1FF);
                    uint64 pde = Dmap.read_phys (pd1 + (uint64) (pd_idx * 8));
                    uint64 pt1 = 0;
                    if ((pde & PTE_PRESENT) == 0) {
                        pt1 = Pmm.alloc_frame64 ();
                        if (pt1 != 0)
                            Dmap.write_phys (pd1 + (uint64) (pd_idx * 8), pt1 | PTE_USER_RW);
                    } else if ((pde & PTE_PS) == 0) {
                        pt1 = pde & ~(uint64) 0xFFF;
                    }
                    if (pt1 != 0) {
                        int pt_idx = (int) ((va >> 12) & 0x1FF);
                        Dmap.write_phys (pt1 + (uint64) (pt_idx * 8), pa | pf);
                        ok1 = true;
                    }
                }
            }
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (saved);
            if (ok1 && vmm_read_cr3 () == cr3)
                vmm_invlpg64 (va);
            return ok1;
        }

        // Maps `count` non-contiguous physical frames (from Pmm.alloc_frame64)
        // into contiguous user virtual memory starting at `va_base`. Rolls back
        // completely on any allocation or page-table failure (HW-02).
        public static bool map_frames_va (int cr3, uint64 va_base, int count) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 () || count <= 0)
                return false;
            int saved = vmm_read_cr3 ();
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (vmm_kernel_cr3);
            for (int i = 0; i < count; i++) {
                uint64 pa = Pmm.alloc_frame64 ();
                if (pa == 0 || !map_user_4k_phys64 (cr3, va_base + (uint64) i * 4096, pa, 0x07)) {
                    if (pa != 0)
                        Pmm.free_frame64 (pa);
                    for (int k = 0; k < i; k++) {
                        uint64 va_k = va_base + (uint64) k * 4096;
                        uint64 pa_k = virt_to_phys64 (cr3, va_k);
                        unmap_user_4k (cr3, (int) va_k);
                        if (pa_k != 0)
                            Pmm.free_frame64 (pa_k);
                    }
                    if (saved != vmm_kernel_cr3)
                        vmm_write_cr3 (saved);
                    return false;
                }
            }
            if (saved != vmm_kernel_cr3)
                vmm_write_cr3 (saved);
            return true;
        }

        public static int virt_to_phys (int cr3, int vaddr) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return vaddr;
            if (vaddr < 0 || vaddr >= MAX_SPLIT_ADDR)
                return 0;
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            if (pdpt == 0)
                return 0;
            int pd = mmio_read64 (pdpt) & ~0xFFF;
            if (pd == 0)
                return 0;
            int pde = mmio_read64 (pd + (vaddr >> 21) * 8);
            if ((pde & 0x01) == 0)
                return 0;
            if ((pde & 0x80) != 0)
                return (pde & ~0x1FFFFF) | (vaddr & 0x1FFFFF);
            int pt = pde & ~0xFFF;
            int pte = mmio_read64 (pt + ((vaddr >> 12) & 0x1FF) * 8);
            if ((pte & 0x01) == 0)
                return 0;
            return (pte & ~0xFFF) | (vaddr & 0xFFF);
        }

        public static void map_user_4k_phys (int cr3, int vaddr, int paddr, int flags = 0x07) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return;
            int va = vaddr & ~0xFFF;
            int pa = paddr & ~0xFFF;
            uint64 pf = (flags == 0x05) ? PTE_USER_RO : ((flags == 0x03) ? PTE_SUP_RW : PTE_USER_RW);
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            int pd = mmio_read64 (pdpt) & ~0xFFF;
            int pt_base = 0;
            if (!ensure_pt_in_pd (pd, va, true, out pt_base))
                return;
            int pt_idx = (va >> 12) & 0x1FF;
            mmio_write64 (pt_base + pt_idx * 8, (int) ((uint64) pa | pf));
            if (vmm_read_cr3 () == cr3)
                vmm_invlpg (va);
        }

        public static void map_user_4k (int cr3, int addr) {
            map_user_4k_phys (cr3, addr, addr, 0x07);
        }

        public static void map_user_4k_ro (int cr3, int addr) {
            map_user_4k_phys (cr3, addr, addr, 0x05);
        }

        // Supervisor RW mapping for frames whose user mapping was just removed.
        // Pmm writes free-list metadata into the frame itself, so releasing it
        // while the owning CR3 is active needs the frame reachable from ring 0.
        public static void map_supervisor_range (int cr3, int start, int size) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 () || size <= 0)
                return;
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            for (int p = first; p <= last; p += 4096)
                map_user_4k_phys (cr3, p, p, 0x03);
        }

        public static void unmap_user_4k (int cr3, int addr) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 ())
                return;
            int aligned = addr & ~0xFFF;
            if (aligned >= KernelLayout.USER_ARENA_BASE) {
                int saved = vmm_read_cr3 ();
                if (saved != vmm_kernel_cr3)
                    vmm_write_cr3 (vmm_kernel_cr3);
                uint64 pdpt1 = Dmap.read_phys ((uint64) cr3) & ~(uint64) 0xFFF;
                if (pdpt1 != 0) {
                    uint64 pdpte = Dmap.read_phys (pdpt1 + 8);
                    if ((pdpte & PTE_PRESENT) != 0 && (pdpte & PTE_PS) == 0) {
                        uint64 pd1 = pdpte & ~(uint64) 0xFFF;
                        int pd_idx = (aligned >> 21) & 0x1FF;
                        uint64 pde = Dmap.read_phys (pd1 + (uint64) (pd_idx * 8));
                        if ((pde & PTE_PRESENT) != 0 && (pde & PTE_PS) == 0) {
                            uint64 pt1 = pde & ~(uint64) 0xFFF;
                            int pt_idx = (aligned >> 12) & 0x1FF;
                            Dmap.write_phys (pt1 + (uint64) (pt_idx * 8), 0);
                        }
                    }
                }
                if (saved != vmm_kernel_cr3)
                    vmm_write_cr3 (saved);
                if (vmm_read_cr3 () == cr3)
                    vmm_invlpg (aligned);
                return;
            }
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            int pd = mmio_read64 (pdpt) & ~0xFFF;
            int pt_base = 0;
            if (!ensure_pt_in_pd (pd, aligned, true, out pt_base))
                return;
            int pt_idx = (aligned >> 12) & 0x1FF;
            // Revoke user access while keeping the kernel's supervisor identity map
            // intact so PMM/VMM can reuse the frame while this CR3 is active.
            mmio_write64 (pt_base + pt_idx * 8, (aligned == 0) ? 0 : (aligned | 0x03));
            if (vmm_read_cr3 () == cr3)
                vmm_invlpg (aligned);
        }

        public static void map_user_range (int cr3, int start, int size) {
            if (size <= 0)
                return;
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            for (int p = first; p <= last; p += 4096) {
                map_user_4k (cr3, p);
            }
        }

        public static void map_user_range_ro (int cr3, int start, int size) {
            if (size <= 0)
                return;
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            for (int p = first; p <= last; p += 4096) {
                map_user_4k_ro (cr3, p);
            }
        }

        // Downgrades already-mapped user pages to read-only without ever
        // granting USER access to unmapped or supervisor-only pages.
        public static void protect_user_range_ro (int cr3, int start, int size) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 () || size <= 0)
                return;
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            if (pdpt == 0)
                return;
            int pd = mmio_read64 (pdpt) & ~0xFFF;
            if (pd == 0)
                return;
            int cur = vmm_read_cr3 ();
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            for (int p = first; p <= last; p += 4096) {
                if (p < 0 || p >= MAX_SPLIT_ADDR)
                    continue;
                int pde = mmio_read64 (pd + (p >> 21) * 8);
                if ((pde & 0x05) != 0x05 || (pde & 0x80) != 0)
                    continue;
                int pt = pde & ~0xFFF;
                int idx = (p >> 12) & 0x1FF;
                int pte = mmio_read64 (pt + idx * 8);
                if ((pte & 0x05) == 0x05 && (pte & 0x02) != 0) {
                    mmio_write64 (pt + idx * 8, pte & ~0x02);
                    if (cur == cr3)
                        vmm_invlpg (p);
                }
            }
        }

        public static void unmap_user_range (int cr3, int start, int size) {
            if (size <= 0)
                return;
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            for (int p = first; p <= last; p += 4096) {
                unmap_user_4k (cr3, p);
            }
        }

        // All-or-nothing variant of map_user_range: returns the number of 4 KiB
        // pages mapped, or 0 when any of them could not be mapped (the pages it
        // already touched are unmapped again). A caller that gets 0 must free the
        // frames it just allocated - an unmapped buffer must never reach userland,
        // because the first write to it would be a #PF instead of an error code.
        public static int map_user_range_checked (int cr3, int start, int size) {
            if (cr3 == 0 || cr3 == Vmm.kernel_cr3 () || size <= 0)
                return 0;
            int first = start & ~0xFFF;
            int last = (start + size - 1) & ~0xFFF;
            int mapped = 0;
            for (int p = first; p <= last; p += 4096) {
                if (!map_user_4k_checked (cr3, p)) {
                    for (int q = first; q < p; q += 4096)
                        unmap_user_4k (cr3, q);
                    return 0;
                }
                mapped = mapped + 1;
            }
            return mapped;
        }

        private static bool map_user_4k_checked (int cr3, int addr) {
            int aligned = addr & ~0xFFF;
            int pdpt = mmio_read64 (cr3) & ~0xFFF;
            int pd = mmio_read64 (pdpt) & ~0xFFF;
            int pt_base = 0;
            if (!ensure_pt_in_pd (pd, aligned, true, out pt_base))
                return false;
            int pt_idx = (aligned >> 12) & 0x1FF;
            mmio_write64 (pt_base + pt_idx * 8, aligned | 0x07);
            if (vmm_read_cr3 () == cr3)
                vmm_invlpg (aligned);
            return true;
        }

        public static void unmap_4k (int addr) {
            int aligned = addr & ~0xFFF;
            int pt_base = 0;
            if (!ensure_pt (aligned, out pt_base))
                return;
            int pt_idx = (aligned >> 12) & 0x1FF;
            mmio_write64 (pt_base + pt_idx * 8, 0);
            vmm_invlpg (aligned);
        }

        public static void map_4k (int addr) {
            int aligned = addr & ~0xFFF;
            int pt_base = 0;
            if (!ensure_pt (aligned, out pt_base))
                return;
            int pt_idx = (aligned >> 12) & 0x1FF;
            mmio_write64 (pt_base + pt_idx * 8, aligned | 0x03);
            vmm_invlpg (aligned);
        }

        private static void init_mmio_window () {
            uint64 kcr3 = (uint64) vmm_kernel_cr3 & ~(uint64) 0xFFF;
            if (kcr3 == 0)
                return;
            uint64 pml4e = Dmap.read_phys (kcr3 + (uint64) (MMIO_PML4_IDX * 8));
            uint64 pdpt = 0;
            if ((pml4e & PTE_PRESENT) == 0) {
                int f = Pmm.alloc_frame ();
                if (f == 0)
                    return;
                pdpt = (uint64) f;
                Dmap.write_phys (kcr3 + (uint64) (MMIO_PML4_IDX * 8), pdpt | PTE_SUP_RW);
            } else {
                pdpt = pml4e & ~(uint64) 0xFFF;
            }
            uint64 pdpte = Dmap.read_phys (pdpt);
            uint64 pd = 0;
            if ((pdpte & PTE_PRESENT) == 0) {
                int f = Pmm.alloc_frame ();
                if (f == 0)
                    return;
                pd = (uint64) f;
                Dmap.write_phys (pdpt, pd | PTE_SUP_RW);
            } else {
                pd = pdpte & ~(uint64) 0xFFF;
            }
            mmio_pd_pa = pd;
        }

        // Maps a physical MMIO range [phys, phys + size) — including 64-bit BARs
        // above 4 GiB — into the kernel MMIO window at 0xFFFF_C000_0000_0000 in
        // 2 MiB uncacheable slots, and returns its 64-bit kernel VA (0 on failure).
        public static uint64 map_mmio_region (uint64 phys, uint64 size) {
            if (mmio_pd_pa == 0 || size == 0)
                return 0;
            uint64 off = phys & (uint64) 0x1FFFFF;
            uint64 base_2m = phys & ~(uint64) 0x1FFFFF;
            uint64 end_2m = (phys + size + (uint64) 0x1FFFFF) & ~(uint64) 0x1FFFFF;
            int slots = (int) ((end_2m - base_2m) >> 21);
            if (slots <= 0 || mmio_next_slot + slots > MMIO_SLOTS)
                return 0;
            int start_slot = mmio_next_slot;
            mmio_next_slot = mmio_next_slot + slots;
            for (int i = 0; i < slots; i++) {
                uint64 pa = base_2m + (uint64) i * (uint64) 0x200000;
                Dmap.write_phys (mmio_pd_pa + (uint64) ((start_slot + i) * 8),
                                 pa | PTE_SUP_RW | PTE_PS | PTE_PCD);
            }
            vmm_write_cr3 (vmm_read_cr3 ());
            return KernelLayout.MMIO_WINDOW_BASE + (uint64) start_slot * (uint64) 0x200000 + off;
        }

        public static void map_mmio_2m (int phys) {
            int pdpt_idx = (phys >> 30) & 0x1FF;
            if (pdpt_idx != 3)
                return;
            uint64 cr3 = (uint64) ((vmm_kernel_cr3 != 0) ? vmm_kernel_cr3 : vmm_read_cr3 ()) & ~(uint64) 0xFFF;
            uint64 pml4e0 = Dmap.read_phys (cr3);
            if ((pml4e0 & PTE_PRESENT) == 0)
                return;
            uint64 pdpt = pml4e0 & ~(uint64) 0xFFF;
            uint64 pd3 = (uint64) KernelLayout.PD3;
            uint64 pdpt_e = Dmap.read_phys (pdpt + (uint64) (pdpt_idx * 8));
            if ((pdpt_e & PTE_PRESENT) == 0) {
                for (int i = 0; i < 512; i++)
                    Dmap.write_phys (pd3 + (uint64) (i * 8), 0);
                Dmap.write_phys (pdpt + (uint64) (pdpt_idx * 8), pd3 | PTE_SUP_RW);
            } else {
                pd3 = pdpt_e & ~(uint64) 0xFFF;
            }
            uint64 base_2m = (uint64) phys & (uint64) 0xFFE00000;
            int pd_idx = (int) ((base_2m >> 21) & 0x1FF);
            Dmap.write_phys (pd3 + (uint64) (pd_idx * 8), base_2m | PTE_SUP_RW | PTE_PS);
            vmm_write_cr3 (vmm_read_cr3 ());
        }

        public static void init () {
            vmm_kernel_cr3 = vmm_read_cr3 ();
            // Unmap page 0 (0x0000..0x0FFF) so any NULL pointer dereference triggers #PF
            unmap_4k (0);
            init_mmio_window ();
        }
    }
}
