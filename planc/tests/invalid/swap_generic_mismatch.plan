// A generic instantiation must keep the swap operands so the same-type check
// still sees the substituted types (int vs long here).
class Bag<A, B> {
    public GenericArray<A> left = new GenericArray<A> ();
    public GenericArray<B> right = new GenericArray<B> ();
    public void sw () { swap (left[0], right[0]); }
}

void main () {
    var bag = new Bag<int, long> ();
    bag.left.add (1);
    bag.right.add (2);
    bag.sw ();
}
