# Slice 57 — parallel code generation, measured

`planc` had two parallel paths: preprocessing (one worker per source file) and
code generation (`n_orig >= 8 && ncpus > 1` → one worker per core). Both now
follow `--threads=N` (default **4**), which started as opt-in (default 1) because
on a many-core host they were slower than doing the work in one thread. This
slice records the measurement, the three defects behind it, and what has to
change before the workers can come back.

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

## Defect 3 — the optimizer ignored `--threads` and named its temps globally

The AST optimizer has its own worker pool, and it started **before** any of the
above: it spawns `cpu_count ()` workers whenever the program has 16 functions or
more, whatever `--threads` says and whatever the target is. A `--threads=1
--target=planetos` build still ran the optimizer on 28 threads.

That was invisible until two builds of the same OS image were compared. The
temps the optimizer synthesises are named from counters that live on the
`Optimizer` object —

```
__licm_<n>          loop-invariant hoisting
__sra_<v>_<f>_<n>   scalar replacement of aggregates
__fe_i_<n>          foreach lowering
```

— one `Optimizer` (and therefore one counter) per worker, incremented for the
whole program. Which function a worker picks up next is decided by a shared
counter, so the same temp got `__licm_6` in one build and `__licm_4` in the
next. The generated code is unaffected — the names are function-local — but the
names end up in `.debug_info`, and for `--target=planetos` also in the symbol
table of the image. Two consecutive compiles of the same source therefore
produced different bytes:

```
$ planc -O2 --target=planetos compositor.elf   # twice, same binary
23 bytes differ, all of them digits inside "__licm_N"
```

The same input compiled with the `valac` build and with the `planc` build
differed in 34 589 bytes of `.debug_info` for that reason alone — which is how
this was found.

## What was changed

- `--threads=N` (default **4**, capped by the core count) sets the worker count
  for preprocessing, optimization and code generation. `--threads=1` is the
  deterministic single-threaded path and still the cheapest in CPU.
- The three optimizer counters are reset in `opt_func`, i.e. per function, so
  the names no longer depend on the order the workers picked functions up. The
  optimizer also honours `--threads` and the target gate now, and it fills the
  program's name indexes (`sync_indexes`) before the workers start so their
  `find_class`/`find_const` lookups stay read-only.
- `Program.saw_tuple` is set by the parser when it builds a tuple literal, and
  `Codegen.program_needs_serial_codegen ()` also checks for generic function
  templates. A program that uses either keeps the single-threaded path even
  when `--threads>1` is asked for, so the mutation above cannot happen.
- The acquire loops (allocator, `unref` free list, large-block list and
  `lock (obj)`) are test-and-test-and-set with a bounded pause and a
  `sched_yield` backoff (`__planc_lock_backoff`) instead of a bare `xchg`/`pause`
  spin, so a waiter that loses stops hammering the lock's cache line.
- Verified: `planc/tests/run.sh` 354/354 (the new `determinism_o2` case compiles
  the same source twice at `-O2 --target=planetos` and compares the bytes);
  fixed-point bootstrap `sha256(planc2) == sha256(planc3)`; `--threads=28` is
  deterministic across runs (but produces a different, equally valid image: the
  per-worker emitters intern strings privately, so `.rodata` differs from the
  serial build).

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

## The same image from either compiler

The reason the counters above were ever looked at: building all of PlanetOS with
a `planc` that `valac` produced, and with one that `planc` produced, and
comparing. `run-qemu.sh --build-only` is 58 artifacts (14 `.dlib` + their 14 `.hlib`, 24
`.elf`, the freestanding `planet-kernel`, 2 `.spv`, one `.b`/`.plan` and
`disk.img`), built in six dependency waves with `PLANC_JOBS=8`; both runs use
the **same output directory**, because the `.hlib` path of the library the
sources import is embedded in every binary and a different `$OUT` alone makes
them differ.

With defect 3 fixed the two compilers agree exactly:

```
58/58 artifacts byte-identical   (sha256, both directions)
```

Before the fix, four artifacts differed in that same comparison — `planc.elf`,
`planet-kernel`, `compositor.elf` (34 589 bytes, all of them `__licm_N` digits in
`.debug_info`) and `disk.img`, which embeds the other three. `compositor.elf`
also differed when the *same* compiler was run twice, which is what pointed at
the optimizer rather than at a difference between the two compilers.

Time to build the whole system, three runs each, alternating:

| `planc` built by | wall | user | sys |
|---|---|---|---|
| `valac` (GLib) | 20.7 s / 21.1 s / 21.0 s | 34.7 s / 35.0 s / 35.3 s | 0.7 s |
| `planc` (self-hosted) | **19.3 s / 19.6 s / 19.5 s** | **31.4 s / 31.7 s / 31.7 s** | 0.8 s |

7.5 % less wall time and 9.5 % less CPU for the same bytes. The shape of the
build explains the size: `planc.elf` — the compiler compiled for `--target=
planetos` — is 11.0 s of the ~19 s, and no other single artifact passes 2.5 s.
Per artifact, best of three with each compiler:

| Artifact | `valac` | self-hosted |
|---|---|---|
| `planc.elf` (planetos planc) | 11.81 s | **11.13 s** (−6 %) |
| `gtk.dlib` | 2.69 s | **2.32 s** (−14 %) |
| `compositor.elf` | 2.54 s | **2.43 s** (−4 %) |
| `glib.dlib` | 0.76 s | **0.74 s** (−3 %) |
| `planet-kernel` (`--freestanding`) | **0.47 s** | 0.54 s (+15 %) |

The kernel is the one workload where the self-hosted compiler is slower, and it
is consistently so: 0.38/0.40 s at `-O0`, 0.35/0.39 s at `-O1`, 0.47/0.54 s at
`-O2`. The gap grows with the optimisation level, so it is not startup cost (a
one-file compile is under 10 ms with both) — the frontend of the native build is
simply slower on that input, and the two binaries differ in memory behaviour
throughout (GLib's allocator against `planc`'s own). It costs 70 ms in a 19 s
build.

## After that

1. **Freeze the `Program` before the workers start** instead of falling back to
   serial: pre-instantiate generic functions and pre-synthesize tuple structs,
   then assert that nothing appends while the workers run.
2. Only then raise the default. Note that step 1 also fixes the 4× CPU overhead
   the GLib build pays, so the honest target is "faster than `valac` in both wall
   and CPU time", not just the former.
3. The freestanding kernel is the one build where the self-hosted compiler loses
   to the GLib one, and the loss grows with `-O`. A profile of that 0.54 s build
   would say whether it is the allocator or the frontend.

## Follow-up: eliminating global counter contention & scaling to 8 threads

Profiling the native self-compile with the new `--timings` flag (19 `.plan`
files, ~2.4 MB, 1,720 functions, `debian:bookworm-slim` in Docker, 12 CPUs)
exposed three compounding bottlenecks in `codegen`:

1. **Global `.bss` `alloc_count`/`free_count` bouncing:** even with `tls_alloc`
   enabled and `--check-leaks` off, `__planc_alloc` and `__planc_unref` executed
   `lock incq` on adjacent offsets (`bss_base + 0` / `bss_base + 8`) on every
   allocation and free. Gating both counters on `--check-leaks` removed the
   shared cache-line contention completely.
2. **Linear `O(N)` `Codegen.lookup` and `ClassDecl` / `global` lookups:** large
   methods such as `PuzzleRA.emit_machine_code` (1,852 slots) and
   `Codegen.gen_statement_inner` (628 slots) spent most of `prepare_function` and
   body emission scanning `locals`. Adding a lazy `O(1)` `local_idx` +
   `local_prev` shadow stack (allocated once `locals.length >= 16`), incremental
   `StrIndexMap` indexes on `ClassDecl` (`>= 8` entries) and `global_idx`, plus
   immortalizing read-only `Program` metadata before spawning workers cut
   single-threaded `emit_machine_code` from 6.58 s to ~1.4 s.
3. **LPT scheduling:** sorting worker queues by recursive statement count
   descending (`lpt_count_stmt`) launches the largest functions at `t = 0` on
   separate cores instead of leaving them at the tail.

### Native self-compile (`-O2`, Docker 12 CPUs)

| Mode | Before | After | Speedup |
|---|---:|---:|---:|
| `-O0 --threads=1` | 8,775 ms | **7,458 ms** | 1.18× |
| `-O2 --threads=1` | 10,335 ms | **10,018 ms** | 1.03× |
| `-O2 --threads=2` | 9,791 ms | **4,466 ms** | 2.19× |
| `-O2 --threads=4` | 9,847 ms | **3,372 ms** | 2.92× |
| `-O2 --threads=8` | 10,458 ms | **2,732 ms** | **3.83×** |

### Stage 0 (`valac`/GLib, Windows) vs native `planc` (Docker, Linux) at `-O2`

| Phase | Stage 0 `1T` | Stage 0 `4T` | Native `1T` | Native `4T` | Native `8T` |
|---|---:|---:|---:|---:|---:|
| `preproc` | **28 ms** | **18 ms** | 189 ms | 56 ms | 65 ms |
| `parse + mono` | 10,708 ms | 10,052 ms | **882 ms** | **534 ms** | **520 ms** |
| `opt (-O2)` | 259 ms | 131 ms | 318 ms | 125 ms | 112 ms |
| `codegen` | 11,539 ms | 7,862 ms | 8,533 ms | **2,476 ms** | **1,930 ms** |
| `elf + write` | **52 ms** | **68 ms** | 96 ms | 181 ms | 105 ms |
| **TOTAL** | **22,586 ms** | **18,131 ms** | **10,018 ms** | **3,372 ms** | **2,732 ms** |

At `-O2`, native `planc` compiles itself **5.38× faster** than Stage 0 on 4
threads (3.37 s vs 18.13 s) and **6.64× faster** on 8 threads (2.73 s vs
18.13 s), with `parse + mono` ~19× faster than GLib/Vala. At 8 threads,
`cg.workers` takes 1,859 ms — 1,851 ms of which is `PuzzleRA.emit_machine_code`
alone.
