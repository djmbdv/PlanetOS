// An array of delegates is not supported yet: a delegate carries a closure
// environment reference, and array elements cannot retain it. The rejection has
// to stay a clear diagnostic (and this test has to be updated, not deleted, the
// day the runtime learns to keep those environments alive).

delegate int Op (int a, int b);

int add_op (int a, int b) { return a + b; }

int main () {
    Op[] ops = { add_op, (a, b) => a - b };
    return ops[0] (1, 2);
}
