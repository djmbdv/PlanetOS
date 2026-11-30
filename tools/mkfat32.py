#!/usr/bin/env python3
"""Builds a FAT32 volume from a list of files (docs/10 §4, phase F0).

Why it exists: the UEFI boot path needs an EFI System Partition — a FAT32
volume with the firmware loader at EFI/BOOT/BOOTX64.EFI — and there was no
FAT32 writer in the tree. The same code is what F3 reuses for USB media
(HW-06), so it lives in tools/ rather than in a one-off script.

Usage:
    mkfat32.py out.img --size-mb 64 [--label NAME]
                       --add EFI/BOOT/BOOTX64.EFI=path [--add ...]

Names are stored as short 8.3 entries, so every component must fit 8.3
(the kernel is copied as PLKERNEL.SYS). Long File Names are not written; the
ESP does not need them and neither does the reader this is paired with.
"""

import struct
import sys

SECTOR = 512
RESERVED_SECTORS = 32
NUM_FATS = 2
ROOT_CLUSTER = 2


def name83(name):
    if len(name) > 12 or name.count(".") > 1:
        raise SystemExit("mkfat32.py: '%s' is not an 8.3 name" % name)
    if "." in name:
        base, ext = name.split(".")
    else:
        base, ext = name, ""
    if not (1 <= len(base) <= 8 and len(ext) <= 3):
        raise SystemExit("mkfat32.py: '%s' is not an 8.3 name" % name)
    return (base.upper().ljust(8) + ext.upper().ljust(3)).encode("ascii")


def alias83(name, used):
    """Short alias for a name that does not fit 8.3, e.g. LIMINE.CONF -> LIMINE~1.CON."""
    if "." in name:
        base, ext = name.split(".", 1)
        ext = ext[:3]
    else:
        base, ext = name, ""
    stem = base.upper()[:6].ljust(6)
    n = 1
    while True:
        cand = (stem + "~" + str(n)).ljust(8) + ext.upper().ljust(3)
        if cand not in used:
            used.add(cand)
            return cand.encode("ascii")
        n += 1
        if n > 9:
            raise SystemExit("mkfat32.py: too many names sharing a stem")


def lfn_checksum(short):
    s = 0
    for b in short:
        s = (((s & 1) << 7) + (s >> 1) + b) & 0xFF
    return s


def lfn_entries(name, short):
    """Long File Name entries for one 8.3 short name, in on-disk order."""
    units = [ord(c) for c in name]
    chunks = [units[i:i + 13] for i in range(0, len(units), 13)]
    if len(chunks) > 20:
        raise SystemExit("mkfat32.py: name too long")
    csum = lfn_checksum(short)
    out = []
    for idx in range(len(chunks), 0, -1):
        chunk = chunks[idx - 1]
        e = bytearray(32)
        e[0] = idx | (0x40 if idx == len(chunks) else 0)
        e[11] = 0x0F
        e[13] = csum
        pos = 1
        for k in range(13):
            ch = chunk[k] if k < len(chunk) else (0x0000 if k > len(chunk) else 0x0000)
            if k == len(chunk) and idx == len(chunks):
                ch = 0x0000
            struct.pack_into("<H", e, pos, ch)
            pos += 2
            if pos == 11:
                pos = 14
            elif pos == 26:
                pos = 28
        out.append(bytes(e))
    return out


class Node:
    def __init__(self, name, parent):
        self.name = name
        self.parent = parent
        self.children = []
        self.data = None
        self.cluster = 0
        self.is_dir = True


def main(argv):
    if len(argv) < 3:
        sys.stderr.write(__doc__)
        return 2
    image_path = argv[1]
    size_mb = 64
    label = "PLANETOS"
    files = []
    i = 2
    while i < len(argv):
        a = argv[i]
        if a == "--size-mb":
            size_mb = int(argv[i + 1]); i += 2
        elif a == "--label":
            label = argv[i + 1]; i += 2
        elif a == "--add":
            spec = argv[i + 1]; i += 2
            if "=" not in spec:
                raise SystemExit("mkfat32.py: --add wants path=hostfile")
            vpath, host = spec.split("=", 1)
            files.append((vpath.replace("\\", "/").strip("/"), host))
        else:
            raise SystemExit("mkfat32.py: unknown argument %s" % a)

    total_sectors = size_mb * 1024 * 1024 // SECTOR
    sectors_per_cluster = 1

    # FAT size in sectors, solved the usual way: clusters depend on the FAT size
    # and the FAT size depends on the cluster count.
    fat_sectors = 1
    while True:
        clusters = (total_sectors - RESERVED_SECTORS - NUM_FATS * fat_sectors) // sectors_per_cluster
        need = ((clusters + 2) * 4 + SECTOR - 1) // SECTOR
        if need <= fat_sectors:
            break
        fat_sectors = need
    clusters = (total_sectors - RESERVED_SECTORS - NUM_FATS * fat_sectors) // sectors_per_cluster
    if clusters > 0x0FFFFFF5:
        raise SystemExit("mkfat32.py: volume too large for FAT32")

    fat = [0] * (clusters + 2)
    fat[0] = 0x0FFFFFF8
    fat[1] = 0x0FFFFFFF

    next_free = [ROOT_CLUSTER + 1]

    def alloc(data_len):
        if data_len == 0:
            return 0
        n = (data_len + SECTOR * sectors_per_cluster - 1) // (SECTOR * sectors_per_cluster)
        first = next_free[0]
        if first + n > clusters + 2:
            raise SystemExit("mkfat32.py: image too small for the files")
        for k in range(n):
            fat[first + k] = first + k + 1 if k + 1 < n else 0x0FFFFFFF
        next_free[0] += n
        return first

    # Directory tree.
    root = Node("", None)
    for vpath, host in files:
        parts = vpath.split("/")
        cur = root
        for p in parts[:-1]:
            found = None
            for c in cur.children:
                if c.is_dir and c.name == p:
                    found = c
                    break
            if found is None:
                found = Node(p, cur)
                cur.children.append(found)
            cur = found
        node = Node(parts[-1], cur)
        node.is_dir = False
        node.data = open(host, "rb").read()
        cur.children.append(node)

    img = bytearray(total_sectors * SECTOR)

    def cluster_off(cl):
        return (RESERVED_SECTORS + NUM_FATS * fat_sectors + (cl - 2) * sectors_per_cluster) * SECTOR

    def entry(name11, attr, cluster, size):
        e = bytearray(32)
        e[0:11] = name11
        e[11] = attr
        struct.pack_into("<H", e, 20, (cluster >> 16) & 0xFFFF)
        struct.pack_into("<H", e, 26, cluster & 0xFFFF)
        struct.pack_into("<I", e, 28, size)
        return bytes(e)

    def write_dir(cl, entries):
        blob = bytearray()
        for e in entries:
            blob += e
        off = cluster_off(cl)
        img[off:off + len(blob)] = blob

    # Assign clusters: root first, then depth-first.
    root.cluster = ROOT_CLUSTER
    fat[ROOT_CLUSTER] = 0x0FFFFFFF
    order = []

    def assign(node):
        for c in node.children:
            if c.is_dir:
                c.cluster = alloc(SECTOR * sectors_per_cluster)
                order.append(c)
                assign(c)
            else:
                c.cluster = alloc(len(c.data))
                order.append(c)

    assign(root)

    def dir_entries(node):
        out = []
        used = set()
        if node.parent is not None:
            out.append(entry(b".".ljust(11), 0x10, node.cluster, 0))
            out.append(entry(b"..".ljust(11), 0x10, node.parent.cluster if node.parent.parent is not None else 0, 0))
        for c in node.children:
            canonical = (c.name == c.name.upper() and len(c.name) <= 12
                         and c.name.count(".") <= 1
                         and c.name.replace(".", "").isalnum()
                         and (len(c.name.split(".")[0]) <= 8)
                         and (len(c.name.split(".")[1]) <= 3 if "." in c.name else True))
            if canonical:
                nm = name83(c.name)
                used.add(nm.decode("ascii"))
            else:
                nm = alias83(c.name, used)
                out.extend(lfn_entries(c.name, nm))
            if c.is_dir:
                out.append(entry(nm, 0x10, c.cluster, 0))
            else:
                out.append(entry(nm, 0x20, c.cluster, len(c.data)))
        return out

    write_dir(ROOT_CLUSTER, dir_entries(root))
    for node in order:
        if node.is_dir:
            write_dir(node.cluster, dir_entries(node))
        elif node.data:
            off = cluster_off(node.cluster)
            img[off:off + len(node.data)] = node.data

    # Boot sector.
    bs = bytearray(SECTOR)
    bs[0:3] = b"\xEB\x58\x90"
    bs[3:11] = b"PLANETOS"
    struct.pack_into("<H", bs, 11, SECTOR)
    bs[13] = sectors_per_cluster
    struct.pack_into("<H", bs, 14, RESERVED_SECTORS)
    bs[16] = NUM_FATS
    struct.pack_into("<H", bs, 17, 0)          # root entries (0 on FAT32)
    struct.pack_into("<H", bs, 19, 0)          # total sectors 16
    bs[21] = 0xF8                              # media
    struct.pack_into("<H", bs, 22, 0)          # FAT size 16
    struct.pack_into("<H", bs, 24, 32)         # sectors/track
    struct.pack_into("<H", bs, 26, 64)         # heads
    struct.pack_into("<I", bs, 28, 0)          # hidden
    struct.pack_into("<I", bs, 32, total_sectors)
    struct.pack_into("<I", bs, 36, fat_sectors)
    struct.pack_into("<H", bs, 40, 0)          # ext flags
    struct.pack_into("<H", bs, 42, 0)          # fs version
    struct.pack_into("<I", bs, 44, ROOT_CLUSTER)
    struct.pack_into("<H", bs, 48, 1)          # FSInfo sector
    struct.pack_into("<H", bs, 50, 6)          # backup boot sector
    bs[64] = 0x80
    bs[66] = 0x29
    struct.pack_into("<I", bs, 67, 0x504F5331)
    bs[71:82] = label.upper().ljust(11)[:11].encode("ascii")
    bs[82:90] = b"FAT32   "
    bs[510] = 0x55
    bs[511] = 0xAA
    img[0:SECTOR] = bs
    img[6 * SECTOR:7 * SECTOR] = bs

    # FSInfo plus its backup, with signatures the firmware checks.
    fsinfo = bytearray(SECTOR)
    struct.pack_into("<I", fsinfo, 0, 0x41615252)
    struct.pack_into("<I", fsinfo, 484, 0x61417272)
    struct.pack_into("<I", fsinfo, 488, clusters - (next_free[0] - 2))
    struct.pack_into("<I", fsinfo, 492, next_free[0])
    struct.pack_into("<I", fsinfo, 508, 0xAA550000)
    img[1 * SECTOR:2 * SECTOR] = fsinfo
    img[7 * SECTOR:8 * SECTOR] = fsinfo

    # Both FAT copies.
    fat_blob = bytearray(fat_sectors * SECTOR)
    for k in range(len(fat)):
        struct.pack_into("<I", fat_blob, k * 4, fat[k])
    for f in range(NUM_FATS):
        off = (RESERVED_SECTORS + f * fat_sectors) * SECTOR
        img[off:off + len(fat_blob)] = fat_blob

    with open(image_path, "wb") as out:
        out.write(img)
    print("mkfat32: %s, %d clusters, %d files" % (image_path, clusters, len(files)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
