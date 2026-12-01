// Regression test for R-37: 64-bit shifts must not truncate to 32 bits.
int main () {
    int a = 1;
    int b = 32;
    int x = a << b;
    int y = 1 << 32;
    uint64 z = (uint64) 1 << 40;
    int back = (x | 42) >> 32;
    if (x != 4294967296) return 1;
    if (y != 4294967296) return 2;
    if (z != ((uint64) 1 << 40)) return 3;
    if (back != 1) return 4;
    return 0;
}
