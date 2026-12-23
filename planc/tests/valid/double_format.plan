// Scientific notation with more than one mantissa digit used to print the
// write cursor instead of the copied digits: __planc_double_to_str emitted
// `lea r14, [r13+1]` where it meant `lea rsi, [r13+1]` (a stray REX.R), so
// 1.234e-30 came out as "1.1[e-30" followed by stack garbage. Scaling by 10
// one step at a time also lost the low digits for large exponents.
void main () {
    print (@"a=$(1.234567890123456e-30)\n");
    print (@"b=$(1.4142135623730951e-30)\n");
    print (@"c=$(1e-306)\n");
    print (@"d=$(1e-30)\n");
    print (@"e=$(1e30)\n");
    print (@"f=$(1e308)\n");
    print (@"g=$(1e-308)\n");
    print (@"h=$(0.00001234)\n");
    print (@"i=$(1.5e-6)\n");
    print (@"j=$(12.5e-8)\n");
    print (@"k=$(9.876543210987654e30)\n");
    print (@"l=$(-1.234567890123456e100)\n");
    print (@"m=$(3.141592653589793)\n");
    print (@"n=$(1.0e14)\n");
    print (@"o=$(1.0e15)\n");
}
