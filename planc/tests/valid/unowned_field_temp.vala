class Name {
    public string text;
}

Name make (string t) {
    Name n = new Name ();
    n.text = t;
    return n;
}

int main () {
    Name n = make ("hi");
    unowned string s = n.text;
    print (@"$s\n");
    return 0;
}
