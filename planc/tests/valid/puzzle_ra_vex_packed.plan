class Counter {
    public int val;
    public Counter (int v) { val = v; }
}

int sum_u8 (in uint8[] a) {
    int s = 0;
    for (int i = 0; i < a.length; i++) {
        s = s + a[i];
    }
    return s;
}

int sum_i16 (in int16[] a) {
    int s = 0;
    for (int i = 0; i < a.length; i++) {
        s = s + a[i];
    }
    return s;
}

uint8 inc_wrap_u8 (uint8 x) {
    uint8 y = x;
    y++;
    return y;
}

int switch_and_foreach (in int16[] arr, int mode) {
    int acc = 0;
    switch (mode) {
        case 1:
            foreach (int16 v in arr) {
                acc += v;
            }
            break;
        case 2:
            inverse_foreach (int16 v in arr) {
                acc += v * 2;
            }
            break;
        default:
            acc = -1;
            break;
    }
    return acc;
}

int read_unowned_cls (unowned Counter c) {
    return c.val;
}

uint64 bmi_shift (uint64 x, uint64 s1, uint64 s2) {
    return (x << s1) ^ (x >> s2);
}

int main () {
    int n = 73;
    uint8[] a = new uint8[n];
    uint8[] b = new uint8[n];
    uint8[] c = new uint8[n];
    for (int i = 0; i < n; i++) {
        a[i] = (uint8) (i & 0xFF);
        b[i] = (uint8) ((i * 3) & 0xFF);
    }
    for (int i = 0; i < n; i++) {
        c[i] = a[i] ^ b[i];
    }
    for (int i = 0; i < n; i++) {
        a[i] += 2;
    }
    uint8[] d = new uint8[n];
    for (int i = 0; i < n; i++) {
        d[i] = a[i];
    }

    int16[] w1 = new int16[37];
    int16[] w2 = new int16[37];
    int16[] w3 = new int16[37];
    for (int i = 0; i < 37; i++) {
        w1[i] = (int16) (i - 10);
        w2[i] = (int16) (i + 3);
    }
    for (int i = 0; i < 37; i++) {
        w3[i] = w1[i] * w2[i];
    }
    for (int i = 0; i < 37; i++) {
        w1[i] -= 1;
    }

    var ctr = new Counter (42);
    unowned Counter uc = ctr;

    int su8 = sum_u8 (d);
    int sc = sum_u8 (c);
    int si16 = sum_i16 (w3);
    int sw1 = switch_and_foreach (w1, 1);
    int sw2 = switch_and_foreach (w1, 2);
    uint8 wr = inc_wrap_u8 ((uint8) 255);
    uint64 sh = bmi_shift (0x123456789ABCDEF0UL, 5UL, 7UL);
    int cv = read_unowned_cls (uc);

    print (@"su8=$su8 sc=$sc si16=$si16 sw1=$sw1 sw2=$sw2 wr=$wr cv=$cv sh=$sh\n");
    return 0;
}
