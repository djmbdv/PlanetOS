#include <stdio.h>
#include <math.h>

static int sum_offset(const int *arr, int n) {
    const int *p = n + arr;
    const int *q = p - 1;
    return *p + *q;
}

int main(void) {
    int a[5] = {10, 20, 30, 40, 50};
    (void) a;
    int k = (int) 3;
    printf("sum=%d\n", sum_offset(a, k));
    printf("ctz=%d clz=%d pop=%d pop64=%d\n",
           __builtin_ctz(0x18u), __builtin_clz(1u),
           __builtin_popcount(0x5A5Au),
           __builtin_popcountll(0x123456789ABCDEF0ULL));
    printf("fl=%d ce=%d tr=%d\n", (int) floor((double) -2.3), (int) ceil(-2.3), (int) trunc(-2.3));
    return 0;
}
