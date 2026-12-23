[Packed]
struct P7 {
    public uint8 a;
    public uint16 b;
    public uint32 c;
}

[Packed]
struct P9 {
    public uint64 a;
    public uint8 b;
}

struct UnpackedPt {
    public int x;
    public int y;
}

int main () {
    print (@"$(packed_size (uint8)) $(sizeof (uint8))\n");
    print (@"$(packed_size (uint16)) $(sizeof (uint16))\n");
    print (@"$(packed_size (uint32)) $(sizeof (uint32))\n");
    print (@"$(packed_size (float)) $(sizeof (float))\n");
    print (@"$(packed_size (bool)) $(sizeof (bool))\n");
    print (@"$(packed_size (int)) $(sizeof (int))\n");
    print (@"$(packed_size (P7)) $(sizeof (P7))\n");
    print (@"$(packed_size (P9)) $(sizeof (P9))\n");
    print (@"$(packed_size (UnpackedPt)) $(sizeof (UnpackedPt))\n");
    return 0;
}
