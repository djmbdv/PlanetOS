// A value-type local is captured by copy, so a closure that writes it works on
// a different variable than the enclosing function. That compiles into a program
// that quietly does nothing, so it is rejected instead.
using Planet;
using GLib;

public delegate void Sink (int v);

int main (string[] args) {
    int count = 0;
    Sink add = (v) => {
        count = count + v;
    };
    add (3);
    print (@"count=$count\n");
    return 0;
}
