[Packed]
struct PackedItem {
    public uint8 id;
    public uint16 kind;
    public uint32 val;
}

void bump (ref PackedItem it) {
    it.val += (uint32) 10;
}

int main () {
    PackedItem[] arr = new PackedItem[3];
    arr[0] = PackedItem () { id = (uint8) 1, kind = (uint16) 10, val = (uint32) 100 };
    arr[1] = PackedItem () { id = (uint8) 2, kind = (uint16) 20, val = (uint32) 200 };
    arr[2] = PackedItem () { id = (uint8) 3, kind = (uint16) 30, val = (uint32) 300 };

    bump (ref arr[1]);

    uint64 sum = 0;
    foreach (var it in arr) {
        sum += (uint64) it.id + (uint64) it.kind + (uint64) it.val;
    }
    print (@"$sum $(arr[1].val)\n");
    return 0;
}
