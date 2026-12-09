// Pure-Vala GLib.Thread (valadoc.org/glib-2.0/GLib.Thread.html), Mutex, and Cond.
using Planet;
using GLib;

private void _c_glib_thread_trampoline (int slot) {
    _ThreadSlots.trampoline (slot);
#if PLANC
    // A kernel task has no return address on its stack: the body ends the task.
    Sys.sys (11, 0, 0, 0);
#endif
}

namespace GLib {

    public errordomain ThreadError {
        AGAIN
    }

    public delegate uint8[]? ThreadFunc ();
    public delegate uint8[] PthreadFunc (uint8[] arg);
    public delegate void _ThreadEntry (int slot);

    public class _ThreadBase : Object {
        public virtual void _run_slot () {}
    }

    public class _ThreadSlots : Object {
        private static _ThreadBase?[] _slots;
        private static bool[] _used;
        private static int[] _lock;

        private static void ensure_init () {
            if (_slots == null) {
                _slots = new _ThreadBase?[256];
                _used = new bool[256];
                _lock = new int[1];
            }
        }

        public static int alloc (_ThreadBase t) {
            ensure_init ();
            __planc_host_spin_lock (_lock);
            int chosen = -1;
            for (int i = 0; i < _used.length; i++) {
                if (!_used[i]) {
                    _used[i] = true;
                    _slots[i] = t;
                    chosen = i;
                    break;
                }
            }
            __planc_host_spin_unlock (_lock);
            return chosen;
        }

        public static void trampoline (int slot) {
            _ThreadBase? t = null;
            __planc_host_spin_lock (_lock);
            if (_used != null && slot >= 0 && slot < _used.length && _used[slot]) {
                t = _slots[slot];
                _slots[slot] = null;
                _used[slot] = false;
            }
            __planc_host_spin_unlock (_lock);
            if (t != null)
                ((!) t)._run_slot ();
        }
    }

    private void _glib_thread_trampoline (int slot) {
        _ThreadSlots.trampoline (slot);
#if PLANC
        Sys.sys (11, 0, 0, 0);
#endif
    }

    public class Thread : _ThreadBase {
        private string? _name = null;
        private ThreadFunc? _func = null;
        private PthreadFunc? _pfunc = null;
        private uint8[] _parg = new uint8[0];
        private uint8[]? _result = null;
        private int64 _handle = 0;
        private bool _joined = false;
        private bool _has_thread = false;

        public Thread (string? name, ThreadFunc func) {
            _name = name;
            _func = func;
            start_slot ();
        }

        private static int64 _spawn_entry (_ThreadEntry fn, int slot) {
            return __planc_host_thread_spawn (fn, slot);
        }

        public Thread.try_new (string? name, ThreadFunc func) throws ThreadError {
            _name = name;
            _func = func;
            int slot = _ThreadSlots.alloc (this);
            if (slot < 0)
                throw new ThreadError.AGAIN ("No free thread slots");
            _handle = _spawn_entry (_c_glib_thread_trampoline, slot);
            _has_thread = true;
        }

        public Thread.with_arg (string? name, PthreadFunc func, uint8[] arg) {
            _name = name;
            _pfunc = func;
            _parg = arg;
            start_slot ();
        }

        private void start_slot () {
            int slot = _ThreadSlots.alloc (this);
            if (slot >= 0) {
                _handle = _spawn_entry (_c_glib_thread_trampoline, slot);
                _has_thread = true;
            } else {
                _run_slot ();
                _joined = true;
            }
        }

        public override void _run_slot () {
            if (_func != null)
                _result = ((!) _func) ();
            else if (_pfunc != null)
                _result = ((!) _pfunc) (_parg);
        }

        public uint8[]? join () {
            if (_has_thread && !_joined) {
                __planc_host_thread_join (_handle);
                _joined = true;
            }
            return _result;
        }

        private int _exit_code = 0;

        /**
         * True once the thread has ended, without blocking. A task that
         * panics (index out of bounds, null dereference, ...) ends through
         * SYS_EXIT(134) and never reaches the code after its body, so a flag
         * set at the end of the closure is not enough to know it is over.
         * The poll reaps the task, so a later join () returns at once.
         */
        public bool is_finished () {
            if (!_has_thread || _joined)
                return true;
            int rc = Sys.wait_nb ((int) _handle);
            if (rc == -2)
                return false;
            _joined = true;
            _exit_code = (rc < 0) ? 0 : rc;
            return true;
        }

        /** Exit status once finished: 0 for a clean end, 134 after a panic. */
        public int get_exit_code () {
            return _exit_code;
        }

        public bool crashed () {
            return is_finished () && _exit_code != 0;
        }

        public string? get_name () {
            return _name;
        }

        public static bool supported () {
            return true;
        }

        public static void yield_ () {
            Sys.yield_cpu ();
        }
    }

    [AsmBody(@"
        # __thread_trylock(lock_arr in rdi) -> al (bool)
        xor %eax, %eax
        mov $1, %edx
        .byte 0xf0, 0x0f, 0xb1, 0x57, 0x10
        .byte 0x0f, 0x94, 0xc0
        movzbl %al, %eax
        ret
    ")]
    private extern bool __thread_trylock (int[] lock_arr);

    public class RecMutex : Object {
        private int[] _lock = new int[1];
        private int[] _owner = new int[1];
        private int depth = 0;

        public RecMutex () {
            _owner[0] = -1;
        }

        public void @lock () {
            int me = Sys.tid ();
            if (me >= 0 && AtomicPointer.get (Sys.int_arr_addr (_owner)) == me) {
                depth++;
                return;
            }
            while (!AtomicPointer.compare_and_exchange (Sys.int_arr_addr (_lock), 0, 1))
                Sys.wait_addr (_lock, 1, 0);
            AtomicPointer.set (Sys.int_arr_addr (_owner), me);
            depth = 1;
        }

        public bool trylock () {
            int me = Sys.tid ();
            if (me >= 0 && AtomicPointer.get (Sys.int_arr_addr (_owner)) == me) {
                depth++;
                return true;
            }
            if (!AtomicPointer.compare_and_exchange (Sys.int_arr_addr (_lock), 0, 1))
                return false;
            AtomicPointer.set (Sys.int_arr_addr (_owner), me);
            depth = 1;
            return true;
        }

        public void unlock () {
            int me = Sys.tid ();
            if (me >= 0 && AtomicPointer.get (Sys.int_arr_addr (_owner)) != me)
                return;
            depth--;
            if (depth > 0)
                return;
            AtomicPointer.set (Sys.int_arr_addr (_owner), -1);
            AtomicPointer.set (Sys.int_arr_addr (_lock), 0);
            Sys.wake_addr (_lock, 1);
        }
    }

    public class Cond : Object {
        private int[] _seq = new int[1];

        public Cond () {
        }

        // Parks on the sequence word instead of polling: signal/broadcast bump
        // it and wake the waiters through SYS_WAKE_ADDR.
        public void wait (RecMutex mutex) {
            int seen = _seq[0];
            mutex.unlock ();
            Sys.wait_addr (_seq, seen, 0);
            mutex.@lock ();
        }

        public bool wait_until (RecMutex mutex, int64 end_time) {
            int64 now_us = (int64) Sys.ticks () * 10000;
            if (now_us >= end_time)
                return false;
            int seen = _seq[0];
            int timeout_ms = (int) ((end_time - now_us) / 1000);
            if (timeout_ms <= 0)
                timeout_ms = 1;
            mutex.unlock ();
            bool changed = (Sys.wait_addr (_seq, seen, timeout_ms) == 0);
            mutex.@lock ();
            return changed;
        }

        public void signal () {
            AtomicPointer.add (Sys.int_arr_addr (_seq), 1);
            Sys.wake_addr (_seq, 1);
        }

        public void broadcast () {
            AtomicPointer.add (Sys.int_arr_addr (_seq), 1);
            Sys.wake_addr (_seq, int.MAX);
        }
    }

    public class Mutex : Object {
        private int[] _lock = new int[1];

        public Mutex () {
        }

        public void @lock () {
            while (!AtomicPointer.compare_and_exchange (Sys.int_arr_addr (_lock), 0, 1))
                Sys.wait_addr (_lock, 1, 0);
        }

        public bool trylock () {
            return AtomicPointer.compare_and_exchange (Sys.int_arr_addr (_lock), 0, 1);
        }

        public void unlock () {
            AtomicPointer.set (Sys.int_arr_addr (_lock), 0);
            Sys.wake_addr (_lock, 1);
        }
    }

    /**
     * Per-task pointer slot (GLib.Private). Each instance is an independent
     * key; `get`/`set` address the current kernel task through SYS_TID.
     */
    public class Private : Object {
        private const int MAX_TASKS = 256;
        private int[] values = new int[MAX_TASKS];
        private bool[] used = new bool[MAX_TASKS];

        public Private () {}

        public int get () {
            int tid = Sys.tid ();
            if (tid < 0 || tid >= MAX_TASKS || !used[tid])
                return 0;
            return values[tid];
        }

        public void set (int value) {
            int tid = Sys.tid ();
            if (tid < 0 || tid >= MAX_TASKS)
                return;
            values[tid] = value;
            used[tid] = true;
        }

        public int replace (int value) {
            int old = get ();
            set (value);
            return old;
        }

        public void destroy () {}
    }

    public delegate void ThreadPoolFunc (int data);

    private class ThreadPoolJob : Object {
        public int data;
        public bool quit;
        public ThreadPoolJob (int value, bool is_quit = false) { data = value; quit = is_quit; }
    }

    /**
     * Fixed-size worker pool (GLib.ThreadPool) backed by AsyncQueue.
     */
    public class ThreadPool : Object {
        private AsyncQueue<ThreadPoolJob> queue = new AsyncQueue<ThreadPoolJob> ();
        private GenericArray<Thread> workers = new GenericArray<Thread> ();
        private ThreadPoolFunc func;
        private bool stopping = false;
        private int pending = 0;
        private int[] _lock = new int[1];

        public ThreadPool (ThreadPoolFunc func, int max_threads = 4, bool exclusive = false) {
            this.func = func;
            int count = (max_threads <= 0) ? 1 : max_threads;
            // Strong capture on purpose: a weak self let the workers see a
            // cleared pool and fault on `queue.pop` (see docs/06-verification).
            // The cycle pool -> workers -> Thread -> closure is broken by
            // stop (), which drops the worker array.
            ThreadPool self_keep = this;
            ThreadFunc body = () => {
                self_keep.worker ();
                return null;
            };
            for (int i = 0; i < count; i++)
                workers.add (new Thread ("thread-pool", body));
        }

        ~ThreadPool () {
            if (!stopping)
                stop ();
        }

        private void worker () {
            while (true) {
                var job = queue.pop ();
                if (job.quit)
                    return;
                func (job.data);
                __planc_host_spin_lock (_lock);
                if (pending > 0)
                    pending--;
                __planc_host_spin_unlock (_lock);
            }
        }

        public void push (int data) {
            __planc_host_spin_lock (_lock);
            if (stopping) {
                __planc_host_spin_unlock (_lock);
                return;
            }
            pending++;
            __planc_host_spin_unlock (_lock);
            queue.push (new ThreadPoolJob (data));
        }

        public uint unprocessed () {
            __planc_host_spin_lock (_lock);
            int n = pending;
            __planc_host_spin_unlock (_lock);
            return (uint) ((n < 0) ? 0 : n);
        }

        public void stop () {
            __planc_host_spin_lock (_lock);
            if (stopping) {
                __planc_host_spin_unlock (_lock);
                return;
            }
            stopping = true;
            __planc_host_spin_unlock (_lock);
            for (int i = 0; i < workers.length; i++)
                queue.push (new ThreadPoolJob (0, true));
            for (int i = 0; i < workers.length; i++)
                workers[i].join ();
            workers = new GenericArray<Thread> ();
        }
    }

    public class RWLock : Object {
        private int[] _guard = new int[1];
        private int _readers = 0;
        private int _writers_waiting = 0;
        private bool _writer = false;

        public RWLock () {
        }

        public void reader_lock () {
            while (true) {
                __planc_host_spin_lock (_guard);
                if (!_writer && _writers_waiting == 0) {
                    _readers++;
                    __planc_host_spin_unlock (_guard);
                    return;
                }
                __planc_host_spin_unlock (_guard);
                Sys.yield_cpu ();
            }
        }

        public bool reader_trylock () {
            __planc_host_spin_lock (_guard);
            bool ok = (!_writer && _writers_waiting == 0);
            if (ok)
                _readers++;
            __planc_host_spin_unlock (_guard);
            return ok;
        }

        public void reader_unlock () {
            __planc_host_spin_lock (_guard);
            if (_readers > 0)
                _readers--;
            __planc_host_spin_unlock (_guard);
        }

        public void writer_lock () {
            __planc_host_spin_lock (_guard);
            _writers_waiting++;
            while (_writer || _readers > 0) {
                __planc_host_spin_unlock (_guard);
                Sys.yield_cpu ();
                __planc_host_spin_lock (_guard);
            }
            _writers_waiting--;
            _writer = true;
            __planc_host_spin_unlock (_guard);
        }

        public bool writer_trylock () {
            __planc_host_spin_lock (_guard);
            bool ok = (!_writer && _readers == 0);
            if (ok)
                _writer = true;
            __planc_host_spin_unlock (_guard);
            return ok;
        }

        public void writer_unlock () {
            __planc_host_spin_lock (_guard);
            _writer = false;
            __planc_host_spin_unlock (_guard);
        }
    }
}
