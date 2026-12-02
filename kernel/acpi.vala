// Minimal ACPI discovery for the boot path (docs/10 §4, item 3).
//
// Finds the RSDP (EBDA first, then the 0xE0000..0xFFFFF BIOS area), walks the
// XSDT (or the RSDT on ACPI 1.0), and records the tables the later phases need:
// FACP (shutdown/reset), APIC (LAPIC/IOAPIC/ISO), MCFG (PCIe ECAM) and HPET.
// Nothing here programs a device: it turns firmware tables into values the rest
// of the kernel can trust.
//
// Addressing is 64-bit and physical. Firmware places its tables wherever it
// likes — above 1 GiB on a UEFI machine with 2 GiB of RAM — so the parser runs
// after Dmap has identity-mapped every region of the memory map, and every
// reader checks that an address is inside a mapped region before touching it.
// Offsets are from the ACPI 6.x tables.

namespace Planet.Kernel {

    [AsmBody(@"
        movzbl (%rdi), %eax
        ret
    ")]
    public extern int acpi_rd8 (uint64 addr);

    [AsmBody(@"
        mov (%rdi), %eax
        ret
    ")]
    public extern int acpi_rd32 (uint64 addr);

    [AsmBody(@"
        mov (%rdi), %rax
        ret
    ")]
    public extern uint64 acpi_rd64 (uint64 addr);

    [AsmBody(@"
        mov %sil, (%rdi)
        ret
    ")]
    private extern void acpi_wr8 (uint64 addr, int val);

    [AsmBody(@"
        mov %edi, %edx
        mov %esi, %eax
        out %al, %dx
        ret
    ")]
    private extern void acpi_out8 (int port, int val);

    [AsmBody(@"
        mov %edi, %edx
        mov %esi, %eax
        out %ax, %dx
        ret
    ")]
    private extern void acpi_out16 (int port, int val);

    [AsmBody(@"
        cli
    _acpi_hlt:
        hlt
        jmp _acpi_hlt
    ")]
    private extern void acpi_halt ();

    public sealed class Acpi : Object {
        private const uint64 IDENT_LIMIT = 0x40000000;   // 1 GiB identity map
        private const int SIG_FADT = 0x50434146;         // "FACP"
        private const int SIG_MADT = 0x43495041;         // "APIC"
        private const int SIG_MCFG = 0x4746434D;         // "MCFG"
        private const int SIG_HPET = 0x54455048;         // "HPET"
        private const int FADT_FLAGS = 112;
        private const int FADT_RESET_REG = 116;
        private const int FADT_RESET_VALUE = 128;


        private static uint64 acpi_hint = 0;
        private static uint64 acpi_rsdp = 0;
        private static int acpi_rev = 0;
        private static int acpi_tables = 0;
        private static int acpi_fadt = 0;
        private static int acpi_madt = 0;
        private static int acpi_mcfg = 0;
        private static int acpi_hpet = 0;
        private static int acpi_ioapics = 0;
        private static int acpi_isos = 0;
        private static int acpi_lapic = 0;
        private static uint64 acpi_ecam = 0;
        private static int acpi_ecam_seg = 0;
        private static int acpi_ecam_bus_start = 0;
        private static int acpi_ecam_bus_end = 0;
        private static int acpi_sci = 0;
        private static int acpi_pm1a_cnt = 0;
        private static int acpi_pm1b_cnt = 0;
        private static int acpi_reset_space = 0;
        private static uint64 acpi_reset_addr = 0;
        private static int acpi_reset_value = 0;
        private static bool acpi_reset_sup = false;
        private static int acpi_slp_typa = 0;
        private static int acpi_slp_typb = 0;
        private static bool acpi_s5_ok = false;
        private static bool acpi_skipped = false;
        private static bool acpi_via_hhdm = false;

        // The firmware's own RSDP address (Limine RSDP request). UEFI has no
        // EBDA at 0x40E, so the scan alone does not find it.
        public static void set_hint (int rsdp) {
            if (rsdp > 0)
                acpi_hint = (uint64) rsdp;
        }

        // Arms the direct map so tables above 1 GiB become readable.

        // --- accessors for F1 (reserve the tables) and F2 (ECAM/IRQ) --------
        public static bool is_present () { return acpi_rsdp != 0; }
        public static int revision () { return acpi_rev; }
        public static int table_count () { return acpi_tables; }
        public static int lapic_base () { return acpi_lapic; }
        public static int ecam_base () { return (int) (acpi_ecam & (uint64) 0xFFFFFFFF); }
        public static uint64 ecam_base64 () { return acpi_ecam; }
        public static int ecam_segment () { return acpi_ecam_seg; }
        public static int ecam_start_bus () { return acpi_ecam_bus_start; }
        public static int ecam_end_bus () { return acpi_ecam_bus_end; }
        public static int sci_irq () { return acpi_sci; }
        public static int pm1a_cnt () { return acpi_pm1a_cnt; }
        public static int pm1b_cnt () { return acpi_pm1b_cnt; }
        public static uint64 reset_register () { return acpi_reset_addr; }
        public static int reset_value () { return acpi_reset_value; }
        public static bool reset_supported () { return acpi_reset_sup; }
        public static bool s5_supported () { return acpi_s5_ok; }
        // True when a table lived above the 1 GiB window, i.e. when the direct
        // map (Dmap) was what made it readable.
        public static bool read_above_1g () { return acpi_via_hhdm; }

        // Dmap identity-maps every region of the memory map before this runs, so
        // a firmware table is read at its physical address.
        private static uint64 ptr (uint64 pa) {
            return pa;
        }

        // Every reader checks the mapping first: a firmware table can sit above
        // the 1 GiB window the entry code maps, and a stray dereference into a
        // hole kills the boot (docs/10 §4.2).
        private static int rd8 (uint64 pa) {
            if (!readable (pa, 1)) {
                acpi_skipped = true;
                return 0;
            }
            return acpi_rd8 (ptr (pa));
        }

        private static int rd16 (uint64 pa) {
            if (!readable (pa, 2)) {
                acpi_skipped = true;
                return 0;
            }
            uint64 p = ptr (pa);
            return (acpi_rd8 (p) & 0xFF) | ((acpi_rd8 (p + 1) & 0xFF) << 8);
        }

        private static int rd32 (uint64 pa) {
            if (!readable (pa, 4)) {
                acpi_skipped = true;
                return 0;
            }
            return acpi_rd32 (ptr (pa));
        }

        private static uint64 rd64 (uint64 pa) {
            if (!readable (pa, 8)) {
                acpi_skipped = true;
                return 0;
            }
            return acpi_rd64 (ptr (pa));
        }

        // A read is only safe inside the low identity map or inside a region the
        // direct map covers (Dmap maps every region, identity and HHDM). Anything
        // else is a hole and a dereference there kills the boot (docs/10 §4.2).
        private static bool readable (uint64 addr, int len) {
            if (addr == 0 || len <= 0)
                return false;
            if (addr + (uint64) len <= IDENT_LIMIT)
                return true;
            return MemMap.covers_any (addr, (uint64) len);
        }

        private static bool checksum_ok (uint64 addr, int len) {
            int sum = 0;
            int i = 0;
            while (i < len) {
                sum = (sum + rd8 (addr + (uint64) i)) & 0xFF;
                i = i + 1;
            }
            return sum == 0;
        }

        // "RSD PTR " little-endian, then the 20-byte v1 checksum.
        private static uint64 scan_rsdp (uint64 start, int len) {
            if (!readable (start, len))
                return 0;
            uint64 addr = start;
            while (addr + 20 <= start + (uint64) len) {
                if (rd32 (addr) == 0x20445352 && rd32 (addr + 4) == 0x20525450
                        && checksum_ok (addr, 20))
                    return addr;
                addr = addr + 16;
            }
            return 0;
        }

        private static uint64 find_rsdp () {
            // EBDA pointer at 0x40E is a real-mode segment.
            int ebda_seg = rd16 (0x40E) & 0xFFFF;
            if (ebda_seg != 0) {
                uint64 found = scan_rsdp ((uint64) ebda_seg * 16, 1024);
                if (found != 0)
                    return found;
            }
            return scan_rsdp (0xE0000, 0x20000);
        }

        private static bool read_aml_int (uint64 dsdt, int dlen, ref int pos, out int val) {
            val = 0;
            if (pos >= dlen)
                return false;
            int op = rd8 (dsdt + (uint64) pos) & 0xFF;
            if (op == 0x00) { // ZeroOp
                pos = pos + 1;
                val = 0;
                return true;
            }
            if (op == 0x01) { // OneOp
                pos = pos + 1;
                val = 1;
                return true;
            }
            if (op == 0x0A && pos + 2 <= dlen) { // BytePrefix
                val = rd8 (dsdt + (uint64) (pos + 1)) & 0xFF;
                pos = pos + 2;
                return true;
            }
            if (op == 0x0B && pos + 3 <= dlen) { // WordPrefix
                val = rd16 (dsdt + (uint64) (pos + 1)) & 0xFFFF;
                pos = pos + 3;
                return true;
            }
            if (op == 0x0C && pos + 5 <= dlen) { // DWordPrefix
                val = rd32 (dsdt + (uint64) (pos + 1));
                pos = pos + 5;
                return true;
            }
            return false;
        }

        private static void parse_dsdt_s5 (uint64 dsdt) {
            if (dsdt == 0 || !readable (dsdt, 36))
                return;
            if (rd32 (dsdt) != 0x54445344) // "DSDT"
                return;
            int dlen = rd32 (dsdt + 4);
            if (dlen < 36 || dlen > 0x100000 || !readable (dsdt, dlen))
                return;
            int p = 36;
            while (p + 8 <= dlen) {
                if (rd32 (dsdt + (uint64) p) == 0x5F35535F) { // "_S5_"
                    int q = p + 4;
                    if (q + 3 <= dlen && (rd8 (dsdt + (uint64) q) & 0xFF) == 0x12) { // PackageOp
                        q = q + 1;
                        int lead = rd8 (dsdt + (uint64) q) & 0xFF;
                        q = q + 1 + ((lead >> 6) & 3);
                        if (q < dlen) {
                            q = q + 1; // NumElements
                            int ty_a = 0;
                            int ty_b = 0;
                            if (read_aml_int (dsdt, dlen, ref q, out ty_a)) {
                                if (!read_aml_int (dsdt, dlen, ref q, out ty_b))
                                    ty_b = ty_a;
                                acpi_slp_typa = ty_a & 7;
                                acpi_slp_typb = ty_b & 7;
                                acpi_s5_ok = true;
                                return;
                            }
                        }
                    }
                }
                p = p + 1;
            }
        }

        private static void parse_fadt (uint64 t, int len) {
            acpi_fadt = 1;
            if (len >= 48)
                acpi_sci = rd16 (t + 46) & 0xFFFF;
            if (len >= 72) {
                acpi_pm1a_cnt = rd32 (t + 64);
                acpi_pm1b_cnt = rd32 (t + 68);
            }
            if (len >= 116) {
                int flags = rd32 (t + FADT_FLAGS);
                acpi_reset_sup = (flags & 0x400) != 0;
            }
            if (len >= FADT_RESET_VALUE + 1 && acpi_reset_sup) {
                acpi_reset_space = rd8 (t + FADT_RESET_REG) & 0xFF;
                acpi_reset_addr = rd64 (t + FADT_RESET_REG + 4);
                acpi_reset_value = rd8 (t + FADT_RESET_VALUE) & 0xFF;
            }
            uint64 dsdt = (len >= 44) ? ((uint64) rd32 (t + 40) & (uint64) 0xFFFFFFFF) : 0;
            if (len >= 148) {
                uint64 x_dsdt = rd64 (t + 140);
                if (x_dsdt != 0)
                    dsdt = x_dsdt;
            }
            parse_dsdt_s5 (dsdt);
        }

        private static void parse_madt (uint64 t, int len) {
            acpi_madt = 1;
            acpi_lapic = rd32 (t + 36);
            int pos = 44;
            while (pos + 2 <= len) {
                int type = rd8 (t + (uint64) pos) & 0xFF;
                int elen = rd8 (t + (uint64) pos + 1) & 0xFF;
                if (elen < 2)
                    return;
                if (type == 1)
                    acpi_ioapics = acpi_ioapics + 1;
                if (type == 2)
                    acpi_isos = acpi_isos + 1;
                pos = pos + elen;
            }
        }

        private static void parse_mcfg (uint64 t, int len) {
            if (len < 60)
                return;
            acpi_mcfg = 1;
            acpi_ecam = rd64 (t + 44);
            acpi_ecam_seg = rd16 (t + 52) & 0xFFFF;
            acpi_ecam_bus_start = rd8 (t + 54) & 0xFF;
            acpi_ecam_bus_end = rd8 (t + 55) & 0xFF;
        }

        private static void parse_table (uint64 t) {
            if (!readable (t, 36))
                return;
            int sig = rd32 (t);
            int len = rd32 (t + 4);
            if (len < 36 || !readable (t, len)) {
                acpi_skipped = true;
                return;
            }
            if (!acpi_via_hhdm && t >= IDENT_LIMIT)
                acpi_via_hhdm = true;
            acpi_tables = acpi_tables + 1;
            if (sig == SIG_FADT)
                parse_fadt (t, len);
            else if (sig == SIG_MADT)
                parse_madt (t, len);
            else if (sig == SIG_MCFG)
                parse_mcfg (t, len);
            else if (sig == SIG_HPET)
                acpi_hpet = 1;
        }

        // Returns true when an RSDP and at least one table were parsed.
        public static bool init () {
            acpi_rsdp = acpi_hint;
            if (acpi_rsdp == 0)
                acpi_rsdp = find_rsdp ();
            if (acpi_rsdp == 0) {
                report (0);
                return false;
            }
            if (!checksum_ok (acpi_rsdp, 20)) {
                acpi_skipped = true;
                acpi_rsdp = 0;
                report (0);
                return false;
            }
            acpi_rev = rd8 (acpi_rsdp + 15) & 0xFF;
            uint64 rsdt = 0;
            uint64 xsdt = 0;
            if (acpi_rev >= 2 && readable (acpi_rsdp + 24, 8))
                xsdt = rd64 (acpi_rsdp + 24);
            if (xsdt == 0)
                rsdt = (uint64) rd32 (acpi_rsdp + 16);

            if (xsdt != 0 && readable (xsdt, 36)) {
                int len = rd32 (xsdt + 4);
                if (len >= 36 && readable (xsdt, len)) {
                    int entries = (len - 36) / 8;
                    int i = 0;
                    while (i < entries) {
                        parse_table (rd64 (xsdt + (uint64) (36 + i * 8)));
                        i = i + 1;
                    }
                }
            } else if (rsdt != 0 && readable (rsdt, 36)) {
                int len = rd32 (rsdt + 4);
                if (len >= 36 && readable (rsdt, len)) {
                    int entries = (len - 36) / 4;
                    int i = 0;
                    while (i < entries) {
                        parse_table ((uint64) rd32 (rsdt + (uint64) (36 + i * 4)));
                        i = i + 1;
                    }
                }
            }

            bool ok = acpi_tables > 0;
            report (ok ? 1 : 0);
            return ok;
        }

        public static void poweroff () {
            cpu_irq_save ();
            if (acpi_s5_ok && acpi_pm1a_cnt != 0) {
                acpi_out16 (acpi_pm1a_cnt, ((acpi_slp_typa & 7) << 10) | 0x2000);
                if (acpi_pm1b_cnt != 0)
                    acpi_out16 (acpi_pm1b_cnt, ((acpi_slp_typb & 7) << 10) | 0x2000);
            }
            // QEMU/Bochs PIIX4/ICH9 fallback if DSDT _S5_ was absent.
            acpi_out16 (0x604, 0x2000);
            acpi_out16 (0xB004, 0x2000);
            acpi_halt ();
        }

        public static void reset () {
            cpu_irq_save ();
            if (acpi_reset_sup && acpi_reset_addr != 0) {
                if (acpi_reset_space == 1) {
                    acpi_out8 ((int) acpi_reset_addr, acpi_reset_value);
                } else if (acpi_reset_space == 0) {
                    uint64 va = Vmm.map_mmio_region (acpi_reset_addr, 4096);
                    if (va != 0)
                        acpi_wr8 (va, acpi_reset_value);
                }
            }
            // PCI CF9 and 8042 keyboard controller reset fallbacks.
            acpi_out8 (0xCF9, 0x06);
            acpi_out8 (0x64, 0xFE);
            acpi_halt ();
        }

        private static void report (int ok) {
            print (@"acpi:ok=$ok tables=$acpi_tables fadt=$acpi_fadt madt=$acpi_madt mcfg=$acpi_mcfg hpet=$acpi_hpet ioapics=$acpi_ioapics isos=$acpi_isos lapic_ok=$(acpi_lapic != 0 ? 1 : 0) ecam_ok=$(acpi_ecam != 0 ? 1 : 0) reset_sup=$(acpi_reset_sup ? 1 : 0) s5=$(acpi_s5_ok ? 1 : 0) skipped=$(acpi_skipped ? 1 : 0) high=$(acpi_via_hhdm ? 1 : 0)\n");
            if (ok == 1)
                Klog.info (Klog.CAT_BOOT, "acpi tables parsed");
            else
                Klog.warn (Klog.CAT_BOOT, "acpi tables missing or unreachable");
        }
    }
}
