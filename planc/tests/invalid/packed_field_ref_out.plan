[Packed]
struct PackedPair {
    public uint8 a;
    public uint32 b;
}

void inc_u32 (ref uint32 x) {
    x += (uint32) 1;
}

int main () {
    PackedPair p = PackedPair () { a = (uint8) 1, b = (uint32) 2 };
    inc_u32 (ref p.b);
    return (int) p.b;
}
