// Bare-metal x86-64 HAL: memory access, CPUID, IDT, PIC 8259, PIT 100Hz timer.

using Planet.Rt;

namespace Planet.Kernel {

    [AsmBody(@"
        mov %rsi, (%rdi)
        ret
    ")]
    public extern void mmio_write64 (int addr, int val);

    [AsmBody(@"
        mov %si, (%rdi)
        ret
    ")]
    public extern void mmio_write16 (int addr, int val);

    [AsmBody(@"
        mov %sil, (%rdi)
        ret
    ")]
    public extern void mmio_write8 (int addr, int val);

    [AsmBody(@"
        mov (%rdi), %rax
        ret
    ")]
    public extern int mmio_read64 (int addr);

    [AsmBody(@"
        mov %edi, %edx
        in %dx, %al
        movzbl %al, %eax
        ret
    ")]
    public extern int port_in8 (int port);

    [AsmBody(@"
        mov %edi, %edx
        mov %esi, %eax
        out %al, %dx
        ret
    ")]
    public extern void port_out8 (int port, int val);

    [AsmBody(@"
        mov %edi, %edx
        in %dx, %eax
        ret
    ")]
    public extern int port_in32 (int port);

    [AsmBody(@"
        mov %edi, %edx
        mov %esi, %eax
        out %eax, %dx
        ret
    ")]
    public extern void port_out32 (int port, int val);

    [AsmBody(@"
        # rdmsr(msr in edi) -> edx:eax, returned in rax
        mov %edi, %ecx
        rdmsr
        shl $32, %rdx
        or %rdx, %rax
        ret
    ")]
    public extern int rdmsr64 (int msr);

    [AsmBody(@"
        # wrmsr(msr in edi, value in rsi)
        mov %edi, %ecx
        mov %rsi, %rax
        mov %rax, %rdx
        shr $32, %rdx
        wrmsr
        ret
    ")]
    public extern void wrmsr64 (int msr, int value);

    [AsmBody(@"
        sti
        ret
    ")]
    public extern void cpu_sti ();

    // Non-consuming check of COM1 Line Status Register (0x3FD) bit 0 (DR).
    // Returns 0 when no UART is present (LSR == 0xFF).
    [AsmBody(@"
        mov $0x3fd, %dx
        in %dx, %al
        cmp $0xff, %al
        je _srx_none
        and $1, %eax
        ret
    _srx_none:
        xor %eax, %eax
        ret
    ")]
    public extern int serial_rx_ready ();

    // Saves RFLAGS and disables maskable interrupts (cli). Must be paired with
    // cpu_irq_restore(flags) so nested callers preserve the prior IF state.
    [AsmBody(@"
        pushfq
        pop %rax
        cli
        ret
    ")]
    public extern uint64 cpu_irq_save ();

    // Restores IF (RFLAGS bit 9 = 0x200) from the value returned by cpu_irq_save().
    [AsmBody(@"
        test $0x200, %rdi
        jz _cir_done
        sti
    _cir_done:
        ret
    ")]
    public extern void cpu_irq_restore (uint64 flags);

    [AsmBody(@"
        hlt
        ret
    ")]
    public extern void cpu_hlt ();

    [AsmBody(@"
        # Habilita SSE/SSE2 en x86-64 (requerido para float/double en userland y kernel):
        # - CR0.EM (bit 2) = 0: desactiva emulacion x87 para permitir instrucciones SSE
        # - CR0.MP (bit 1) = 1: monitor coprocessor
        # - CR4.OSFXSR (bit 9) = 1: habilita FXSAVE/FXRSTOR e instrucciones SSE
        # - CR4.OSXMMEXCPT (bit 10) = 1: habilita excepciones SIMD #XF
        # - Si CPUID.1:ECX[26] (XSAVE)=1: habilita CR4.OSXSAVE (bit 18) + XCR0(x87|SSE|AVX)
        mov %cr0, %rax
        and $0xFFFFFFFB, %eax
        or $0x02, %eax
        mov %rax, %cr0
        mov %cr4, %rax
        or $0x600, %eax
        mov %rax, %cr4
        push %rbx
        mov $1, %eax
        xor %ecx, %ecx
        cpuid
        test $0x04000000, %ecx
        jz .L_no_xsave
        mov %cr4, %rax
        or $0x40000, %eax
        mov %rax, %cr4
        xor %ecx, %ecx
        .byte 0x0f, 0x01, 0xd0
        or $0x07, %eax
        .byte 0x0f, 0x01, 0xd1
    .L_no_xsave:
        pop %rbx
        ret
    ")]
    public extern void cpu_enable_sse ();

    [AsmBody(@"
        push %rbx
        xor %eax, %eax
        cpuid
        mov %ebx, (%rdi)
        mov %edx, 4(%rdi)
        mov %ecx, 8(%rdi)
        movb $0, 12(%rdi)
        pop %rbx
        ret
    ")]
    public extern void cpuid_vendor_raw (int buf_addr);

    [AsmBody(@"
        push %rbx
        mov $1, %eax
        xor %ecx, %ecx
        cpuid
        shr $19, %ecx
        and $1, %ecx
        mov %ecx, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_has_sse41_raw ();

    [AsmBody(@"
        push %rbx
        mov $1, %eax
        xor %ecx, %ecx
        cpuid
        shr $26, %ecx
        and $1, %ecx
        mov %ecx, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_has_xsave_raw ();

    [AsmBody(@"
        push %rbx
        xor %eax, %eax
        cpuid
        cmp $7, %eax
        jb .L_no_avx2
        mov $7, %eax
        xor %ecx, %ecx
        cpuid
        shr $5, %ebx
        and $1, %ebx
        mov %ebx, %eax
        pop %rbx
        ret
    .L_no_avx2:
        xor %eax, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_has_avx2_raw ();

    // --- CPUID leaves for the x86-64-v3 guard (HW-04, docs/10 §4) ----------
    [AsmBody(@"
        push %rbx
        mov $1, %eax
        xor %ecx, %ecx
        cpuid
        mov %ecx, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_leaf1_ecx_raw ();

    [AsmBody(@"
        push %rbx
        mov $1, %eax
        xor %ecx, %ecx
        cpuid
        mov %edx, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_leaf1_edx_raw ();

    // Leaf 7 EBX, or 0 when the CPU's highest leaf is below 7.
    [AsmBody(@"
        push %rbx
        xor %eax, %eax
        cpuid
        cmp $7, %eax
        jb .L_l7_none
        mov $7, %eax
        xor %ecx, %ecx
        cpuid
        mov %ebx, %eax
        pop %rbx
        ret
    .L_l7_none:
        xor %eax, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_leaf7_ebx_raw ();

    // Leaf 0x80000001 ECX (ABM/LZCNT), or 0 when the extended leaf is absent.
    [AsmBody(@"
        push %rbx
        mov $0x80000000, %eax
        xor %ecx, %ecx
        cpuid
        cmp $0x80000001, %eax
        jb .L_le_none
        mov $0x80000001, %eax
        xor %ecx, %ecx
        cpuid
        mov %ecx, %eax
        pop %rbx
        ret
    .L_le_none:
        xor %eax, %eax
        pop %rbx
        ret
    ")]
    public extern int cpuid_ext1_ecx_raw ();


    [AsmBody(@"
        push %rax
        push %rdx
        mov $0x106000, %rax
        incq (%rax)
        mov $0x20, %al
        out %al, $0x20
        pop %rdx
        pop %rax
        iretq
    ")]
    public extern void isr_irq0 ();

    [AsmBody(@"
        # Default spurious/exception handler: send EOI if PIC and iretq
        push %rax
        mov $0x20, %al
        out %al, $0x20
        pop %rax
        iretq
    ")]
    public extern void isr_default ();

    [AsmBody(@"
        lea isr_irq0(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_irq0 ();

    // Exception entry stubs. Vectors 8 (#DF), 10 (#TS), 11 (#NP), 12 (#SS),
    // 13 (#GP), 14 (#PF), and 17 (#AC) have a hardware error code at (%rsp) and
    // faulting RIP at 8(%rsp); all others have RIP directly at (%rsp). All align
    // RSP to 16 bytes before calling fault_dispatch(vec, err, rip, cr2), and
    // halt if it returns.
    [AsmBody(@"
        mov $0, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_de ();

    [AsmBody(@"
        mov $1, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_db ();

    [AsmBody(@"
        mov $2, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_nmi ();

    [AsmBody(@"
        mov $3, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_bp ();

    [AsmBody(@"
        mov $4, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_of ();

    [AsmBody(@"
        mov $5, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_br ();

    [AsmBody(@"
        mov $6, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_ud ();

    [AsmBody(@"
        mov $7, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_nm ();

    [AsmBody(@"
        mov $8, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_df ();

    [AsmBody(@"
        mov $10, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_ts ();

    [AsmBody(@"
        mov $11, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_np ();

    [AsmBody(@"
        mov $12, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_ss ();

    [AsmBody(@"
        mov $13, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_gp ();

    [AsmBody(@"
        mov $14, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        mov %cr2, %rcx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_pf ();

    [AsmBody(@"
        mov $16, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_mf ();

    [AsmBody(@"
        mov $17, %edi
        mov (%rsp), %rsi
        mov 8(%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_ac ();

    [AsmBody(@"
        mov $18, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_mc ();

    [AsmBody(@"
        mov $19, %edi
        xor %esi, %esi
        mov (%rsp), %rdx
        xor %ecx, %ecx
        and $-16, %rsp
        call fault_dispatch
        cli
        hlt
    ")]
    public extern void isr_xm ();

    [AsmBody(@"
        lea isr_de(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_de ();

    [AsmBody(@"
        lea isr_db(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_db ();

    [AsmBody(@"
        lea isr_nmi(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_nmi ();

    [AsmBody(@"
        lea isr_bp(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_bp ();

    [AsmBody(@"
        lea isr_of(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_of ();

    [AsmBody(@"
        lea isr_br(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_br ();

    [AsmBody(@"
        lea isr_ud(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_ud ();

    [AsmBody(@"
        lea isr_nm(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_nm ();

    [AsmBody(@"
        lea isr_df(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_df ();

    [AsmBody(@"
        lea isr_ts(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_ts ();

    [AsmBody(@"
        lea isr_np(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_np ();

    [AsmBody(@"
        lea isr_ss(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_ss ();

    [AsmBody(@"
        lea isr_gp(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_gp ();

    [AsmBody(@"
        lea isr_pf(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_pf ();

    [AsmBody(@"
        lea isr_mf(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_mf ();

    [AsmBody(@"
        lea isr_ac(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_ac ();

    [AsmBody(@"
        lea isr_mc(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_mc ();

    [AsmBody(@"
        lea isr_xm(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_xm ();

    [AsmBody(@"
        lea isr_default(%rip), %rax
        ret
    ")]
    public extern uint64 addr_isr_default ();

    [AsmBody(@"
        lidt (%rdi)
        ret
    ")]
    public extern void load_idt (int idtr_addr);

    [AsmBody(@"
        lgdt (%rdi)
        mov %si, %ax
        ltr %ax
        ret
    ")]
    public extern void load_gdt_tss (int gdtr_addr, int tss_sel);

    [AsmBody(@"
        # Remap 8259 PIC: IRQ 0..7 -> 32..39, IRQ 8..15 -> 40..47
        mov $0x11, %al
        out %al, $0x20
        out %al, $0xA0
        mov $0x20, %al
        out %al, $0x21
        mov $0x28, %al
        out %al, $0xA1
        mov $0x04, %al
        out %al, $0x21
        mov $0x02, %al
        out %al, $0xA1
        mov $0x01, %al
        out %al, $0x21
        out %al, $0xA1
        # Mask all except IRQ0 (timer) and IRQ1 (keyboard) on master, mask all on slave
        mov $0xFC, %al
        out %al, $0x21
        mov $0xFF, %al
        out %al, $0xA1
        # Program PIT channel 0 to ~100 Hz (1193182 / 11932 = 100 Hz -> 0x2E9C)
        mov $0x36, %al
        out %al, $0x43
        mov $0x9C, %al
        out %al, $0x40
        mov $0x2E, %al
        out %al, $0x40
        ret
    ")]
    public extern void pic_pit_init ();

    public sealed class Hal : Object {
        public static void set_tss_rsp0 (int rsp0) {
            mmio_write64 (KernelLayout.TSS_RSP0, rsp0);
        }

        public static int get_tss_rsp0 () {
            return mmio_read64 (KernelLayout.TSS_RSP0);
        }

        public static void init_gdt_tss () {
            // 64-bit GDT. Two layouts have to stay valid at once:
            //   * ours: 0x08 kcode, 0x10 kdata, 0x18 udata, 0x20 ucode, TSS;
            //   * the bootloader's: Limine enters with CS=0x28 and SS/DS=0x30,
            //     and `lgdt` does not reload them, so the same selectors have
            //     to remain code/data here (measured: without this the first
            //     iretq after an interrupt faults with #GP(0x28)).
            // The TSS moves to 0x38, which leaves 0x28/0x30 free for the copies.
            mmio_write64 (KernelLayout.GDT + 0x00, 0);
            mmio_write64 (KernelLayout.GDT + 0x08, 0x00AF9A000000FFFF); // kcode
            mmio_write64 (KernelLayout.GDT + 0x10, 0x00AF92000000FFFF); // kdata
            mmio_write64 (KernelLayout.GDT + 0x18, 0x00AFF2000000FFFF); // udata
            mmio_write64 (KernelLayout.GDT + 0x20, 0x00AFFA000000FFFF); // ucode
            mmio_write64 (KernelLayout.GDT + 0x28, 0x00AF9A000000FFFF); // bootloader CS
            mmio_write64 (KernelLayout.GDT + 0x30, 0x00AF92000000FFFF); // bootloader SS/DS
            for (int i = 0; i < 104; i += 8) {
                mmio_write64 (KernelLayout.TSS + i, 0);
            }
            mmio_write64 (KernelLayout.TSS_RSP0, KernelLayout.STACK_TOP);
            mmio_write16 (KernelLayout.TSS + 102, 104); // iomap_base
            // The descriptor is written field by field: a 64-bit fold of a 32-bit
            // constant is not reliable in this compiler (R-37), and a wrong base
            // here fails silently — `ltr` accepts it, and only the first
            // exception or interrupt *from ring 3* dies, because that is when the
            // CPU reads rsp0 through the base (measured: TR base
            // 0x4000004f00104100, so the first timer interrupt in ring 3 raised
            // #GP, then #DF, then a triple fault).
            int tss = KernelLayout.TSS;
            mmio_write16 (KernelLayout.GDT + 0x38, 103);                    // limit 15:0
            mmio_write16 (KernelLayout.GDT + 0x3A, tss & 0xFFFF);           // base 15:0
            mmio_write8 (KernelLayout.GDT + 0x3C, (tss >> 16) & 0xFF);      // base 23:16
            mmio_write8 (KernelLayout.GDT + 0x3D, 0x89);                    // type: 64-bit TSS, present
            mmio_write8 (KernelLayout.GDT + 0x3E, 0x00);                    // limit 19:16, flags
            mmio_write8 (KernelLayout.GDT + 0x3F, (tss >> 24) & 0xFF);      // base 31:24
            mmio_write64 (KernelLayout.GDT + 0x40, 0);                      // base 63:32: below 4 GiB
            mmio_write16 (KernelLayout.GDTR + 0, 0x4F);
            mmio_write64 (KernelLayout.GDTR + 2, KernelLayout.GDT);
            load_gdt_tss (KernelLayout.GDTR, 0x38);
        }

        public static void set_idt_gate_dpl (int vec, uint64 handler_addr, int dpl3) {
            int entry = KernelLayout.IDT + vec * 16;
            mmio_write16 (entry + 0, (int) (handler_addr & 0xFFFF));
            mmio_write16 (entry + 2, 0x08);
            mmio_write8 (entry + 4, 0);
            mmio_write8 (entry + 5, (dpl3 != 0) ? 0xEE : 0x8E);
            mmio_write16 (entry + 6, (int) ((handler_addr >> 16) & 0xFFFF));
            mmio_write64 (entry + 8, (int) ((handler_addr >> 32) & 0xFFFFFFFF));
        }

        private static void set_idt_gate (int vec, uint64 handler_addr) {
            set_idt_gate_dpl (vec, handler_addr, 0);
        }

        // --- Local APIC -----------------------------------------------------
        // MSI-X delivers a message to the local APIC, so the kernel needs it
        // enabled even though the 8259 still handles the legacy IRQs (C2).
        private static int lapic_base = 0;

        public static bool lapic_init () {
            int apic_base = rdmsr64 (0x1B); // IA32_APIC_BASE
            // QEMU's -cpu max leaves x2APIC enabled, and in that mode the LAPIC
            // registers are MSR-only. This kernel drives them through MMIO, so
            // x2APIC has to go (bit 10) while the global enable stays (bit 11).
            int wanted = (apic_base | 0x800) & ~0x400;
            wrmsr64 (0x1B, wanted);
            apic_base = rdmsr64 (0x1B);
            int apic_phys = apic_base & 0xFFFFF000;
            if (apic_phys == 0)
                return false;
            Vmm.map_mmio_2m (apic_phys);
            lapic_base = apic_phys;
            // Spurious vector 0xFF, then accept every priority (TPR = 0).
            mmio_write32 (lapic_base + 0xF0, 0x1FF);
            mmio_write32 (lapic_base + 0x80, 0);
            return (mmio_read32 (lapic_base + 0xF0) & 0x100) != 0;
        }

        public static int lapic_id () {
            if (lapic_base == 0)
                return 0;
            return (mmio_read32 (lapic_base + 0x20) >> 24) & 0xFF;
        }

        public static void lapic_eoi () {
            if (lapic_base == 0)
                return;
            mmio_write32 (lapic_base + 0xB0, 0);
        }

        // Delivery diagnostics: a latched request sits in IRR, a taken interrupt
        // sits in ISR. `/ 32` and `* 16` pick the dword and the bit inside it.
        public static int lapic_irr (int vec) {
            if (lapic_base == 0)
                return 0;
            int word = mmio_read32 (lapic_base + 0x280 + (vec / 32) * 16);
            return (word >> (vec % 32)) & 1;
        }

        public static int lapic_isr (int vec) {
            if (lapic_base == 0)
                return 0;
            int word = mmio_read32 (lapic_base + 0x100 + (vec / 32) * 16);
            return (word >> (vec % 32)) & 1;
        }

        public static int lapic_tpr () {
            if (lapic_base == 0)
                return 0;
            return mmio_read32 (lapic_base + 0x80) & 0xFF;
        }

        public static void init_interrupts () {
            init_gdt_tss ();
            mmio_write64 (KernelLayout.TICK, 0);
            // The firmware may have left timer/RTC lines routed through the
            // IOAPIC (UEFI does, Multiboot1 does not). Mask every redirection
            // entry before enabling interrupts so the 8259 is the only path;
            // an unmasked firmware route delivers vectors this kernel has no
            // handler for.
            mask_ioapics ();
            uint64 def_addr = addr_isr_default ();
            for (int v = 0; v < 256; v++) {
                set_idt_gate (v, def_addr);
            }
            set_idt_gate (0, addr_isr_de ());
            set_idt_gate (1, addr_isr_db ());
            set_idt_gate (2, addr_isr_nmi ());
            set_idt_gate (3, addr_isr_bp ());
            set_idt_gate (4, addr_isr_of ());
            set_idt_gate (5, addr_isr_br ());
            set_idt_gate (6, addr_isr_ud ());
            set_idt_gate (7, addr_isr_nm ());
            set_idt_gate (8, addr_isr_df ());
            set_idt_gate (10, addr_isr_ts ());
            set_idt_gate (11, addr_isr_np ());
            set_idt_gate (12, addr_isr_ss ());
            set_idt_gate (13, addr_isr_gp ());
            set_idt_gate (14, addr_isr_pf ());
            set_idt_gate (16, addr_isr_mf ());
            set_idt_gate (17, addr_isr_ac ());
            set_idt_gate (18, addr_isr_mc ());
            set_idt_gate (19, addr_isr_xm ());
            set_idt_gate (32, addr_isr_irq0 ());

            // IDTR: limit = 4095 (256 * 16 - 1), base = KernelLayout.IDT
            mmio_write16 (KernelLayout.IDTR + 0, 4095);
            mmio_write64 (KernelLayout.IDTR + 2, KernelLayout.IDT);
            load_idt (KernelLayout.IDTR);
            pic_pit_init ();
            lapic_init ();
            cpu_sti ();
        }

        public static int ticks () {
            return mmio_read64 (KernelLayout.TICK);
        }

        // Masks all IOAPIC redirection entries (or the first 24 when the
        // version register is unreadable). Called before interrupts are
        // enabled; the kernel drives legacy lines through the 8259.
        public static void mask_ioapics () {
            Vmm.map_mmio_2m (0xFEC00000);
            int ioregsel = 0xFEC00000;
            int iowin = 0xFEC00010;
            mmio_write32 (ioregsel, 0x01);
            int ver = mmio_read32 (iowin);
            int maxred = (ver >> 16) & 0xFF;
            if (maxred == 0 || maxred > 63)
                maxred = 23;
            int i = 0;
            while (i <= maxred) {
                mmio_write32 (ioregsel, 0x10 + i * 2);
                mmio_write32 (iowin, 0x00010000);
                mmio_write32 (ioregsel, 0x11 + i * 2);
                mmio_write32 (iowin, 0);
                i = i + 1;
            }
            // Mask only a firmware-armed xAPIC LVT Timer when xAPIC MMIO is enabled
            // (leave LINT0/LINT1 untouched since LINT0 carries 8259 ExtINT).
            if ((cpuid_leaf1_edx_raw () & (1 << 9)) != 0 && (rdmsr64 (0x1B) & 0xC00) == 0x800) {
                int lapic = rdmsr64 (0x1B) & ~0xFFF;
                Vmm.map_mmio_2m (lapic);
                mmio_write32 (lapic + 0x320, 0x00010000); // LVT Timer
            }
            print (@"ioapic:masked=$(maxred + 1)\n");
        }

        public static void print_cpu_vendor () {
            int buf = KernelLayout.CPUID_BUF;
            cpuid_vendor_raw (buf);
            print ("CPU: ");
            __planet_console_write (buf, 12);
            print ("\n");
        }

        public static bool has_sse41 () {
            return cpuid_has_sse41_raw () != 0;
        }

        public static bool has_avx2 () {
            return cpuid_has_avx2_raw () != 0;
        }

        public static bool has_xsave () {
            return cpuid_has_xsave_raw () != 0;
        }

        // --- x86-64-v3 (D-20) -----------------------------------------------
        // This build assumes AVX2/BMI2/FMA (see docs/10 §2): `Fb.copy_fast`
        // and the math kernels emit those instructions without a fallback
        // path, so the level has to be known before any of them runs.
        private const int V3_AVX     = 0x10000000; // leaf 1 ECX bit 28
        private const int V3_F16C    = 0x20000000; // leaf 1 ECX bit 29
        private const int V3_FMA     = 0x00001000; // leaf 1 ECX bit 12
        private const int V3_MOVBE   = 0x00400000; // leaf 1 ECX bit 22
        private const int V3_POPCNT  = 0x00800000; // leaf 1 ECX bit 23
        private const int V3_OSXSAVE = 0x08000000; // leaf 1 ECX bit 27
        private const int V3_AVX2    = 0x00000020; // leaf 7 EBX bit 5
        private const int V3_BMI1    = 0x00000008; // leaf 7 EBX bit 3
        private const int V3_BMI2    = 0x00000100; // leaf 7 EBX bit 8
        private const int V3_LZCNT   = 0x00000020; // 0x80000001 ECX bit 5

        public static bool has_x8664_v3 () {
            int c1 = cpuid_leaf1_ecx_raw ();
            int b7 = cpuid_leaf7_ebx_raw ();
            int c8 = cpuid_ext1_ecx_raw ();
            int need1 = V3_AVX | V3_F16C | V3_FMA | V3_MOVBE | V3_POPCNT | V3_OSXSAVE;
            int need7 = V3_AVX2 | V3_BMI1 | V3_BMI2;
            return (c1 & need1) == need1 && (b7 & need7) == need7 && (c8 & V3_LZCNT) != 0;
        }

        // Emits one greppable line on both consoles and records the verdict in
        // the kernel ring. Returns 0 when the CPU meets x86-64-v3, 1 otherwise;
        // the caller halts on 1 instead of faulting later inside a vector copy.
        public static int report_cpu_level () {
            int c1 = cpuid_leaf1_ecx_raw ();
            int b7 = cpuid_leaf7_ebx_raw ();
            int c8 = cpuid_ext1_ecx_raw ();
            int avx = (c1 & V3_AVX) != 0 ? 1 : 0;
            int f16c = (c1 & V3_F16C) != 0 ? 1 : 0;
            int fma = (c1 & V3_FMA) != 0 ? 1 : 0;
            int movbe = (c1 & V3_MOVBE) != 0 ? 1 : 0;
            int popcnt = (c1 & V3_POPCNT) != 0 ? 1 : 0;
            int osxsave = (c1 & V3_OSXSAVE) != 0 ? 1 : 0;
            int avx2 = (b7 & V3_AVX2) != 0 ? 1 : 0;
            int bmi1 = (b7 & V3_BMI1) != 0 ? 1 : 0;
            int bmi2 = (b7 & V3_BMI2) != 0 ? 1 : 0;
            int lzcnt = (c8 & V3_LZCNT) != 0 ? 1 : 0;
            int ok = 0;
            if (avx == 1 && f16c == 1 && fma == 1 && movbe == 1 && popcnt == 1
                    && osxsave == 1 && avx2 == 1 && bmi1 == 1 && bmi2 == 1 && lzcnt == 1)
                ok = 1;
            string line = @"cpu:v3=$ok avx=$avx f16c=$f16c fma=$fma movbe=$movbe popcnt=$popcnt osxsave=$osxsave avx2=$avx2 bmi1=$bmi1 bmi2=$bmi2 lzcnt=$lzcnt\n";
            print (line);
            Vga.write_str (line);
            if (ok == 0) {
                string bad = "cpu:unsupported x86-64-v3 is required by this build (D-20); halting\n";
                print (bad);
                Vga.write_str (bad);
                Klog.write (Klog.CAT_BOOT, Klog.LVL_ERROR, "cpu below x86-64-v3");
            } else {
                Klog.write (Klog.CAT_BOOT, Klog.LVL_INFO, "cpu x86-64-v3");
            }
            return ok == 1 ? 0 : 1;
        }
    }
}
