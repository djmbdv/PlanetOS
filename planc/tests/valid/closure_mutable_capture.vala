using Planet;
using GLib;

public delegate void Sink (int v);
public delegate bool Pred ();
public delegate void Thunk ();

int make_counter (int start) {
    int n = start;
    Sink inc = (d) => {
        n += d;
    };
    inc (5);
    inc (10);
    return n;
}

int nested_mut () {
    int x = 1;
    Thunk outer = () => {
        Thunk inner = () => {
            x = x * 10;
        };
        inner ();
        x += 2;
    };
    outer ();
    return x;
}

int main (string[] args) {
    int count = 0;
    Sink add = (v) => {
        count = count + v;
    };
    add (3);
    add (4);

    int k = 7;
    Pred is7 = () => k == 7;
    bool b1 = is7 ();
    k = 9;
    bool b2 = is7 ();

    string msg = "init";
    Thunk set_msg = () => {
        msg = "updated";
    };
    set_msg ();

    int c = make_counter (100);
    int nx = nested_mut ();
    print (@"count=$count b1=$b1 b2=$b2 msg=$msg c=$c nx=$nx\n");
    return 0;
}
