int main () {
    var a = "a,b,c".split (",");
    if (a.length != 3 || a[0] != "a" || a[1] != "b" || a[2] != "c") return 1;

    var b = "foo::bar::baz".split ("::");
    if (b.length != 3 || b[0] != "foo" || b[1] != "bar" || b[2] != "baz") return 2;

    var c = "a,b,c,d".split (",", 2);
    if (c.length != 2 || c[0] != "a" || c[1] != "b,c,d") return 3;

    var d = "a,,b,".split (",");
    if (d.length != 4 || d[0] != "a" || d[1] != "" || d[2] != "b" || d[3] != "") return 4;

    var e = "".split (",");
    if (e.length != 0) return 5;

    var f = "hello".split (",");
    if (f.length != 1 || f[0] != "hello") return 6;

    var g = "abc".split ("");
    if (g.length != 3 || g[0] != "a" || g[1] != "b" || g[2] != "c") return 7;

    print ("str_split OK\n");
    return 0;
}
