int main () {
    var mu = new Mutex ();
    mu.lock ();
    mu.unlock ();

    var ch = new Channel<int> (2);
    ch.close ();
    print ("sync_no_async:ok\n");
    return 0;
}
