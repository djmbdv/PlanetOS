struct PackedHdr {
    public uint32 size;
    public uint32 flags;
}

static void main () {
    uint8[] buf = new uint8[32]
    for (int i = 0; i < buf.length; i++)
        buf[i] = (uint8) 0

    @(int32[] ints = buf) {
        print (@"view_ints_length=$(ints.length)\n")
        ints[0] = 42
        ints[1] = -7
    }
    print (@"view_int_bytes=$(buf[0]) $(buf[1]) $(buf[4]) $(buf[5])\n")

    @(PackedHdr hdr = buf, 4) {
        hdr.size = 128u
        hdr.flags = 7u
    }
    print (@"view_struct=$(buf[4])\n")

    @(uint16[] words = buf, 8) {
        print (@"view_words_length=$(words.length)\n")
        words[0] = (uint16) 0x1234
    }
    print (@"view_offset_bytes=$(buf[8]) $(buf[9])\n")
}
