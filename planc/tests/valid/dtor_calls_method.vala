// A destructor may call a method on `this`. The runtime marks the object as
// dying before the destructor runs, and retaining a dying object panics, so
// the prologue's retain of `this` used to turn every `~T () { helper (); }`
// into "planc: panic: memory error" whenever the method was not a no-op.

class Resource {
    public int released = 0;

    public void release () {
        released = released + 1;
        print (@"release released=$released\n");
    }

    public void twice () {
        release ();
        release ();
    }

    ~Resource () {
        print ("dtor\n");
        twice ();
    }
}

int main () {
    var res = new Resource ();
    print (@"alive released=$(res.released)\n");
    print ("main done\n");
    return 0;
}
