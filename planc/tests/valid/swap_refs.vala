// swap must move ownership of reference values without leaking or dropping a
// value twice. This file is also run with --check-leaks (see tests/run.sh), so
// it deliberately contains no reference cycles.
class Item {
    public string label;
    public int[] data;

    public Item (string label) {
        this.label = label;
        this.data = new int[] { 1, 2, 3 };
    }
}

void main() {
    string a = "left";
    string b = "right";
    swap (a, b);
    print (@"$a $b\n");

    var x = new Item ("x");
    var y = new Item ("y");
    swap (x, y);
    print (@"$(x.label) $(y.label) $(x.data.length)\n");

    var items = new GenericArray<Item> ();
    items.add (new Item ("one"));
    items.add (new Item ("two"));
    swap (items[0], items[1]);
    print (@"$(items[0].label) $(items[1].label)\n");

    Item[] arr = new Item[2];
    arr[0] = new Item ("zero");
    arr[1] = new Item ("uno");
    swap (arr[0], arr[1]);
    print (@"$(arr[0].label) $(arr[1].label)\n");
}
