// Minimal ACPI discovery for the boot path (F0 item 3, docs/10 §4).
//
// Finds the RSDP (EBDA first, then the 0xE0000..0xFFFFF BIOS area), walks the
// XSDT (or the RSDT on ACPI 1.0), and records the four tables the next phases
// need: FADT (shutdown/reset), MADT (LAPIC/IOAPIC/ISO), MCFG (PCIe ECAM) and
// HPET. Nothing here programs a device: it only turns firmware tables into
// integers the rest of the kernel can trust.
//
// Physical reads go through the identity map that planetrt/boot_mb2.vala
// builds (0..1 GiB). A table above that limit is reported as skipped instead
// of faulting; the HHDM of layout A' (D-21, docs/10 §5.3) removes the limit in
// F1. Offsets below are from the ACPI 6.x specification tables.

namespace Planet.Kernel {

    [AsmBody(@"
        movzbl (%rdi), %eax
        ret
    ")]
    public extern int mmio_read8 (int addr);

    // Two byte reads instead of a `movzwl` body: the built-in assembler has no
    // zero-extending word load (movzwl is rejected), so the Vala form is the
    // portable one.
    public static int mmio_read16 (int addr) {
        return (mmio_read8 (addr) & 0xFF) | ((mmio_read8 (addr + 1) & 0xFF) << 8);
    }

    public sealed class Acpi : Object {
        private const int IDENT_LIMIT = 0x40000000;   // 1 GiB identity map today
        // ACPI signatures: the fixed ACPI description table is "FACP" and the
        // multiple APIC description table is "APIC"; "FADT"/"MADT" are the
        // document names, not the on-disk signatures.
        private const int SIG_FADT = 0x50434146;      // "FACP"
        private const int SIG_MADT = 0x43495041;      // "APIC"
        private const int SIG_MCFG = 0x4746434D;      // "MCFG"
        private const int SIG_HPET = 0x54455048;      // "HPET"
        private const int FADT_FLAGS = 112;           // u32
        private const int FADT_RESET_REG = 116;       // GAS (12 bytes)
        private const int FADT_RESET_VALUE = 128;     // u8

        private static int acpi_rsdp = 0;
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

        private static bool readable (int addr, int len) {
            if (addr <= 0 || len <= 0)
                return false;
            return addr + len <= IDENT_LIMIT;
        }

        private static bool checksum_ok (int addr, int len) {
            int sum = 0;
            int i = 0;
            while (i < len) {
                sum = (sum + mmio_read8 (addr + i)) & 0xFF;
                i = i + 1;
            }
            return sum == 0;
        }

        // "RSD PTR " little-endian, then the 20-byte v1 checksum.
        private static int scan_rsdp (int start, int len) {
            if (!readable (start, len))
                return 0;
            int addr = start;
            while (addr + 20 <= start + len) {
                if (mmio_read32 (addr) == 0x20445352 && mmio_read32 (addr + 4) == 0x20525450
                        && checksum_ok (addr, 20))
                    return addr;
                addr = addr + 16;
            }
            return 0;
        }

        private static int find_rsdp () {
            // EBDA pointer at 0x40E is a real-mode segment.
            int ebda_seg = mmio_read16 (0x40E) & 0xFFFF;
            if (ebda_seg != 0) {
                int found = scan_rsdp (ebda_seg * 16, 1024);
                if (found != 0)
                    return found;
            }
            return scan_rsdp (0xE0000, 0x20000);
        }

        private static void parse_fadt (int t, int len) {
            acpi_fadt = 1;
            // Every access is bounded by the table length: a short FACP (116
            // bytes, no reset register) is normal and reading past it would
            // pick up whatever the next table holds.
            if (len >= 48)
                acpi_sci = mmio_read16 (t + 46) & 0xFFFF;
            if (len >= 72) {
                acpi_pm1a_cnt = mmio_read32 (t + 64);
                acpi_pm1b_cnt = mmio_read32 (t + 68);
            }
            if (len >= 116) {
                int flags = mmio_read32 (t + FADT_FLAGS);
                acpi_reset_sup = (flags & 0x400) != 0;
            }
            if (len >= FADT_RESET_VALUE + 1 && acpi_reset_sup) {
                acpi_reset_reg = mmio_read8 (t + FADT_RESET_REG) & 0xFF;
                acpi_reset_value = mmio_read8 (t + FADT_RESET_VALUE) & 0xFF;
            }
        }

        private static void parse_madt (int t, int len) {
            acpi_madt = 1;
            acpi_lapic = mmio_read32 (t + 36);
            int pos = 44;
            while (pos + 2 <= len) {
                int type = mmio_read8 (t + pos) & 0xFF;
                int elen = mmio_read8 (t + pos + 1) & 0xFF;
                if (elen < 2)
                    return;
                if (type == 1)
                    acpi_ioapics = acpi_ioapics + 1;
                if (type == 2)
                    acpi_isos = acpi_isos + 1;
                pos = pos + elen;
            }
        }

        private static void parse_mcfg (int t, int len) {
            if (len < 60)
                return;
            acpi_mcfg = 1;
            acpi_ecam = mmio_read64 (t + 44);
        }

        private static void parse_table (int t) {
            if (!readable (t, 36))
                return;
            int sig = mmio_read32 (t);
            int len = mmio_read32 (t + 4);
            if (len < 36 || !readable (t, len)) {
                acpi_skipped = true;
                return;
            }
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
            acpi_rsdp = find_rsdp ();
            if (acpi_rsdp == 0) {
                report (0);
                return false;
            }
            acpi_rev = mmio_read8 (acpi_rsdp + 15) & 0xFF;
            int rsdt = 0;
            int xsdt = 0;
            if (acpi_rev >= 2 && readable (acpi_rsdp + 24, 8))
                xsdt = mmio_read64 (acpi_rsdp + 24);
            if (xsdt == 0)
                rsdt = mmio_read32 (acpi_rsdp + 16);

            if (xsdt != 0 && readable (xsdt, 36)) {
                int len = mmio_read32 (xsdt + 4);
                if (len >= 36 && readable (xsdt, len)) {
                    int entries = (len - 36) / 8;
                    int i = 0;
                    while (i < entries) {
                        parse_table (mmio_read64 (xsdt + 36 + i * 8));
                        i = i + 1;
                    }
                }
            } else if (rsdt != 0 && readable (rsdt, 36)) {
                int len = mmio_read32 (rsdt + 4);
                if (len >= 36 && readable (rsdt, len)) {
                    int entries = (len - 36) / 4;
                    int i = 0;
                    while (i < entries) {
                        parse_table (mmio_read32 (rsdt + 36 + i * 4));
                        i = i + 1;
                    }
                }
            }

            bool ok = acpi_tables > 0;
            report (ok ? 1 : 0);
            return ok;
        }

        private static void report (int ok) {
            print (@"acpi:ok=$ok tables=$acpi_tables fadt=$acpi_fadt madt=$acpi_madt mcfg=$acpi_mcfg hpet=$acpi_hpet ioapics=$acpi_ioapics isos=$acpi_isos lapic_ok=$(acpi_lapic != 0 ? 1 : 0) ecam_ok=$(acpi_ecam != 0 ? 1 : 0) reset_sup=$(acpi_reset_sup ? 1 : 0) skipped=$(acpi_skipped ? 1 : 0)\n");
            if (ok == 1)
                Klog.info (Klog.CAT_BOOT, "acpi tables parsed");
            else
                Klog.warn (Klog.CAT_BOOT, "acpi tables missing or unreachable");
        }
    }
}
