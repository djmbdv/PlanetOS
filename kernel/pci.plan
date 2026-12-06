// Real PCI/PCIe enumeration via ACPI MCFG (ECAM) with 0xCF8/0xCFC fallback
// (docs/10 §6.2, HW-07). Scans multifunction devices, recurses across PCI-PCI
// bridges, decodes 64-bit BARs, and indexes devices by class/subclass.

namespace Planet.Kernel {

    [AsmBody(@"
        movzbl (%rdi), %eax
        ret
    ")]
    private extern int pci_mmio_rd8 (uint64 addr);

    [AsmBody(@"
        movzwl (%rdi), %eax
        ret
    ")]
    private extern int pci_mmio_rd16 (uint64 addr);

    [AsmBody(@"
        mov (%rdi), %eax
        ret
    ")]
    private extern int pci_mmio_rd32 (uint64 addr);

    [AsmBody(@"
        mov %esi, (%rdi)
        ret
    ")]
    private extern void pci_mmio_wr32 (uint64 addr, int val);

    public sealed class Pci : Object {
        private const int MAX_DEVS = 64;
        private const int MAX_ECAM_BUSES = 32; // 32 MiB out of 512 MiB MMIO window

        private static uint64 ecam_va = 0;
        private static int ecam_bus_start = 0;
        private static int ecam_bus_end = 0;

        private static int dev_count = 0;
        private static int bridge_count = 0;
        private static int[]? d_bus;
        private static int[]? d_dev;
        private static int[]? d_func;
        private static int[]? d_vendor;
        private static int[]? d_device;
        private static int[]? d_class;
        private static int[]? d_subclass;
        private static int[]? d_progif;
        private static int[]? d_irq;
        private static int[]? bus_visited;

        private static uint64 ecam_addr (int bus, int dev, int func, int off) {
            int b = bus - ecam_bus_start;
            return ecam_va
                + ((uint64) b << 20)
                + ((uint64) dev << 15)
                + ((uint64) func << 12)
                + (uint64) off;
        }

        private static bool use_ecam (int bus) {
            return ecam_va != 0 && bus >= ecam_bus_start && bus <= ecam_bus_end;
        }

        private static int legacy_read32 (int bus, int dev, int func, int off) {
            int addr = (1 << 31)
                | ((bus & 0xFF) << 16)
                | ((dev & 0x1F) << 11)
                | ((func & 0x07) << 8)
                | (off & 0xFC);
            port_out32 (0xCF8, addr);
            return port_in32 (0xCFC);
        }

        private static void legacy_write32 (int bus, int dev, int func, int off, int val) {
            int addr = (1 << 31)
                | ((bus & 0xFF) << 16)
                | ((dev & 0x1F) << 11)
                | ((func & 0x07) << 8)
                | (off & 0xFC);
            port_out32 (0xCF8, addr);
            port_out32 (0xCFC, val);
        }

        public static int read32 (int bus, int dev, int func, int off) {
            if (use_ecam (bus))
                return pci_mmio_rd32 (ecam_addr (bus, dev, func, off & ~3));
            return legacy_read32 (bus, dev, func, off);
        }

        public static void write32 (int bus, int dev, int func, int off, int val) {
            if (use_ecam (bus)) {
                pci_mmio_wr32 (ecam_addr (bus, dev, func, off & ~3), val);
                return;
            }
            legacy_write32 (bus, dev, func, off, val);
        }

        public static int read16 (int bus, int dev, int func, int off) {
            if (use_ecam (bus))
                return pci_mmio_rd16 (ecam_addr (bus, dev, func, off & ~1));
            int w = legacy_read32 (bus, dev, func, off);
            return (w >> ((off & 2) * 8)) & 0xFFFF;
        }

        public static int read8 (int bus, int dev, int func, int off) {
            if (use_ecam (bus))
                return pci_mmio_rd8 (ecam_addr (bus, dev, func, off));
            int w = legacy_read32 (bus, dev, func, off);
            return (w >> ((off & 3) * 8)) & 0xFF;
        }

        private static bool is_bus_visited (int bus) {
            if (bus_visited == null || bus < 0 || bus >= 256)
                return true;
            return (bus_visited[bus >> 5] & (1 << (bus & 31))) != 0;
        }

        private static void mark_bus_visited (int bus) {
            if (bus_visited == null || bus < 0 || bus >= 256)
                return;
            bus_visited[bus >> 5] = bus_visited[bus >> 5] | (1 << (bus & 31));
        }

        private static void record_func (int bus, int dev, int func) {
            if (dev_count >= MAX_DEVS)
                return;
            int id = read32 (bus, dev, func, 0x00);
            int vendor = id & 0xFFFF;
            if (vendor == 0xFFFF || vendor == 0)
                return;
            int device = (id >> 16) & 0xFFFF;
            int cls_reg = read32 (bus, dev, func, 0x08);
            int cls = (cls_reg >> 24) & 0xFF;
            int sub = (cls_reg >> 16) & 0xFF;
            int pif = (cls_reg >> 8) & 0xFF;
            int irq = read8 (bus, dev, func, 0x3C);

            int idx = dev_count;
            dev_count = dev_count + 1;
            if (d_bus != null) d_bus[idx] = bus;
            if (d_dev != null) d_dev[idx] = dev;
            if (d_func != null) d_func[idx] = func;
            if (d_vendor != null) d_vendor[idx] = vendor;
            if (d_device != null) d_device[idx] = device;
            if (d_class != null) d_class[idx] = cls;
            if (d_subclass != null) d_subclass[idx] = sub;
            if (d_progif != null) d_progif[idx] = pif;
            if (d_irq != null) d_irq[idx] = irq;

            if (cls == 0x06 && sub == 0x04) {
                bridge_count = bridge_count + 1;
                int sec_bus = read8 (bus, dev, func, 0x19);
                if (sec_bus > 0 && sec_bus != bus && !is_bus_visited (sec_bus))
                    scan_bus (sec_bus);
            }
        }

        private static void scan_bus (int bus) {
            if (is_bus_visited (bus))
                return;
            mark_bus_visited (bus);
            for (int dev = 0; dev < 32; dev++) {
                int vid = read16 (bus, dev, 0, 0x00);
                if (vid == 0xFFFF || vid == 0)
                    continue;
                int ht = read8 (bus, dev, 0, 0x0E);
                int max_f = ((ht & 0x80) != 0) ? 8 : 1;
                for (int func = 0; func < max_f; func++) {
                    if (func > 0) {
                        int fvid = read16 (bus, dev, func, 0x00);
                        if (fvid == 0xFFFF || fvid == 0)
                            continue;
                    }
                    record_func (bus, dev, func);
                }
            }
        }

        public static void init () {
            d_bus = new int[MAX_DEVS];
            d_dev = new int[MAX_DEVS];
            d_func = new int[MAX_DEVS];
            d_vendor = new int[MAX_DEVS];
            d_device = new int[MAX_DEVS];
            d_class = new int[MAX_DEVS];
            d_subclass = new int[MAX_DEVS];
            d_progif = new int[MAX_DEVS];
            d_irq = new int[MAX_DEVS];
            bus_visited = new int[8];
            dev_count = 0;
            bridge_count = 0;

            uint64 ecam_pa = Acpi.ecam_base64 ();
            if (ecam_pa != 0) {
                int sb = Acpi.ecam_start_bus ();
                int eb = Acpi.ecam_end_bus ();
                if (eb < sb)
                    eb = sb;
                int count = eb - sb + 1;
                if (count > MAX_ECAM_BUSES) {
                    count = MAX_ECAM_BUSES;
                    eb = sb + count - 1;
                }
                uint64 size = (uint64) count << 20;
                uint64 va = Vmm.map_mmio_region (ecam_pa, size);
                if (va != 0) {
                    ecam_va = va;
                    ecam_bus_start = sb;
                    ecam_bus_end = eb;
                }
            }

            scan_bus (0);
            int ahci = count_class (0x01, 0x06, -1);
            int nvme = count_class (0x01, 0x08, -1);
            int xhci = count_class (0x0C, 0x03, 0x30);
            int hda = count_class (0x04, 0x03, -1);
            print (@"pci:ecam=$(ecam_va != 0 ? 1 : 0) devs=$dev_count bridges=$bridge_count ahci=$ahci nvme=$nvme xhci=$xhci hda=$hda\n");
        }

        public static int count () { return dev_count; }
        public static bool has_ecam () { return ecam_va != 0; }
        public static int bridges () { return bridge_count; }

        public static int count_class (int cls, int sub, int prog_if = -1) {
            int n = 0;
            for (int i = 0; i < dev_count; i++) {
                if (d_class != null && d_subclass != null && d_progif != null
                        && d_class[i] == cls && d_subclass[i] == sub
                        && (prog_if < 0 || d_progif[i] == prog_if))
                    n = n + 1;
            }
            return n;
        }

        public static int find_by_class (int cls, int sub, int prog_if = -1) {
            for (int i = 0; i < dev_count; i++) {
                if (d_class != null && d_subclass != null && d_progif != null
                        && d_class[i] == cls && d_subclass[i] == sub
                        && (prog_if < 0 || d_progif[i] == prog_if))
                    return i;
            }
            return -1;
        }

        public static int bus_of (int idx) { return (d_bus != null && idx >= 0 && idx < dev_count) ? d_bus[idx] : 0; }
        public static int dev_of (int idx) { return (d_dev != null && idx >= 0 && idx < dev_count) ? d_dev[idx] : 0; }
        public static int func_of (int idx) { return (d_func != null && idx >= 0 && idx < dev_count) ? d_func[idx] : 0; }
        public static int vendor_of (int idx) { return (d_vendor != null && idx >= 0 && idx < dev_count) ? d_vendor[idx] : 0; }
        public static int device_of (int idx) { return (d_device != null && idx >= 0 && idx < dev_count) ? d_device[idx] : 0; }
        public static int irq_of (int idx) { return (d_irq != null && idx >= 0 && idx < dev_count) ? d_irq[idx] : 0; }

        // Decodes a 32-bit or 64-bit PCI BAR (bar_index 0..5).
        public static uint64 read_bar64 (int idx, int bar_index) {
            if (idx < 0 || idx >= dev_count || bar_index < 0 || bar_index > 5)
                return 0;
            int b = bus_of (idx);
            int d = dev_of (idx);
            int f = func_of (idx);
            int off = 0x10 + bar_index * 4;
            int lo = read32 (b, d, f, off);
            if ((lo & 1) != 0)
                return (uint64) (lo & ~3) & (uint64) 0xFFFFFFFF;
            int type = (lo >> 1) & 3;
            uint64 addr = (uint64) (lo & ~0xF) & (uint64) 0xFFFFFFFF;
            if (type == 2 && bar_index < 5) {
                int hi = read32 (b, d, f, off + 4);
                addr = addr | (((uint64) hi & (uint64) 0xFFFFFFFF) << 32);
            }
            return addr;
        }

        public static void enable_bus_master (int idx) {
            if (idx < 0 || idx >= dev_count)
                return;
            int b = bus_of (idx);
            int d = dev_of (idx);
            int f = func_of (idx);
            int cmd = read32 (b, d, f, 0x04);
            // Bit 1: Memory Space Enable, Bit 2: Bus Master Enable
            write32 (b, d, f, 0x04, cmd | 0x06);
        }
    }
}
