static int consume (uint8[] a) {
    return a.length
}

static void main () {
    uint8[] buf = new uint8[16]
    @(uint8[] v = buf, 4) {
        consume (v)
    }
}
