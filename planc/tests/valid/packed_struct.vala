[Packed]
struct PackedHdr {
    public uint8 magic;
    public uint16 kind;
    public uint32 size;
}

[Packed]
struct PackedInner {
    public uint8 a;
    public uint16 b;
}

[Packed]
struct PackedOuter {
    public PackedInner inner;
    public uint8 tag;
    public uint32 val;
}

[Packed]
struct PackedBig {
    public uint64 a;
    public uint8 b;
}

const int HDR_SIZEOF = sizeof (PackedHdr);
const int HDR_PACKED = packed_size (PackedHdr);

int packed_size_of<T> () {
    return packed_size (T);
}

PackedHdr make_hdr (uint8 m, uint16 k, uint32 s) {
    return PackedHdr () { magic = m, kind = k, size = s };
}

int main () {
    PackedHdr h = make_hdr ((uint8) 0xAB, (uint16) 0x1234, (uint32) 0xCAFEBABE);
    PackedHdr copy = h;
    copy.kind = (uint16) 0x5678;

    print (@"$(sizeof (PackedHdr)) $(packed_size (PackedHdr)) $HDR_SIZEOF $HDR_PACKED $(packed_size_of<PackedHdr> ())\n");
    print (@"$(h.magic) $(h.kind) $(h.size) $(copy.magic) $(copy.kind) $(copy.size)\n");

    PackedOuter o = PackedOuter () {
        inner = PackedInner () { a = (uint8) 11, b = (uint16) 2222 },
        tag = (uint8) 33,
        val = (uint32) 444444
    };
    print (@"$(sizeof (PackedOuter)) $(packed_size (PackedOuter)) $(o.inner.a) $(o.inner.b) $(o.tag) $(o.val)\n");

    o.inner = PackedInner () { a = (uint8) 55, b = (uint16) 6666 };
    print (@"$(o.inner.a) $(o.inner.b) $(o.tag) $(o.val)\n");

    print (@"$(sizeof (PackedBig)) $(packed_size (PackedBig))\n");
    return 0;
}
