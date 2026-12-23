// Plan makes the statement terminator optional: a newline ends a statement,
// so the compiler must accept a body without semicolons.

class Counter {
    public int value = 0;

    public void bump () {
        value = value + 1
    }
}

int main () {
    var c = new Counter ()
    c.bump ()
    c.bump ()
    print ("x\n")
    if (c.value != 2) return 1
    return 0
}
