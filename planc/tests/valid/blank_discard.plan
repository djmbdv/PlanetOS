int counter = 0;

int side_effect () {
    counter += 1;
    return counter * 10;
}

(int, int, int) triple () {
    return (11, 22, 33);
}

(int, string) pair () {
    return (44, "ok");
}

int main () {
    int _ignored = 99;
    var (_, mid, _) = triple ();
    var (first, _) = pair ();
    _ = side_effect ();
    var _ = side_effect ();
    print (@"mid=$mid first=$first counter=$counter\n");
    return 0;
}
