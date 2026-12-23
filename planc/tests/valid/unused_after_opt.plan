// -O2 folds constants, inlines small method bodies and deletes a loop whose
// condition became provably false. Each of those used to remove the only read
// of a local from the AST, so the unused-variable check (which runs after the
// optimizer) reported variables the source clearly reads. Only `z` is never
// read; the compiler must warn about it and about nothing else.
public class Folded {
    public static int in_return (int c1) {
        int v = 5;
        return c1 + v;
    }

    public static void in_call_arg (int c1) {
        int v = 5;
        sink (c1 + v);
    }

    public static int dead_loop (int c1) {
        int limit = 5 * 0;
        int i = 0;
        while (i < limit)
            i = i + 1;
        return c1 + i;
    }

    public static int really_unused (int c1) {
        int z = c1;
        return c1;
    }

    public static void sink (int x) {
    }
}

public static int main (string[] args) {
    Folded.in_call_arg (1);
    int r = Folded.in_return (1) + Folded.dead_loop (1) + Folded.really_unused (1);
    print (@"$r\n");
    return 0;
}
