async void bounded_producer (Channel<int> ch, string[] log) {
    for (int i = 1; i <= 5; i++) {
        yield ch.send (i * 10);
        log[i - 1] = @"s$i";
    }
    ch.close ();
}

async void bounded_consumer (Channel<int> ch, int[] out_vals) {
    int idx = 0;
    while (idx < 5) {
        var v = yield ch.recv ();
        out_vals[idx] = v;
        idx++;
    }
}

async void str_producer (Channel<string> ch) {
    yield ch.send ("uno");
    yield ch.send ("dos");
    yield ch.send ("tres");
    ch.close ();
}

async void str_consumer (Channel<string> ch) {
    var a = yield ch.recv ();
    var b = yield ch.recv ();
    var c = yield ch.recv ();
    print (@"str:$a,$b,$c\n");
}

async void blocked_sender_close (Channel<int> ch) {
    yield ch.send (1);
    yield ch.send (2);
    // capacity is 1, so the 2nd send suspends until close() wakes it
    print ("sender_woke\n");
}

async void closer_task (Channel<int> ch) {
    yield;
    ch.close ();
    yield ch.recv ();
}

async void par_prod (Channel<int> ch, int start) {
    for (int i = 0; i < 4; i++) {
        yield ch.send (start + i);
    }
}

async void par_cons (Channel<int> ch, int count) {
    int sum = 0;
    for (int i = 0; i < count; i++) {
        var v = yield ch.recv ();
        sum += v;
    }
    print (@"par_sum:$sum\n");
}

int main () {
    // 1. Bounded int channel with backpressure (cap = 2, 5 items)
    var ch = new Channel<int> (2);
    string[] log = new string[5];
    int[] vals = new int[5];
    bounded_producer.begin (ch, log);
    bounded_consumer.begin (ch, vals);
    Async.run ();
    print (@"vals:$(vals[0]),$(vals[1]),$(vals[2]),$(vals[3]),$(vals[4])\n");

    // 2. Bounded string channel (cap = 1) for ARC / refcounting
    var chs = new Channel<string> (1);
    str_producer.begin (chs);
    str_consumer.begin (chs);
    Async.run ();

    // 3. Close wakes suspended sender
    var chc = new Channel<int> (1);
    blocked_sender_close.begin (chc);
    closer_task.begin (chc);
    Async.run ();

    // 4. Parallel bounded channel (2 producers x 4 items, cap = 2)
    var chp = new Channel<int> (2);
    par_prod.begin (chp, 1);
    par_prod.begin (chp, 10);
    par_cons.begin (chp, 8);
    Async.run_parallel (2);

    return 0;
}
