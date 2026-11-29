// __planc_hash on a string must hash the characters, not the string header.
// It used to start at the pointer, so it hashed the refcount: two equal
// strings hashed differently depending on how many references they had,
// which is what made a HashMap<string, V> miss keys built at run time.

class Holder {
    public string text;
}

int main () {
    // Adding the substring to a field raises its refcount, so the two
    // strings below have the same contents and different headers.
    var h = new Holder ();
    h.text = "QYQ".substring (1, 1);
    string loose = "ZYZ".substring (1, 1);
    print (@"same=$((__planc_hash (h.text) == __planc_hash (loose)) ? 1 : 0)\n");
    print (@"literal=$((__planc_hash (h.text) == __planc_hash ("Y")) ? 1 : 0)\n");
    print (@"differs=$((__planc_hash (h.text) != __planc_hash ("Z")) ? 1 : 0)\n");
    print (@"empty=$((__planc_hash ("") != __planc_hash ("Y")) ? 1 : 0)\n");
    return 0;
}
