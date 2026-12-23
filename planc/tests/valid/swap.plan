// swap (a, b): exchanges two lvalues of the same type without a temporary.
class Pair {
    public int x = 1;
    public int y = 2;
    public string name = "p";
}

class Node {
    public int v;
    public Node (int v) { this.v = v; }
}

class Link {
    public int v;
    public Link next;
    public Link (int v) { this.v = v; Link self_ref = this; this.next = self_ref; }
}

class Bag<G> {
    public GenericArray<G> items = new GenericArray<G> ();
    public void add (G item) { items.add (item); }
    public void sw (int a, int b) { swap (items[a], items[b]); }
}

int calls = 0;

int next_index () {
    calls++;
    return calls - 1;
}

void main() {
    // locals of several types
    int a = 3;
    int b = 7;
    swap (a, b);
    double d1 = 1.5;
    double d2 = -2.5;
    swap (d1, d2);
    string s1 = "left";
    string s2 = "right";
    swap (s1, s2);
    bool t = true;
    bool f = false;
    swap (t, f);
    print (@"locals $a $b $(d1 == -2.5 ? 1 : 0) $(d2 == 1.5 ? 1 : 0) $s1 $s2 $(t ? 1 : 0) $(f ? 1 : 0)\n");

    // array elements, including the same element twice (a no-op)
    int[] arr = { 10, 20, 30, 40 };
    swap (arr[0], arr[3]);
    swap (arr[1], arr[1]);
    int i = 1;
    int j = 2;
    swap (arr[i], arr[j]);
    swap (arr[i + 1], arr[j + 1 - 2]);
    print (@"array $(arr[0]) $(arr[1]) $(arr[2]) $(arr[3])\n");

    // fields
    var p = new Pair ();
    swap (p.x, p.y);
    var q = new Pair ();
    q.name = "q";
    swap (p.name, q.name);
    print (@"fields $(p.x) $(p.y) $(p.name) $(q.name)\n");

    // object references swap, the objects themselves are untouched
    var n1 = new Node (1);
    var n2 = new Node (2);
    swap (n1, n2);
    print (@"refs $(n1.v) $(n2.v)\n");

    // side effects run exactly once per operand, left to right
    int[] seq = { 100, 200, 300 };
    swap (seq[next_index ()], seq[next_index ()]);
    print (@"once calls=$calls seq=$(seq[0]),$(seq[1]),$(seq[2])\n");

    // an operand read by the other operand's lvalue is frozen before the
    // stores; otherwise `i` would index the array after it changed
    int k = 0;
    int[] alias = { 11, 22, 33 };
    swap (k, alias[k]);
    print (@"alias-index $k $(alias[0]) $(alias[1])\n");
    int[] nest = { 1, 10, 20 };
    swap (nest[0], nest[nest[0]]);
    print (@"alias-nest $(nest[0]) $(nest[1]) $(nest[2])\n");
    // the mirrored form: the element is written first, `i` after, so the
    // index still sees the old `i`
    int[] mirror = { 40, 50 };
    int mi = 0;
    swap (mirror[mi], mi);
    print (@"alias-mirror $mi $(mirror[0]) $(mirror[1])\n");
    var l1 = new Link (1);
    var l2 = new Link (2);
    l1.next = l2;
    l2.next = l2;
    var head = l1;
    swap (head, head.next);
    print (@"alias-member $(head.v) $(l1.next.v) $(l1.next == head ? 1 : 0)\n");

    // type parameters are compared by name, so a generic container swaps too
    var bag = new Bag<string> ();
    bag.add ("one");
    bag.add ("two");
    bag.sw (0, 1);
    print (@"generic $(bag.items[0]) $(bag.items[1])\n");

    // dereference operands store through the pointer's current value
    int[] through = { 5, 6 };
    int* fp = &through[0];
    int* fq = &through[1];
    swap (*fp, *fq);
    print (@"deref $(through[0]) $(through[1])\n");

    // swap inside a loop: reverse an array in place
    int[] rev = { 1, 2, 3, 4, 5 };
    int lo = 0;
    int hi = rev.length - 1;
    while (lo < hi) {
        swap (rev[lo], rev[hi]);
        lo++;
        hi--;
    }
    print (@"reverse $(rev[0]) $(rev[1]) $(rev[2]) $(rev[3]) $(rev[4])\n");
}
