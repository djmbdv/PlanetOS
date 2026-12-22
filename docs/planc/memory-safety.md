# Memory Safety in `planc`: Runtime, Ownership, and Extensions

Status: **implemented (2026-12-12).** This document describes the memory-safety
layer of the `planc` dialect and the restrictions it imposes compared to
standard Vala.

The goal is for `planc` to be a *safer dialect* of Vala: when a construct cannot
be verified, it is rejected (or lowered to a safe form) even if that means
omitting it. The full catalog of what the dialect accepts and rejects is in
[dialect.md](dialect.md).

---

## 1. Object Model and Runtime ABI

Every heap block carries a 16-byte header ahead of its payload data:

| Offset | Field | Contents |
|--------|-------|----------|
| `+0` | `refcount` | `u32`; `0` = freed block, `0xDEADDEAD` = poisoned, `0xFFFFFFFE` = *dying* |
| `+4` | `kind` | `0` byte array, `1` reference array, `2` class instance, `3` `[Compact]` |
| `+5` | `class` | size class `0..7` (32…4096 bytes) or `255` for large blocks |
| `+6` | `magic` | `0x504C` (`"PL"`) |
| `+8` | `len` / `vtable` / next | length for arrays, vtable pointer for classes, free-list link once freed |
| `+12` | `pages` | large blocks only: reserved pages, allowing reuse |

Blocks up to 4096 bytes are recycled through eight per-size-class *free lists*.
Larger blocks are chained on a LIFO list whose page count is stored at `+12`; a
large allocation reuses the first block with at least the required pages
(search capped at 64 entries). Without this recycling, every array larger than
4 KiB leaked its pages permanently.

When out of memory, the runtime aborts with `planc: panic: out of memory`, a
distinct diagnostic from double `free` or corrupted block.

Payload data begins at `+16`, so `planc`'s `sizeof` is an 8-byte slot per
scalar (not the C size).

`__planc_unref` checks, in order: ignore `null`, `[Compact]`, and
`refcount == 0`; **panic** on `0xDEADDEAD` (*double free*) or invalid `magic`
(corrupted block); `lock dec`; and, on reaching zero, free directly (kind `0`),
run the destructor (kind `2`), or poison + `unref` elements + free (kind `1`).

## 2. Memory Error Detection: `--debug-memory`

`planc --debug-memory` changes three things in the generated binary:

1. The allocator **never recycles** freed blocks (no *free lists*), so a reused
   block cannot hide a *use after free*.
2. Freed arrays are filled with `0xDD` (`rep stosb`), so reading after `free`
   returns recognizable garbage instead of valid data.
3. `__planc_check_ref` is inserted on every dereference of a reference type
   (field reads and writes, via `emit_null_check_if_nullable` and
   `gen_lvalue_addr`). The check accepts `null`, headers with valid `magic`, and
   static `.rodata` objects (zeroed header), and otherwise triggers
   `use after free`.

### *Dying* State

Before executing a class destructor, `0xFFFFFFFE` is written to `refcount`. Any
`__planc_ref` on an object in that state would resurrect an object about to be
freed as soon as the destructor returns, so it is rejected in **all** builds (the
panic reuses the generic memory diagnostic). `__planc_unref` on a *dying* object
is accepted and ignored: that is the normal case for a reference released during
destruction.

## 3. Strict Ownership: `--strict-ownership` (enabled by default)

**Enabled by default** (`strict_ownership = true`; pass `--no-strict-ownership`
to disable it for legacy builds). `--enforce-visibility` is also enabled by
default (`--no-enforce-visibility` to disable).

### 3.1 `unowned` and *Borrows*

* `unowned T x = <variable>` records a *borrow* from the owner: if the owner is
  reassigned or leaves scope, the borrow is marked dead (`local_borrow_dead`)
  and subsequent use is diagnosed.
* `unowned T x = <temporary>` (result of an owned-returning call, `new`,
  literal, `+` concatenation, interpolation, …) is **rejected**: the runtime
  frees that value at the end of the statement, so the borrow would dangle
  immediately. With `--no-strict-ownership`, the declaration is promoted to an
  owned local (previous safe behavior).
* Reassigning an `unowned` local to a temporary is rejected for the same reason.
* `unowned T x = <member/index access>` (`a.field`, `a[i].field`, `*p`) inherits
  temporary status recursively from its receiver (`is_borrowing_temporary`): if
  the receiver is a temporary (`make ().field`) it is rejected as a temporary;
  if the receiver is a variable, field, or parameter (e.g. `program.classes[ci]`
  or `cd.ctor`) the borrow is valid.
* Reassigning a borrow (`u = other`) **does not free** the previous target and
  does not take ownership of the new one: a borrow owns nothing. If the new
  value is a temporary, it retains its reference to avoid leaving a dangling
  pointer (leaks instead of corrupting), and strict mode rejects it anyway.
* An `unowned` local neither takes a reference on declaration nor releases it on
  scope exit: it can never cause a *double free*, only (if misused) a dangling
  value, which is exactly what the rules above catch.

### 3.2 Escapes

`check_borrow_escape` forbids a borrowed value (`&local`, `ref`/`out` parameter,
`unowned`, or `weak`) from escaping through:

* a strong field (`this.field = ...`) — assigning it to a `weak` field (e.g.
  `node.parent = this` in `GLib.Node<T>`) **is** allowed for borrowed/`unowned`
  values;
* a global variable;
* assignment through a `ref`/`out` parameter;
* the function's return value if it returns an `unowned` type (`return_unowned`)
  and the value is `weak` or an `unowned` borrowed from a local variable
  (`local_borrow_src >= 0`). In normal owned-returning functions
  (`!return_unowned`), `ReturnStatement` automatically retains the result via
  `__planc_ref`.

### 3.3 `ref`/`out` on Reference Types

Passing a borrowed value (`unowned`, `weak`, a `local_unmanaged` that is not a
forwarded `local_by_ref`, or a field whose owner is borrowed) as a `ref`/`out`
argument is rejected when the target parameter is **owned** (`!p.is_unowned`):
the callee would write an owned reference into a slot this scope does not own,
causing leaks or *double free*. Forwarding a `ref`/`out` parameter to another
`ref`/`out`, or passing a borrow to an `out unowned` / `ref unowned` parameter,
is allowed.

## 4. Static Bounds, `--strict-bounds`, and Lightweight `!` Errors

In addition to the runtime check enabled by default
(`planc: panic: index out of bounds`), `check_static_bounds_func` runs a
per-function static range analysis (`SBBound`) whenever `--no-bounds-check` is
not set:

* **Static rejection of guaranteed errors**: catches constant negative indices,
  accesses where `index >= len` against known sizes or `requires`, and
  off-by-one loops (`i <= arr.length`) at compile time.
* **`--strict-bounds`**: requires every indexed access to be proven within
  `[0, arr.length)` from `if` guards, `&&`/`||`, `requires (...)`, or canonical
  `for` headers, **unless** the access lives inside a `try` block or a
  lightweight-error (`!`) function.
* **Lightweight bounds errors (`!`)**: inside functions marked with `!`
  (`emit_bounds_branch_at`), a runtime bounds violation does not abort the
  process; it sets the light error code to `1` and jumps to the error exit
  (running `errdefer` and `defer`).

## 5. `[AsmBody]`: Inline Asm Only in Trusted Code

`[AsmBody(@"...")]` is accepted only in files under `stdlib/`, `kernel/`,
`planetrt/`, and precompiled `.hlib` headers. `--allow-asm-anywhere` disables
this restriction and exists solely for the compiler's own tests
(`*.allow_asm` marker).

Routines needing instructions that `planc`'s assembler does not encode are
written using `.byte` inside `stdlib/`, never in user code.

## 6. Safe GLib Extensions

### 6.1 `stdlib/glib/arena.plan`

`ArenaHandle` is an opaque handle `{ offset, len, generation }`. The API is
total: no operation can read out of bounds or silently reuse freed memory.

* `alloc (n)` returns `ArenaHandle?`; negative, zero, or oversized `n` returns
  `null` (never a panic or overflow).
* Every `free ()` increments the region's *generation*; a handle with a stale
  generation (`rejected = true`) cannot be read or written.
* Accessors (`get_u64`, `set_u64`, `slice`) validate `offset + len` against the
  region size and generation before touching memory.

### 6.2 `stdlib/glib/simd.plan`

`popcount`, `sum_u8`, and `avg_u8` are the only entry points into SIMD; the
kernels (private `[AsmBody]`) live in stdlib. The array ABI in asm is `rdi` =
pointer to header, payload at `+16`. Functions validate negative lengths and
empty arrays before invoking the kernel.

`stdlib/planet_math_kernels.plan` follows the same pattern for
SSE4.1/AVX2/FMA3: kernels are free functions in the `Planet` namespace and
`mathlib` simply forwards to them.

## 7. Verified Self-Hosting

`planc.elf` compiles and runs inside PlanetOS with the hardened runtime:
`planc.elf --target=planetos utf8.vala -o t1.elf` + `t1.elf` produces
`chars=5 valid=1` / `cp0=0xF1 cp1=0x20AC cp2=0x1F680`, and similarly for
`class_basic.vala` (`ops=24`).

That case uncovered the bug that the `0xDEADDEAD`/`magic` check turned into a
panic: reassigning an `unowned` local freed the borrowed target (the slot behaved
as owned in the assignment path) and dropped the owner's `refcount` to zero. Now
a borrowed slot neither releases nor takes ownership on assignment, so the
self-hosted compiler works again and the pattern can no longer corrupt memory.

## 8. Tests

Recorded host run (`planc/tests/run.sh`, `--target=windows`): **361 cases, 361
passing, 0 failing**.

| Section of `planc/tests/run.sh` | What it covers |
|---|---|
| `ownership/` | confined asm, escapes of `&local`, `ref`/`out`, and `unowned`, borrow from temporary, rebind to temporary, stale borrow, valid case |
| `valid/unowned_*` | rebinding `unowned` without freeing the target (release) and borrowing a field from a temporary |
| `debugmem/` | `--debug-memory`: valid program, UAF read, UAF write, double `free`, `ref` to *dying* object |
| `safe_ext/` | `ArenaHandle` (alloc/use/free) and SIMD kernels |
| `visibility/` | `--strict-visibility` / `--enforce-visibility` |
| `bounds/` | bounds panics, negative sizes, and `n*stride` overflow |
