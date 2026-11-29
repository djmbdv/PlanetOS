[Packed]
struct BadPacked {
    public uint8 a;
    public string s;
}

int main () {
    BadPacked b = BadPacked () { a = (uint8) 1, s = "hi" };
    return (int) b.a;
}
