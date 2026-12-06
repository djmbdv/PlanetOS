// Common 64-bit LBA block-device abstraction (docs/10 §6.1, HW-05).
// All filesystems and partition layers talk to a BlockDev instead of a
// hardcoded ATA driver, carrying 64-bit sector counts and partition offsets.

namespace Planet.Kernel {

    [AsmBody(@"
        # memblk_copy(dst in rdi, src in rsi, len in rdx)
        test %rdx, %rdx
        jle _mbc_done
        .byte 0xfc
        mov %rdx, %rcx
        shr $3, %rcx
        .byte 0xf3, 0x48, 0xa5
        mov %rdx, %rcx
        and $7, %rcx
        .byte 0xf3, 0xa4
    _mbc_done:
        ret
    ")]
    private extern void memblk_copy (uint64 dst, uint64 src, uint64 len);

    public class BlockDev : Object {
        public uint64 sector_count = 0;
        public string dev_id = "blk";

        public virtual bool read_sectors (uint64 lba, int count, int buf_addr) {
            return false;
        }

        public virtual bool write_sectors (uint64 lba, int count, int buf_addr) {
            return false;
        }

        public virtual bool flush () {
            return true;
        }

        public bool read_sector (uint64 lba, int buf_addr) {
            return read_sectors (lba, 1, buf_addr);
        }

        public bool write_sector (uint64 lba, int buf_addr) {
            return write_sectors (lba, 1, buf_addr);
        }

        public uint64 count () {
            return sector_count;
        }

        public string id () {
            return dev_id;
        }

        // Returns a partition-offset view over [offset_lba, offset_lba + len_sectors).
        public BlockDev slice (uint64 offset_lba, uint64 len_sectors, string name) {
            return new PartBlockDev (this, offset_lba, len_sectors, name);
        }
    }

    public sealed class PartBlockDev : BlockDev {
        private BlockDev parent;
        private uint64 part_offset = 0;

        public PartBlockDev (BlockDev parent_dev, uint64 offset_lba, uint64 len_sectors, string name) {
            parent = parent_dev;
            part_offset = offset_lba;
            sector_count = len_sectors;
            dev_id = name;
        }

        private bool in_bounds (uint64 lba, int count) {
            if (count <= 0)
                return false;
            if (lba > sector_count || (uint64) count > sector_count - lba)
                return false;
            return true;
        }

        public override bool read_sectors (uint64 lba, int count, int buf_addr) {
            if (!in_bounds (lba, count))
                return false;
            return parent.read_sectors (part_offset + lba, count, buf_addr);
        }

        public override bool write_sectors (uint64 lba, int count, int buf_addr) {
            if (!in_bounds (lba, count))
                return false;
            return parent.write_sectors (part_offset + lba, count, buf_addr);
        }

        public override bool flush () {
            return parent.flush ();
        }
    }

    // Memory-backed BlockDev (e.g. a Limine-loaded ramdisk module).
    public sealed class MemBlockDev : BlockDev {
        private static uint64 boot_mod_addr = 0;
        private static uint64 boot_mod_size = 0;
        private uint64 base_addr = 0;

        public static void register_boot_module (uint64 addr, uint64 byte_size) {
            boot_mod_addr = addr;
            boot_mod_size = byte_size;
        }

        public static BlockDev? boot_module () {
            if (boot_mod_addr == 0 || boot_mod_size < 512)
                return null;
            return new MemBlockDev (boot_mod_addr, boot_mod_size, "ramdisk0");
        }

        public static uint64 boot_module_size () {
            return boot_mod_size;
        }

        public MemBlockDev (uint64 addr, uint64 byte_size, string name) {
            base_addr = addr;
            sector_count = byte_size / 512;
            dev_id = name;
        }

        public override bool read_sectors (uint64 lba, int count, int buf_addr) {
            if (base_addr == 0 || buf_addr == 0 || count <= 0)
                return false;
            if (lba > sector_count || (uint64) count > sector_count - lba)
                return false;
            uint64 src = base_addr + lba * 512;
            uint64 dst = (uint64) buf_addr & (uint64) 0xFFFFFFFF;
            memblk_copy (dst, src, (uint64) count * 512);
            return true;
        }

        public override bool write_sectors (uint64 lba, int count, int buf_addr) {
            if (base_addr == 0 || buf_addr == 0 || count <= 0)
                return false;
            if (lba > sector_count || (uint64) count > sector_count - lba)
                return false;
            uint64 dst = base_addr + lba * 512;
            uint64 src = (uint64) buf_addr & (uint64) 0xFFFFFFFF;
            memblk_copy (dst, src, (uint64) count * 512);
            return true;
        }
    }
}
