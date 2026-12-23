// Integer arithmetic on class constants must not look like string
// concatenation to the [NoAlloc] checker, or every address computation
// written as `Class.BASE + i * SLOT` is rejected as a heap allocation.

public sealed class Layout {
    public const int BASE = 4096;
    public const int STRIDE = 64;
}

public sealed class Node {
    private const int SLOT = 16;

    [NoAlloc]
    public static int slot_addr (int s) {
        if (s < 0 || s >= 8)
            return 0;
        return Layout.BASE + s * SLOT;
    }

    [NoAlloc]
    public static int stride_addr (int s) {
        return Layout.BASE + s * Layout.STRIDE;
    }
}

[NoAlloc]
public static int free_slot_addr (int s) {
    return Layout.BASE + s * Node.SLOT;
}

// The checker only considers `A + B` for string concatenation in programs that
// have string-typed slots, so keep one here: without it the false positive
// cannot trigger at all.
public static string label () {
    return "node";
}

public static int main () {
    if (label () != "node") return 4;
    if (Node.slot_addr (3) != Layout.BASE + 48) return 1;
    if (Node.stride_addr (2) != Layout.BASE + 128) return 2;
    if (free_slot_addr (5) != Layout.BASE + 80) return 3;
    print ("noalloc_class_consts OK\n");
    return 0;
}
