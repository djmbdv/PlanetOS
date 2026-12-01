// Minimal ACPI discovery for the boot path (docs/10 §4, item 3).
//
// Finds the RSDP (EBDA first, then the 0xE0000..0xFFFFF BIOS area), walks the
// XSDT (or the RSDT on ACPI 1.0), and records the tables the later phases need:
// FACP (shutdown/reset), APIC (LAPIC/IOAPIC/ISO), MCFG (PCIe ECAM) and HPET.
// Nothing here programs a device: it turns firmware tables into values the rest
// of the kernel can trust.
//
// Addressing is 64-bit and physical. Under Multiboot1 the low identity map
// reaches 1 GiB and that is the limit; under Limine the firmware places its
// tables above it, so the parser reads through the direct map (HHDM) that the
// boot path arms with set_hhdm (). Offsets are from the ACPI 6.x tables.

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

    public sealed class Acpi : Object {
        private const uint64 IDENT_LIMIT = 0x40000000;   // 1 GiB identity map
        private const int SIG_FADT = 0x50434146;         // "FACP"
        private const int SIG_MADT = 0x43495041;         // "APIC"
        private const int SIG_MCFG = 0x4746434D;         // "MCFG"
        private const int SIG_HPET = 0x54455048;         // "HPET"
        private const int FADT_FLAGS = 112;
        private const int FADT_RESET_REG = 116;
        private const int FADT_RESET_VALUE = 128;

        private static uint64 acpi_hhdm = 0;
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
        private static int acpi_ecam = 0;
        private static int acpi_sci = 0;
        private static int acpi_pm1a_cnt = 0;
        private static int acpi_pm1b_cnt = 0;
        private static int acpi_reset_reg = 0;
        private static int acpi_reset_value = 0;
        private static bool acpi_reset_sup = false;
        private static bool acpi_skipped = false;
        private static bool acpi_via_hhdm = false;

        // The firmware's own RSDP address (Limine RSDP request). UEFI has no
        // EBDA at 0x40E, so the scan alone does not find it.
        public static void set_hint (int rsdp) {
            if (rsdp > 0)
                acpi_hint = (uint64) rsdp;
        }

        // Arms the direct map so tables above 1 GiB become readable.
        public static void set_hhdm (uint64 hhdm_base) {
            acpi_hhdm = hhdm_base;
        }

        // --- accessors for F1 (reserve the tables) and F2 (ECAM/IRQ) --------
        public static bool is_present () { return acpi_rsdp != 0; }
        public static int revision () { return acpi_rev; }
        public static int table_count () { return acpi_tables; }
        public static int lapic_base () { return acpi_lapic; }
        public static int ecam_base () { return acpi_ecam; }
        public static int sci_irq () { return acpi_sci; }
        public static int pm1a_cnt () { return acpi_pm1a_cnt; }
        public static int pm1b_cnt () { return acpi_pm1b_cnt; }
        public static int reset_register () { return acpi_reset_reg; }
        public static int reset_value () { return acpi_reset_value; }
        public static bool reset_supported () { return acpi_reset_sup; }
        public static bool read_via_hhdm () { return acpi_via_hhdm; }

        private static uint64 ptr (uint64 pa) {
            if (pa >= IDENT_LIMIT && acpi_hhdm != 0)
                return acpi_hhdm + pa;
            return pa;
        }

        // Every reader checks the mapping first: firmware tables can sit above the
        // low identity map, on a page the bootloader's HHDM did not cover, and a
        // stray dereference there kills the boot.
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

        // A read is only safe when the byte is inside the low identity map or inside
        // memory the bootloader's direct map is guaranteed to cover. Firmware tables
        // above 1 GiB sometimes sit in ACPI/NVS regions that are not mapped, and a
        // stray dereference there kills the boot (docs/10 §4.2).
        private static bool readable (uint64 addr, int len) {
            if (addr == 0 || len <= 0)
                return false;
            if (addr + (uint64) len <= IDENT_LIMIT)
                return true;
            if (acpi_hhdm == 0)
                return false;
            return MemMap.covers_usable (addr, (uint64) len);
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
                acpi_reset_reg = rd8 (t + FADT_RESET_REG) & 0xFF;
                acpi_reset_value = rd8 (t + FADT_RESET_VALUE) & 0xFF;
            }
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
            acpi_ecam = (int) (rd64 (t + 44) & 0xFFFFFFFF);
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

        private static void report (int ok) {
            print (@"acpi:ok=$ok tables=$acpi_tables fadt=$acpi_fadt madt=$acpi_madt mcfg=$acpi_mcfg hpet=$acpi_hpet ioapics=$acpi_ioapics isos=$acpi_isos lapic_ok=$(acpi_lapic != 0 ? 1 : 0) ecam_ok=$(acpi_ecam != 0 ? 1 : 0) reset_sup=$(acpi_reset_sup ? 1 : 0) skipped=$(acpi_skipped ? 1 : 0) hhdm=$(acpi_via_hhdm ? 1 : 0)\n");
            if (ok == 1)
                Klog.info (Klog.CAT_BOOT, "acpi tables parsed");
            else
                Klog.warn (Klog.CAT_BOOT, "acpi tables missing or unreachable");
        }
    }
}
