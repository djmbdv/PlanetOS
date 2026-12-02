#include <stdio.h>

static int test_backward_and_forward(int limit) {
    int i = 0;
    int sum = 0;
retry:
    if (i >= limit)
        goto done;
    sum += i;
    i++;
    if (i < limit)
        goto retry;
done:
    return sum;
}

static int test_hoisted_with_later_label(int mode) {
    int res = 10;
    if (mode == 1) {
        res = 100;
        goto err_tail;
    }
    if (mode == 2)
        goto after_err;
    res += 5;
after_err:
    res += 1;
    return res;

    if (0) {
    err_tail:
        res += 2;
        return res;
    }
}

int main(void) {
    printf("bf=%d\n", test_backward_and_forward(5));
    printf("h1=%d\n", test_hoisted_with_later_label(1));
    printf("h2=%d\n", test_hoisted_with_later_label(2));
    printf("h0=%d\n", test_hoisted_with_later_label(0));
    return 0;
}
