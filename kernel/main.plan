// PlanetOS freestanding kernel entry point.

using Planet.Rt;
using Planet.Kernel;

sealed class KernelBanner {
    public string name;
    public int major;
    public int minor;

    public KernelBanner (string name, int major, int minor) {
        this.name = name;
        this.major = major;
        this.minor = minor;
    }

    public void announce () {
        print (@"$(this.name) v$(this.major).$(this.minor) booted in x86-64 Long Mode (freestanding Vala + planc)\n");
    }
}

async void ticker_task (Channel<int> ch, int target) {
    int last = 0;
    while (last < target) {
        int cur = Hal.ticks ();
        if (cur > last) {
            last = cur;
            ch.send (cur);
        } else {
            cpu_hlt ();
            yield;
        }
    }
    ch.close ();
}

async void logger_task (Channel<int> ch, int target) {
    for (int i = 0; i < target; i++) {
        var t = yield ch.recv ();
        print (@"irq0 tick=$t\n");
    }
}

int main () {
    cpu_enable_sse ();
    serial_init ();
    // The kernel CR3 is whatever the bootloader installed: 0x100000 from the
    // Multiboot1 trampoline, Limine's own PML4 under UEFI. Capture it before
    // Pmm.init can ask "am I in kernel space?".
    Vmm.capture_kernel_cr3 ();
    Vga.init ();
    var b = new KernelBanner ("PlanetOS", 0, 1);
    b.announce ();
    // The structures the compiler cannot place (page tables, rings, tables)
    // come from a fixed window: refuse to run on a window that overlaps itself
    // or runs into the boot stack / PMM / image.
    int layout_code = KernelLayout.verify ();
    print (@"layout:ok=$(layout_code == 0 ? 1 : 0)\n");
    Klog.write (Klog.CAT_BOOT, layout_code == 0 ? Klog.LVL_INFO : Klog.LVL_ERROR,
                layout_code == 0 ? "low-memory window verified" : "low-memory window broken");
    if (layout_code != 0) {
        print (@"layout:fail=$(layout_code)\n");
        while (true) {
            cpu_hlt ();
        }
    }
    Sched.clear_boot_state ();
    Hal.print_cpu_vendor ();
    if (Hal.report_cpu_level () != 0) {
        // D-20: this build emits AVX2 unconditionally in `Fb.copy_fast` and in
        // the math kernels, so a CPU below x86-64-v3 would fault on the first
        // vector copy. Stop here with the diagnostic already on both consoles.
        while (true) {
            cpu_hlt ();
        }
    }
    print (@"cpu:simd sse41=$(Hal.has_sse41 () ? 1 : 0) avx2=$(Hal.has_avx2 () ? 1 : 0)\n");
    Hal.init_interrupts ();
    Fbcon.install ();
    Pmm.init ();
    // The direct map goes right after the allocator (it needs frames for the
    // intermediate tables) and before anything that reads firmware memory above
    // the 1 GiB identity map: ACPI tables live there on a 2 GiB machine.
    Dmap.init ();
    // Now that RAM >= 1 GiB is identity-mapped, add high memory to the PMM pool.
    Pmm.init_high ();
    // ACPI before Vmm.init: the EBDA pointer lives at 0x40E, inside page 0,
    // which Vmm.init unmaps on purpose to catch NULL dereferences. The boot
    // page tables still map it here, and the parser needs nothing else.
    Acpi.init ();
    Vmm.init ();
    Pci.init ();
    Env.init ();
    Ramfs.init ();
    Syscalls.init ();

    // Every address space has to see the kernel, or the first syscall from a
    // user task faults (docs/10 §5.10). Build one and run on it: the print
    // itself is the test, because the code, the console buffers, the stack and
    // the framebuffer (HHDM or identity) all have to be reachable from it.
    int usp = Vmm.create_user_space ();
    if (usp == 0) {
        print ("usp:ok=0\n");
    } else {
        int saved_cr3 = vmm_read_cr3 ();
        vmm_write_cr3 (usp);
        Vmm.self_test_mark ();
        int reads = Vmm.self_test_reads ();
        vmm_write_cr3 (saved_cr3);
        Vmm.destroy_user_space (usp);
        print (@"usp:ok=1 kernel_reads=$reads high=$(Vmm.high_entries ())\n");
    }

    int g1 = invoke_syscall (6, 0, 0, 0);
    int g2 = invoke_syscall (15, 3, 0, 16);
    int g3 = invoke_syscall (30, 0x10, 4, 0);
    bool guard_ok = (g1 == -1) && (g2 == -1) && (g3 == -1);
    print (@"sysguard:ok=$(guard_ok ? 1 : 0)\n");
    Keyboard.init ();
    Mouse.init ();

    int f0 = Pmm.free_frames ();
    int p1 = invoke_syscall (3, 0, 0, 0);
    int p2 = invoke_syscall (3, 0, 0, 0);
    print (@"pmm:free=$f0 p1=$p1 p2=$p2\n");
    invoke_syscall (4, p1, 0, 0);
    invoke_syscall (4, p2, 0, 0);
    int f1 = Pmm.free_frames ();
    print (@"pmm:restored=$(f1 == f0 ? 1 : 0)\n");

    var ch = new Channel<int> ();
    ticker_task.begin (ch, 3);
    logger_task.begin (ch, 3);
    Async.run ();

    int sc_ticks = invoke_syscall (2, 0, 0, 0);
    print (@"sys:ticks=$sc_ticks\n");

    int kb_empty = Keyboard.poll_scancode ();
    int kb_a = Keyboard.scancode_to_ascii (0x1E);
    print (@"kb:ok=$(kb_empty == -1 && kb_a == 'a' ? 1 : 0)\n");

    bool ata_ok = Ata.init ();
    if (ata_ok)
        print (@"ata:sectors=$(Ata.total_sectors ()) lba48=$(Ata.has_lba48 () ? 1 : 0)\n");

    // C2: the virtio-blk path is the IRQ-driven one; ATA stays as the fallback
    // for images that do not expose the device.
    bool blk_ok = VirtioBlk.init ();
    if (VirtioBlk.is_present ())
        print (@"blk:sectors=$(VirtioBlk.capacity_sectors ()) irq=$(blk_ok ? 1 : 0)\n");

    bool net_ok = VirtioNet.init ();
    if (VirtioNet.is_present ())
        print (@"net:mac=$(VirtioNet.mac_byte (0)):$(VirtioNet.mac_byte (1)):$(VirtioNet.mac_byte (2)):$(VirtioNet.mac_byte (3)):$(VirtioNet.mac_byte (4)):$(VirtioNet.mac_byte (5)) up=$(net_ok ? 1 : 0)\n");

    VirtioGpu.init ();
    if (VirtioGpu.is_present ()) {
        print (@"virtio_gpu:found=1 w=$(VirtioGpu.display_width ()) h=$(VirtioGpu.display_height ()) virgl=$(VirtioGpu.has_virgl () ? 1 : 0) blob=$(VirtioGpu.has_blob () ? 1 : 0) ctx=$(VirtioGpu.has_ctx_init () ? 1 : 0) venus=$(VirtioGpu.has_venus () ? 1 : 0)\n");
        Klog.info (Klog.CAT_GPU, @"present virgl=$(VirtioGpu.has_virgl () ? 1 : 0) blob=$(VirtioGpu.has_blob () ? 1 : 0) venus=$(VirtioGpu.has_venus () ? 1 : 0)");
        Vga.activate_virtio_console ();
    } else {
        Klog.info (Klog.CAT_GPU, "no virtio-gpu device, using VGA");
    }

    bool xmounted = Xfs.mount ();
    if (!xmounted) {
        var mdev = MemBlockDev.boot_module ();
        if (mdev != null) {
            xmounted = Xfs.mount_dev ((!) mdev);
            print (@"ramdisk:size_kb=$((int) (MemBlockDev.boot_module_size () >> 10)) xfs=$(xmounted ? 1 : 0)\n");
        }
    }
    int xok = xmounted ? 1 : 0;
    print (@"xfs:mounted=$xok\n");
    if (xok == 1) {
        int xbuf = Pmm.alloc_frame ();
        // Write "hello.txt" into xbuf+1024 to test SYS_OPEN / SYS_READ / SYS_CONSOLE_WRITE
        int nbuf = xbuf + 1024;
        mmio_write8 (nbuf + 0, 'h');
        mmio_write8 (nbuf + 1, 'e');
        mmio_write8 (nbuf + 2, 'l');
        mmio_write8 (nbuf + 3, 'l');
        mmio_write8 (nbuf + 4, 'o');
        mmio_write8 (nbuf + 5, '.');
        mmio_write8 (nbuf + 6, 't');
        mmio_write8 (nbuf + 7, 'x');
        mmio_write8 (nbuf + 8, 't');
        int fd = invoke_syscall (6, nbuf, 9, 0);
        int sz = invoke_syscall (9, fd, 0, 0);
        int nr = invoke_syscall (7, fd, xbuf, 128);
        print (@"xfs:fd=$fd sz=$sz nr=$nr\n");
        if (nr > 0)
            invoke_syscall (1, xbuf, nr, 0);
        invoke_syscall (8, fd, 0, 0);
        Pmm.free_frame (xbuf);
    }

    print ("kernel:ok\n");

    if (xok == 1) {
        int nbuf2 = Pmm.alloc_frame ();
        // Try shell.elf first, then init.elf
        mmio_write8 (nbuf2 + 0, 's');
        mmio_write8 (nbuf2 + 1, 'h');
        mmio_write8 (nbuf2 + 2, 'e');
        mmio_write8 (nbuf2 + 3, 'l');
        mmio_write8 (nbuf2 + 4, 'l');
        mmio_write8 (nbuf2 + 5, '.');
        mmio_write8 (nbuf2 + 6, 'e');
        mmio_write8 (nbuf2 + 7, 'l');
        mmio_write8 (nbuf2 + 8, 'f');
        int efd = invoke_syscall (6, nbuf2, 9, 0);
        if (efd < 0) {
            mmio_write8 (nbuf2 + 0, 'i');
            mmio_write8 (nbuf2 + 1, 'n');
            mmio_write8 (nbuf2 + 2, 'i');
            mmio_write8 (nbuf2 + 3, 't');
            mmio_write8 (nbuf2 + 4, '.');
            mmio_write8 (nbuf2 + 5, 'e');
            mmio_write8 (nbuf2 + 6, 'l');
            mmio_write8 (nbuf2 + 7, 'f');
            efd = invoke_syscall (6, nbuf2, 8, 0);
        }
        Pmm.free_frame (nbuf2);
        if (efd >= 0) {
            int esz = invoke_syscall (9, efd, 0, 0);
            int pages = (esz + 4095) / 4096;
            int ebuf = Pmm.alloc_contiguous (pages);
            print (@"exec:shell esz=$esz ebuf=$ebuf\n");
            if (ebuf != 0) {
                int got = 0;
                while (got < esz) {
                    int r = invoke_syscall (7, efd, ebuf + got, esz - got);
                    if (r <= 0)
                        break;
                    got = got + r;
                }
                invoke_syscall (8, efd, 0, 0);
                if (got == esz) {
                    Sched.init ();
                    // The mirror window is not part of the kernel image, so its
                    // bitmaps have to be cleared explicitly before any task can
                    // ask for a shared mapping.
                    mirror_init ();
                    ElfLoader.load_and_run (ebuf, esz);
                }
            }
        } else {
            print ("exec:shell not found\n");
        }
    }

    if (xok == 0) {
        qemu_debug_exit (0);
        print ("kernel:no_root_fs; halting\n");
        cpu_irq_save ();
        while (true) {
            cpu_hlt ();
        }
    }
    invoke_syscall (11, 0, 0, 0);
    return 0;
}
