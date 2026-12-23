namespace Geo {
    public struct Vec3 {
        public double x;
        public double y;
        public double z;
    }
}

struct Pt {
    public int x;
    public int y;
}

const int PT_BYTES = sizeof (Pt);
const int INT_BYTES = sizeof (int);

int size_of_type<T> () {
    return sizeof (T);
}

[Packed]
struct PackedBox {
    public uint8 tag;
    public uint32 len;
}

int main () {
    int v = 1;
    int[] arr = new int[3];
    Pt[] pts = new Pt[2];
    PackedBox pb = PackedBox () { tag = (uint8) 7, len = (uint32) 42 };
    print (@"$(sizeof (int)) $(sizeof (Pt)) $(sizeof (v)) $(sizeof (double))\n");
    print (@"$PT_BYTES $INT_BYTES $(sizeof (Geo.Vec3)) $(sizeof (void)) $(sizeof (int[]))\n");
    print (@"$(size_of_type<int> ()) $(size_of_type<Pt> ()) $(sizeof (arr)) $(sizeof (Pt () { x = 1, y = 2 }))\n");
    print (@"$(sizeof (pb)) $(packed_size (pb)) $(sizeof (pb.tag)) $(packed_size (pb.tag)) $(sizeof (pts)) $(sizeof (pts[0]))\n");
    return 0;
}
