# The Plan Language (`.plan` / `.vala`)

**Plan** is the primary language and core goal of PlanetOS — evolved from Vala to demonstrate what a self-hosted, memory-safe, systems-oriented language can achieve without C, `libc`, or external assemblers/linkers. It is compiled directly by the self-hosted `planc` compiler (`planc/src/*.plan`) to native x86-64 machine code (standalone Linux ELF64 via `--target=linux`, PlanetOS ELF, Windows PE32+ `.exe`, and freestanding kernels) and a deterministic SPIR-V 1.0 scalar fragment shader subset. Stage-0 bootstrap compatibility with `valac` is preserved solely through `tools/plan2vala` (`.plan` -> `.vala`), Vala-compatible attributes (`[...]`), and the preprocessor symbol `PLANC`.

---

## 1. `.plan` File Extension & Stage-0 Translation (`plan2vala`)

### Source Extensions & Dialect Gating
`.plan` is the canonical extension for Plan source files; `planc` accepts both **`.plan`** and **`.vala`** source files in the same invocation:
```sh
planc --target=windows -O2 app.plan -o app.exe
planc -O2 module.plan helper.vala -o app
```
> **Note (dialect gating):** The file extension is **not** purely cosmetic today. `planc/src/main.plan` sets `Parser.is_plan = true` for `.plan` and `.hlib` files and `false` for `.vala`. Features marked **`.plan` Only** below (ASI / optional semicolons, extended `const`, `variant`, `comptime`, `readonly`, `span`, `new T[n] (val)`, `new T[] {}`) are only enabled when `is_plan` is true. Renaming a file between `.vala` and `.plan` can therefore change which syntax is accepted or how newlines are parsed.

### Stage-0 Translator (`tools/plan2vala`)
`plan2vala` translates Plan-specific syntax (`loop`, `loop (n)`, `inverse_foreach`, `swap`, `view<T>`, `[Packed]`, `hstring`, etc.) into standard Vala backed by `tools/plan2vala/plan_stage0_rt.vala`, allowing Stage-0 bootstrap builds with `valac` (used by `planc/build.sh` and verified by `planc/bootstrap.sh` with a SHA-256 fixed point between `planc2` and `planc3`):
```sh
plan2vala app.plan -o app.stage0.vala
```

### Automatic `PLANC` Preprocessor Symbol
`planc` automatically defines `PLANC` in its preprocessor. Shared code that must compile cleanly under both `valac` (stage 0) and `planc` can guard Plan-specific blocks or attributes with `#if PLANC`:
```vala
#if PLANC
[NoAlloc]
[AlwaysInline]
#endif
int fast_add (int a, int b) {
    return a + b;
}
```
> **Tip:** `valac` ignores unknown attributes, though it emits an `Attribute '...' never used` warning unless guarded with `#if PLANC` when compiling shared stage-0 sources.

### Stage-0 Compatibility Helpers (`planc/stage0/plan_compat.vala`)
[plan_compat.vala](../planc/stage0/plan_compat.vala) provides `Planc.PlanMath` fallback helpers (`wrapping_add_u32`, `wrapping_sub_u32`, `wrapping_mul_u32`, `wrapping_add_i64`, `wrapping_sub_i64`, `wrapping_mul_i64`) so stage-0 builds with `valac` match modular arithmetic semantics.

---

## 2. Static Safety Features

### `[NoAlloc]` — Transitive Heap-Allocation Verification
Functions or methods marked `[NoAlloc]` are statically verified across the call graph to perform **zero heap allocations** (no `new` class/array allocations, array literals, `SliceExpr`, dynamic `TemplateExpr`, or `string` concatenation). Integer `+` is distinguished from `string` concatenation.
```vala
[NoAlloc]
int sum_pair (int a, int b) {
    return a + b; // OK
}

[NoAlloc]
int bad_fn () {
    int[] tmp = new int[4]; // Semantic error: [NoAlloc] function 'bad_fn' allocates on the heap
    return tmp.length;
}
```
If a `[NoAlloc]` function calls any helper that allocates on the heap, `planc` rejects it at compile time. Note that the BFS scan only inspects reachable functions that have bodies in the current compilation unit; bodyless `extern` / `.hlib` declarations are not verified inside the consumer.

### Exhaustive `enum` `switch` Checking
When a `switch` statement inspects an `enum` without a `default:` branch, `planc` verifies that every enum member is handled and emits a compiler warning for any missing member:
```vala
enum Mode { FAST, SAFE }

int check (Mode m) {
    switch (m) {
        case Mode.FAST: return 1;
        // Warning: non-exhaustive switch on enum 'Mode', missing 'SAFE'
    }
    return 0;
}
```

### Pattern Matching `is` with Variable Binding
`is` supports an optional binding identifier that introduces a non-null, narrowed `unowned` variable scoped to the `then` branch—eliminating redundant runtime casts and atomic refcount operations:
```vala
int read_legs (in Animal a) {
    if (a is Dog d) {
        // `d` is typed as non-null `Dog` here
        return d.legs + d.bark;
    }
    return a.legs;
}
```

### Per-Function Overflow Control (`[CheckedOverflow]` / `[Wrap]`)
Override the global `--check-overflow` flag on a per-function basis:
- **`[CheckedOverflow]`**: enables signed integer overflow checks (`JO` -> panic) for the annotated function.
- **`[Wrap]`**: disables overflow checks for intentional modular / wrap-around arithmetic (hashes, bitmasks, translated C code) and keeps the `-O2` register-allocating backend (`PuzzleRA`) active even when `--check-overflow` is enabled globally.

```vala
[Wrap]
uint32 hash_step (uint32 x) {
    return x * 2654435761u + 1u;
}
```

### Default Visibility & Strict Ownership Enforcement
`planc` enables both `--enforce-visibility` and `--strict-ownership` by default (opt-out flags: `--no-enforce-visibility`, `--no-strict-ownership`, plus `--strict-visibility` for warnings):
- **Visibility (`private` / `protected` / `internal` / `public`)**: enforced across fields, methods, constructors, lambdas (`access_class`), and AST-inlined bodies.
- **Strict ownership**: rejects `unowned` locals initialized from or rebound to temporaries, `&local`/`weak` escapes, and passing borrowed slots to owned `ref`/`out` parameters, while permitting `weak` field assignments, `out unowned`/`ref unowned` forwarding, `ref`/`out` forwarding, and return retention in owned-returning functions.

### Static Bounds Checking, `--strict-bounds`, and Light `!` Bounds Errors
When bounds checking is enabled, `planc` runs an intraprocedural interval/relational check (`check_static_bounds_func`) over array lengths, `if` guards, `&&`/`||` conditions, `requires (...)` contracts, and canonical `for` loops:
- Constant negative indices, provably out-of-bounds constants, and off-by-one `i <= arr.length` conditions are rejected at compile time.
- **`--strict-bounds`**: requires every indexed array access outside `try` blocks and `!` error functions to be statically proven within `[0, arr.length)`.
- **Lightweight `!` bounds errors**: inside functions marked with `!`, runtime bounds failures set light error code `1` (`err_prop_slot = 1`) and jump to the error cleanup path (`errdefer`/`defer`) instead of panicking.

---

## 3. Contracts & Zero-Copy Performance Features

### `requires` / `ensures` Contracts Integrated with BCE
`planc` parses `requires (<expr>)` and `ensures (<expr>)` clauses on functions and methods:
```vala
int read_at (int[] arr, int idx)
    requires (idx >= 0 && idx < arr.length)
{
    return arr[idx]; // Bounds check eliminated inside the body
}
```
- **Entry validation**: when bounds checking is enabled, `requires` preconditions are checked once on function entry (in both `-O0` `codegen.plan` and `-O2` `puzzle_ra.plan`).
- **Bounds-Check Elimination (BCE)**: proven invariants of the form `idx >= 0 && idx < arr.length` (when neither `idx` nor `arr` is mutated in the body) are fed into the BCE tables of both `codegen.plan` and `puzzle_ra.plan` (`-O2`), removing redundant per-access bounds checks inside the function. Shared element-layout and side-effect rules live in `elem_layout.plan` and `effects.plan`.

### `in` Read-Only Borrowing Parameters
Parameters marked `in` borrow their argument as read-only (`is_unowned = true`) without transferring ownership or incrementing/decrementing reference counts:
```vala
int measure (in Animal a) {
    return a.legs;
}
```

### `[AlwaysInline]` & `[Arena]`
- **`[AlwaysInline]`**: raises the multi-statement inlining limit in `opt.plan` from 8 to 32 statements for performance-critical helpers.
- **`[Arena]`**: uses a linear bump-pointer arena allocator for bounded temporary allocations within the function, freed together on exit without per-object atomic refcounting.

---

## 4. Modern Plan Dialect Features

### Optional Semicolons
Statement semicolons (`;`) are optional at end-of-line or before `}`/`EOF` (semicolons remain required inside `for (init; cond; step)` headers):
```plan
int acc = 0
loop (4) {
    acc += 10
}
```

### `loop` and `loop (n)`
- **`loop { ... }`**: infinite loop (contextual keyword — variables/fields named `loop` remain valid).
- **`loop (n) { ... }`**: executes the body `n` times without boilerplate index variables:
```plan
int i = 0
loop {
    i++
    if (i == 3) break
}
loop (4) {
    acc += 10
}
```

### `inverse_foreach`
Iterates in reverse order over arrays, slices, `GenericArray`, and `ArrayList`:
```plan
int[] arr = { 1, 2, 3, 4 }
inverse_foreach (var v in arr) {
    // visits 4, 3, 2, 1
}
```

### `swap (a, b)`
Exchanges two lvalues of the same type without spelling out a temporary. Both operands may be a variable, a field, an array element or a dereference:
```plan
int a = 3
int b = 7
swap (a, b)                       // a == 7, b == 3

int[] arr = { 1, 2, 3, 4, 5 }
int lo = 0
int hi = arr.length - 1
while (lo < hi) {
    swap (arr[lo], arr[hi])
    lo++
    hi--
}
```
- **Identical types only.** `swap` rejects mixed integer widths (`int` vs `int64`) and unrelated classes, so neither side can be silently truncated or retyped.
- **It costs what the hand-written idiom costs.** The default lowering is `{ var t = a; a = b; b = t; }`, one temporary, so the optimizer sees exactly the code it saw before the statement existed.
- **Operands that share a variable switch to two temporaries.** In `swap (i, arr[i])` both values are read before either store, so the element is indexed with the old `i`. Operands with side effects (calls, `i++`) still run exactly once and in source order.
- **Address parts are frozen when they would be re-evaluated after a store:** `swap (p, p.next)` stores through the old `p`, and `swap (arr[0], arr[arr[0]])` uses the old `arr[0]`. Indices that only read variables and literals (`j + 1`) stay inline.
- **Overlapping operands** such as `swap (p.next, p.next.next)` do not get simultaneous-update semantics; use a temporary in that case.
- It is a contextual statement keyword: only an identifier `swap` that starts a statement and is followed by `(` is special. `swap` may still name a variable or field elsewhere, but a method or delegate with that name cannot be called bare (without a receiver) in statement position.

`planc` lowers each swap to a block of declarations and assignments, so every backend and optimization pass already handles it. The stage-0 translator (`plan2vala`) lowers it to the same single-temporary shape and accepts optional semicolons, but does not freeze address parts; code shared with stage 0 should therefore avoid overlapping swap operands and side-effectful address expressions.

### Tuples & Destructuring
Functions can return tuples `(T1, T2, ...)` and callers can unpack them with `var (a, b) = ...`. Use `_` as a blank identifier (Go-style) to discard unwanted tuple fields or expression results (`_ = expr` / `var _ = expr`). Local variables whose name starts with `_` are also exempt from unused-variable warnings and `--strict-unused`:
```plan
(int, string) pair_fn (int x) {
    return (x * 2, "ok")
}
var (dv, ds) = pair_fn (21)
var (_, only_str) = pair_fn (21)
_ = pair_fn (21)
int _unused_ok = 0
```

### `view<T>` & Zero-Copy Slices
- **`arr[start:end]`**: zero-copy array slice expression.
- **`view<T>`** (`GLib.View<T>`): generic zero-copy array view supporting `vw[i]` indexing and `.slice (start, end)`:
```plan
view<int> vw = new view<int> (arr, 1, 3)
int sum = vw[0] + vw[1] + vw[2]
```

### `defer` and `errdefer`
- **`defer <stmt>`**: executes in LIFO order when leaving the enclosing block or returning.
- **`errdefer <stmt>`**: allowed only inside throwing (`!`) functions; runs in LIFO order only when exiting via an error (`throws` / propagated error):
```plan
int fail_fn! (int fail) {
    int state = 0
    defer state += 1
    errdefer state += 10
    if (fail != 0) throws -42
    return 77
}
```

### Lightweight `!` Errors
Functions marked with `!` return an `int` error code in `rdx` with zero heap allocation, using `throws <code>` and `try { ... } catch (int e) { ... }` (or bare `catch { ... }`):
```plan
int err = 0
try {
    int ok = fail_fn! (1)
} catch (int e) {
    err = e // -42
}
```

### `[Packed]` Struct Layout
`[Packed]` lays out POD struct fields with natural byte packing (`uint8` = 1, `uint16` = 2, `uint32`/`float` = 4, `int`/`uint64` = 8) without 8-byte slot padding, reflected in `packed_size(...)`, struct literals, reads, and writes, while `sizeof(...)` reports the 8-byte-aligned storage size (`align8 (packed_size)`):
```plan
[Packed]
struct PackedHdr {
    public uint8 magic
    public uint16 kind
    public uint32 size
} // packed_size (PackedHdr) == 7, sizeof (PackedHdr) == 8
```

### Portable SIMD Vectors (`Simd`)
`GLib`/`Simd` provides 4-lane portable vectors `Simd.u32x4`, `Simd.i32x4`, and `Simd.f32x4` with `splat`, `make`, `add`, `sub`, `mul`, `bit_and`/`bit_or`/`bit_xor`, and `dot`:
```plan
using Simd
var va = u32x4.splat (10u)
var vb = u32x4.make (1u, 2u, 3u, 4u)
var vc = va.add (vb)
var fa = f32x4 () { x = 1.0f, y = 2.0f, z = 3.0f, w = 4.0f }
float dp = fa.dot (fa) // 30.0f
```

### Scoped Zero-Copy Memory Views (`@(Type name = src[, offset])`)
`planc` supports zero-copy scoped memory reinterpretation for POD buffers and structs using `@(...)`:
```plan
uint8[] buf = new uint8[16]
@(int32[] ints = buf) {
    ints[0] = 42
    ints[1] = -7
}
@(PackedHdr hdr = buf, 4) {
    hdr.size = 128u
}
```
- **Zero-copy semantics:** For `T[]` targets, `name` aliases the underlying buffer at `offset` bytes with `name.length == (src_bytes - offset) / stride (T)` (runtime bounds-checked). For POD `struct` targets, `name` is a by-reference alias (`local_by_ref`) at `src_ptr + offset` (bounds-checked for `offset + stride (Struct) <= src_bytes`).
  > **Known caveat (`[Packed]`):** `view_elem_stride_bytes` in `planc/src/codegen.plan` currently delegates to `elem_stride_bytes`, which returns `storage_bytes` (`sizeof`, 8-byte aligned) rather than `packed_bytes` (`packed_size`) for `[Packed]` structs. For a 7-byte `[Packed]` header, `@(PackedHdr h = buf)` checks `avail_bytes >= 8` and `@(PackedHdr[] arr = buf)` strides by 8 bytes.
- **Compile-time safety:** Source and target must be POD (no reference types, `string`, structs containing strings/classes, or 2D arrays). Views cannot escape their `@(...)` scope (e.g. via `return` or outer assignment), and the source variable is pinned against reassignment while a view is active.
- **`plan2vala` lowering:** [tools/plan2vala/translator.vala](../tools/plan2vala/translator.vala) lowers `@(Type name = src[, off])` to `unowned` slices (for `T[]`) or `Type*` pointers with `.` -> `->` rewriting (for POD `struct`) for `valac`.

### Extended `const` Support (`.plan` Only)
When compiling `.plan` (or `.hlib`) sources (`Parser.is_plan = true`), `planc` extends `const` beyond `.vala` scalars while preserving full `.vala` compatibility:
- **`.rodata` `const` arrays & structs (namespace, `class`, `struct` scope):**
  ```plan
  struct Pair { public int a; public int b; }

  const int[] TABLE = { 10, 20, 30, 40 }
  const uint8[] BYTES = { 1, 2, 3 }
  const string[] NAMES = { "uno", "dos" }
  const Pair ORIGIN = Pair () { a = 7, b = 9 }
  ```
  `codegen.plan` materializes `const` arrays (with the 16-byte ABI header and immortal `refcount = 0`, using packed element widths for `uint8`/`int8`/`uint16`/`int16`/`uint32`/`int32`) and `const` structs directly in `.rodata` (loaded via `lea rax, [rip + disp32]`) with zero heap allocation and zero runtime initialization.
- **Local `const` & `const var` (function scope):**
  ```plan
  const int limit = compute_limit ()
  const var label = "ok"
  ```
  Local `const` declarations require an initializer and are tracked via `local_is_const` in `codegen.plan`.
- **Compile-time immutability:** Reassigning a `const` local, taking a mutable address/`ref`/`out` (`gen_lvalue_addr`), or mutating elements/fields of any `const` array or `const` struct (`check_target_not_const`) is rejected as a semantic error.
- **`plan2vala` lowering:** Top-level/member `const` arrays/structs/scalars are preserved as `const` for `valac`, while local `const` and `const var` strip the `const` keyword in stage-0 output.

### Optional Semicolons & ASI Rules (`.plan` Only)
In `.plan` files, trailing `;` may be omitted at the end of a line (`expect_semi`), with newline-aware Automatic Semicolon Insertion (ASI) rules in `parser.plan` (and aligned in `plan2vala`):
- `return` and `yield` followed by a newline terminate as void `return;` / `yield;` instead of consuming the next line as an expression.
- Outside parentheses/brackets (`paren_depth == 0`), a newline before `(`, `[`, `++`, `--`, `+`, `-`, or `*` does not merge the next line into the previous expression; fluent `.member` and `?.member` chaining continues across newlines.

### Array Fill & Empty Literal Syntax (`.plan` Only / `.fill`)
- **Fill-initialized allocation (`new T[n] (val)`):** Allocates an array of length `n` and initializes every element to `val` (supports packed integer widths and refcounted types):
  ```plan
  var dist = new uchar[32] (5)
  var grid = new int[256] (-1)
  ```
- **In-place `.fill (val[, start, end])`:** Fills the entire array (`arr.fill (val)`) or the half-open slice `[start, end)` (`arr.fill (val, start, end)`) with bounds checking (`0 <= start <= end <= arr.length`) and `const` protection.
- **Empty array literal (`new T[] {}`):** In `.plan` mode, `new T[] {}` is accepted as shorthand for `new T[0]`.

---

## 5. Hashed Strings (`hstring`)

`hstring` (and nullable `hstring?`) is a first-class immutable string type in Plan designed for **O(1) inequality checks** and **O(1) hash-table lookups** on x86-64 with **SSE4.2** + **SSE2**, without penalizing plain `string` allocations.

> **Hardware requirement (current limitation):** `emit_crc32c_edx_rsi_rcx` in `planc/src/emitter.plan` currently emits hardware SSE4.2 `crc32q`/`crc32b` instructions unconditionally, with **no** runtime `cpuid` dispatch or software fallback. Pre-SSE4.2 x86-64 CPUs (e.g. plain QEMU `qemu64` without `+sse4.2`) will trap with `SIGILL` on runtime `hstring` hashing or concatenation.

### Memory Layout (16-Byte Header)
`hstring` shares the same 16-byte header size and ARC/allocator metadata as `string`, splitting the 8-byte metadata slot at `+8` into two 32-bit fields:

| Offset | Size | Field | Notes |
|---|---|---|---|
| `+0` | 4B | `refcount` | `0` for static `.rodata` literals, `>= 1` on heap |
| `+4` | 4B | `alloc_meta` | ARC/GC `elem_ref \| size_class \| magic` |
| `+8` | 4B | `len` (`uint32`) | UTF-8 byte count (zero-extended on `.length`) |
| `+12` | 4B | `hash` (`uint32`) | Castagnoli CRC32C (`0x82F63B78`, init `0`) |
| `+16` | N+1 | `data` | UTF-8 bytes + trailing `0x00` |

### Compile-Time Literal Hashing & O(1) Comparison
- **Literal assignment (`hstring h = "example"`):** `planc` precomputes CRC32C at compile time and emits the `hstring` in `.rodata` (`emitter.add_hstring`), incurring **zero runtime hashing cost**.
- **Literal comparison (`h == "string"` / `switch (h)`):** `planc` packs `(len | hash << 32)` into a 64-bit immediate and performs a single 64-bit `cmp` against `[h + 8]` (`emit_hstr_tag_check`), rejecting mismatches in **O(1)** before verifying bytes with SSE2 (`16B/iter`) + qword (`8B/iter`).
- **`.hash` & `.length`:** `h.hash` reads `[h + 12]` in 1 instruction; `h.length` reads `[h + 8]` (32-bit zero-extended).

### `string` Interop, Concatenation & `HashTable<hstring, V>`
- **Implicit conversion & casts:** `hstring` converts seamlessly to/from `string` in assignments, returns, function arguments, `(hstring) s`, `(string) h`, and `h == s` comparisons (`__planc_hstr_from_str`, `__planc_str_from_hstr`, `__planc_hstr_eq_str`).
- **Concatenation (`h1 + h2`, `h + "lit"`):** `__planc_hstr_concat` copies both operands, seeds `edx` with `h1.hash`, and extends the CRC32C over `h2`'s bytes via hardware `crc32q`/`crc32b` without re-reading `h1`.
- **Hash tables (`stdlib/glib/hashtable.plan`):** Use `new HashTable<hstring, V> (hstr_hash, hstr_equal)` for O(1) `hstr_hash` (`(uint) s.hash`) and 64-bit tag fast-path equality.
- **`plan2vala` Stage-0 support:** `tools/plan2vala` lowers `hstring` / `hstring?` / `hstring[]` to `string` / `string?` / `string[]` and `h.hash` to `GLib.str_hash (h)` for `valac` compatibility.

```plan
hstring tag = "background-color"
if (tag == "background-color") { ... }   // O(1) 64-bit (len+hash) tag check
hstring hover = tag + "-hover"           // extends CRC32C over "-hover"
uint32 h = hover.hash                    // 1-instruction read at [hover + 12]
string plain = (string) hover            // converts back to 64-bit-len string

var attrs = new HashTable<hstring, string> (hstr_hash, hstr_equal)
attrs.insert ("href", "https://planetos.dev")
```

---

## 6. `c2plan` Integration (C -> Plan)

The `tools/c2plan` C-to-Plan translator emits Plan code by default (`.plan` output, `[Wrap]` on translated functions, `loop`/`loop (n)`/`inverse_foreach` optimizations, and optional semicolons), and supports `--vala` for legacy `.vala` compatibility output:
```sh
c2plan input.c -o output.plan
planc --target=windows -O2 output.plan -o output.exe
```

---

## 7. New Safety, Layout & Type-System Features

- **`[Pure]` (transitive purity check):** Lazy BFS verification mirroring `[NoAlloc]`. Rejects I/O (`print`, `exit`, `lock`), writes to globals/non-locals, mutating fields/elements of parameters (including rebound locals), raw pointers (`&`, `*`), `ref`/`out`, lambdas, `yield`, bodyless/extern declarations (conservatively marked impure), `[AsmBody]`, `async`, and transitive calls to impure functions.
- **Explicit struct layout (`[Size (N)]`, `[Offset (M)]`, `offsetof (T, field)`):** Extends `[Packed]` for POD non-union structs with compile-time overlap and size checks (`check_struct_layouts`). `N` and `M` accept constant integer expressions.
- **`bitset<Enum>`:** Zero-allocation 64-bit bitset over defined enums with `<= 64` members. Construct with `bitset<Perm> (Perm.READ, Perm.WRITE)` or `bitset<Perm> ()`, test with `Perm.READ in p`, and compose with bitwise `|`, `&`, `^`, `~`.
- **`concurrent_foreach (var x in arr)`:** Companion to `inverse_foreach` declaring **order independence** (it does **not** spawn threads automatically); rejects `iterator ()` and checks loop-body independence via `pure_scan_stmt` (including slice collections).
- **Subrange type aliases (`type Percent = 0..100`):** Zero-ABI-change `ValaType.INT` aliases (`range<lo..hi>`) that reject out-of-range constant initializers and seed `SBBound` intervals for `check_static_bounds_func` and `--strict-bounds`.
- **Literal union type aliases:** `type Bit = 0 | 1` (`lit_int<...>`) and `type Axis = "x" | "y" | "z"` (`lit_str<...>`) validated against constant initializers.
- **`is` → non-null narrowing:** Extends existing `nullable_narrowing` so `if (a is T)` automatically narrows `a` to non-nullable in the `then` branch.
- **`variant` (discriminated unions):** `variant Result { Ok (int value); Err (int code); Empty }` desugars into `enum ResultTag` (inheriting exhaustive `switch` checking) and `struct Result` with static factory constructors (`Result.Ok (42)`).
- **`[Comptime]` type-selection functions:** Bounded compile-time functions (`[Comptime] type word (int bits) { if (bits <= 32) return uint32; return uint64; }`) evaluated deterministically in `parser.plan` via `comptime (word (32))` in `type` aliases and `struct` field declarations.

---

## 8. Concurrency & Runtime Primitives

While `concurrent_foreach` is only an order-independence assertion, PlanetOS and `stdlib/glib` do provide real concurrency primitives:
- **Threads & synchronization (`stdlib/glib/thread.plan`):** `Thread`, `Mutex`, `Cond`, and `ThreadPool`, backed by kernel SMP/scheduling (`kernel/smp.plan`, `kernel/sched.plan`) or host threads.
- **Atomics & lock-free queues:** `AtomicInt` and `AtomicPointer` (`stdlib/glib/atomic.plan`), `AsyncQueue<G>` (`stdlib/glib/queue.plan`), and `ThreadedSocketService` (`stdlib/gio/net.plan`).
- **Known scaling bottleneck:** The runtime allocator still uses a single global spinlock (no per-thread TLS arena yet). See [slice-57-threading.md](planc/slice-57-threading.md) for measurements on `planc --threads=N` and why parallel codegen currently stays gated on single-threaded targets and generic/tuple programs.

---

## 9. Summary of Targets

| Target Flag | Output Format | Runtime / Imports |
|---|---|---|
| *(default)* | Linux x86-64 ELF64 | Direct Linux syscalls (no libc) |
| `--target=windows` | Windows x86-64 PE32+ `.exe` | `KERNEL32.dll` (`ExitProcess`, `GetStdHandle`, `WriteFile`, `VirtualAlloc`, etc.) |
| `--target=planetos` | PlanetOS x86-64 ELF | PlanetOS syscalls / `.dlib`+`.hlib` imports ([10-dynamic-libraries.md](10-dynamic-libraries.md)) |
| `--target=spirv` | SPIR-V 1.0 shader binary | Deterministic **scalar fragment shader** subset (`planc/src/spirv.plan`, mirrored by `stdlib/spirv_compat.plan`); Vulkan / Venus compatible |

> **Scope note on `--target=spirv`:** The SPIR-V backend currently targets straight-line scalar fragment shaders (`frag_coord_*`, `uniform_*`, scalar arithmetic, and `GLSL.std.450` math builtins). It does **not** yet lower general `Simd.u32x4` / `i32x4` / `f32x4` kernels to SPIR-V.

---

## 10. Current Gaps & Known Limitations

- **Two codegen paths (`codegen.plan` vs `puzzle_ra.plan`):** `-O0`/`-O1` lower directly in `codegen.plan` while `-O2` routes eligible functions through `puzzle_ra.plan` and falls back to `codegen.plan` for unsupported constructs. In `planc/tests/run.sh`, the full `valid/*.vala` sweep currently runs at default `-O0`; only a targeted subset is also executed under `-O1`/`-O2`.
- **Module boundaries for `[Pure]` / `[NoAlloc]`:** `[Pure]` rejects bodyless/extern declarations conservatively; `[NoAlloc]` only scans reachable functions with bodies in the current compilation unit.
- **No native C ABI FFI:** `tools/c2plan` translates C source into `.plan`; `.dlib`/`.hlib` libraries use the PlanetOS `PLAN` format ([10-dynamic-libraries.md](10-dynamic-libraries.md)), not arbitrary external `.so`/`.a` C libraries.
- **Lossy lightweight errors:** `!` error functions carry a single `int` error code in `rdx` with no built-in error message or stack/context payload.
- **No declarative build/package manager:** `planc` takes source files on the command line (assisted by scripts such as `tools/inc_build.sh`).
