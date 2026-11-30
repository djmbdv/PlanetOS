# Slice 57 — parallel code generation, measured

`planc` had two parallel paths: preprocessing (one worker per source file) and
code generation (`n_orig >= 8 && ncpus > 1` → one worker per core). Both are now
**opt-in** (`--threads=N`, default 1), because on a many-core host they were
slower than doing the work in one thread. This slice records the measurement,
the two defects behind it, and what has to change before the workers can come
back.

## What was measured

Self-compile of the compiler's own 18 sources (~200 k lines), same input and
same output for both compilers:

| Compiler | CPUs | wall | user | sys |
|---|---|---|---|---|
| `planc` built by `valac` (GLib) | 1 | 8.0 s | 8.0 s | 0.06 s |
| `planc` built by `valac` (GLib) | 28 | 5.7 s | 27 s | 68 s |
| `planc` built by `planc`, workers | 1 | 6.7 s | 6.7 s | 0.06 s |
| `planc` built by `planc`, workers | 2 | 11.6 s | 22 s | 0.09 s |
| `planc` built by `planc`, workers | 4 | 24.1 s | 93 s | 0.10 s |
| `planc` built by `planc`, workers | 8 | 41.0 s | 315 s | 0.13 s |
| `planc` built by `planc`, workers | 28 | 50.6 s | **1136 s** | 1.1 s |
| `planc` built by `planc`, `--threads=1` | 1 | **6.6 s** | 6.6 s | 0.07 s |

The scaling is inverted and the CPU time is superlinear: 28 workers spend 168×
the CPU of one worker to take 7.7× longer. That is a spinlock convoy, not
useful parallelism.

The generated code itself is good: single-threaded, `planc` beats the GLib build
by 16 % (`-O0`) and 20 % (`-O2`, 6.3 s). The GLib build only wins on wall time at
28 CPUs because it *does* scale — GLib's allocator keeps per-thread magazines,
so it pays syscalls (68 s of system time) instead of cache-line ping-pong.

## Defect 1 — one allocator lock for every worker

The runtime allocator is thread-safe but global: every small allocation and every
free takes the same spinlock at `[bss + 96]`, and every allocation bumps a
`lock inc qword` counter in the shared header. The code generator allocates
constantly per function (emitter buffers, one object per patch, one object per
symbol, one object per debug line), so every worker queues on one cache line.
`solve` is `pause` in a loop, which turns the convoy into pure CPU burn.

Sharding it needs a per-thread arena. There is no TLS yet: the emitted binary is
static with no libc, so a per-thread base pointer means `arch_prctl` plus `%fs`
addressing in the thread trampoline and in `__planc_alloc`. That is a runtime
change of its own, and it also has to answer for the PlanetOS target (which has
no threads) and the PE target (TEB). Until then the workers cannot pay off.

## Defect 2 — workers mutate the `Program`

`generate_function` can append to `Program` while other workers read it:

- calling a **generic function** goes through `instantiate_function`, which
  appends the clone to `functions` and runs `monomorphize_all` again (which can
  append classes, structs and delegates);
- typing a **tuple literal** synthesizes its struct in `expr_type_full`.

Both mutate `GenericArray` storage and the lazy name indexes (`fn_idx`,
`class_idx`, …), which rehash in place without atomics. A reader that is in the
middle of `find_class` sees a half-built table.

This is not theoretical: with 28 workers, **1 run in 15** died with

```
planc: panic: memory error (double free or corrupted block)
planc: planc/src/spirv.vala:59:22: syntax error: unsupported const type
```

(the second line is a source that had already been overwritten). 0 in 5 at 4
workers, 0 in 10 at 1 worker.

## What was changed

- `--threads=N` (default **4**, capped by the core count) sets the worker count
  for preprocessing and code generation. `--threads=1` is the deterministic
  single-threaded path and still the cheapest in CPU.
- `Program.saw_tuple` is set by the parser when it builds a tuple literal, and
  `Codegen.program_needs_serial_codegen ()` also checks for generic function
  templates. A program that uses either keeps the single-threaded path even
  when `--threads>1` is asked for, so the mutation above cannot happen.
- The acquire loops (allocator, `unref` free list, large-block list and
  `lock (obj)`) are test-and-test-and-set with a bounded pause and a
  `sched_yield` backoff (`__planc_lock_backoff`) instead of a bare `xchg`/`pause`
  spin, so a waiter that loses stops hammering the lock's cache line.
- Verified: `planc/tests/run.sh` 353/353; fixed-point bootstrap
  `sha256(planc2) == sha256(planc3)`; `--threads=28` is deterministic across runs
  (but produces a different, equally valid image: the per-worker emitters
  intern strings privately, so `.rodata` differs from the serial build).

Effect of the backoff alone, same self-compile:

| Workers | before | after |
|---|---|---|
| 1 | 6.6 s / 6.6 s CPU | 6.6 s / 6.6 s CPU |
| 4 | 24.1 s / 93 s | 20.5 s / 79 s |
| 8 | 41.0 s / 315 s | 28.7 s / 208 s |
| 28 | 50.6 s / 1136 s | 34.5 s / 700 s |

29 % less wall time and 38 % less CPU at 28 workers, with nothing changed on the
serial path. It is not enough: the workers still serialise on one lock, so more
threads still means less throughput. That needs the allocator to stop being a
single object.

## Per-thread allocator state

The state layout was already the right one, so it did not have to be rewritten —
it had to be *moved*. Every offset in the 112-byte block (free lists at `+32`,
lock at `+96`, large list at `+104`) is unchanged; the block itself is now per
thread:

```
// per-thread page, mmap(4096) at _start and in the clone() child
fs:0x800  qword  ->  this thread's 112-byte state block (page + 0x810)
```

`__planc_alloc` / `__planc_unref` read the base with `mov rbx, fs:0x800` and
everything else is untouched. `arch_prctl(ARCH_SET_FS = 0x1002, page)` installs
it; `clone()` does not pass `CLONE_SETTLS`, and the fs base is per thread, so
each child installs its own while the parent keeps its. The counters
(`alloc_count`/`free_count`) stay in `.bss` behind `lock inc [rip + …]` so
`--check-leaks` still counts every thread's blocks.

When the state is *not* per thread, the workers are disabled: a `.dlib` never
runs `_start`, and the PlanetOS, PE and freestanding targets keep the shared
block. `--target=windows` builds therefore stay serial.

Self-compile of the compiler's own sources, same input, same output:

| Configuration | wall | CPU |
|---|---|---|
| `valac` (GLib) | 5.7 s | 95 s |
| `planc`, 1 thread | 7.8 s | 7.7 s |
| `planc`, 4 threads (default) | **4.8 s** | 15 s |
| `planc`, 28 threads | 5.7 s | 97 s |
| `planc`, 28 threads, before this slice | 50.6 s | 1136 s |

Three things follow from the table. The parallel path now scales — 1 thread to 4
is 1.6× on wall time — and it is what makes `planc` faster than its own GLib
build in wall time, not just in CPU. Beyond 4 threads it stops improving: what
is left is the serial part (parse, merge, relocation). And the CPU cost of the
parallel path is real (2× at 4 threads) because the merge and the relocation
passes are still single-threaded; `--threads=1` remains the cheapest setting and
is what the CPU-focused measurements in slice 51 use.

Caveat on the absolute numbers: this host is shared, and the serial figure in
particular moved by ±19 % between builds of the same sources (code layout, not
logic). The comparisons above are worth a factor, not a percent.

Two bugs were found while doing this, and both are pinned by the suite:

- `_start` loaded `argc`/`argv` into rdi/rsi and then called the TLS setup,
  which clobbers both; `main (string[] args)` saw garbage. The setup now runs
  first.
- the acquire-loop parameter was named `base`, a keyword in the dialect. `valac`
  accepted it and read the wrong register (every allocation took the lock of
  address 0), which the 353-case suite caught immediately.

## After that

1. **Freeze the `Program` before the workers start** instead of falling back to
   serial: pre-instantiate generic functions and pre-synthesize tuple structs,
   then assert that nothing appends while the workers run.
2. Only then raise the default. Note that step 1 also fixes the 4× CPU overhead
   the GLib build pays, so the honest target is "faster than `valac` in both wall
   and CPU time", not just the former.
