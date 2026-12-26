# The `planc` Dialect: Capability Catalog

Reference of what the compiler accepts, what it rejects, and how it behaves at
runtime. Everything marked as supported has a test case in `planc/tests/`; the
test name is shown in parentheses so it can be verified directly.

`planc` compiles a **safe subset with no C interoperability** of Vala 0.56 (and
Plan extensions) to x86-64 (`--target=planetos`, `--target=windows`,
`--target=spirv`). Each semantic decision was measured against `valac` 0.56.19
before implementation, and deliberate divergences are listed in section 6.

---

## 1. Execution Model and ABI

`planc` does not use the C ABI. Its unit of storage is the **8-byte slot**:

| Concept | Rule |
|---|---|
| `int`, `uint`, `int64`, `bool`, `char`, pointers, references | 1 slot (8 B) |
| `float`/`double` | 1 slot, in XMM register |
| `enum` | 1 slot; supports conversion to/from `int` |
| `struct` | `8 * slots` bytes, fields in declaration order (`[Packed]`: POD packed at natural width, storage rounded up to multiples of 8 B) |
| `sizeof (T)` / `sizeof (expr)` | returns the **storage** size in this ABI (`sizeof (int)` = 8, `sizeof (uint8)` = 8; for `[Packed]` it is `align8 (packed_size (T))`) |
| `packed_size (T)` / `packed_size (expr)` | returns the **packed image** size for POD types (`packed_size (uint8)` = 1, `packed_size (PackedHdr)` = 7); compile error on types with references. Note: `sizeof (uint8)` is 8, but a `uint8` field inside `[Packed]` occupies 1 B (`packed_size`) |
| `uint8`/`int8` | *byte-view* arrays: 1 byte per element |
| `uint16`/`int16` | packed arrays: 2 bytes per element |

Because of this, `planc`'s `sizeof` cannot be used to compute C buffer sizes:
for binary data, use `uint8[]` arrays and byte views (section 6).

### Objects and Memory

Every heap block carries a 16 B header: `refcount` (`+0`), `kind` (`+4`), size
class (`+5`), `magic 0x504C` (`+6`), length or vtable (`+8`), and reserved pages
for large blocks (`+12`). Payload data starts at `+16`. Full details, including
`unowned`/`weak` rules, poisoned and *dying* states, `--debug-memory`, and
arenas, are in [memory-safety.md](memory-safety.md).

---

## 2. Lexer and Preprocessor

| Capability | Notes | Test |
|---|---|---|
| Comments `//`, `/* */` | nested comments are not allowed (same as `valac`) | — |
| `#if` / `#elif` / `#else` / `#endif` | line-oriented, string- and comment-aware; defines `PLANC` and `VALA_0_<n>`; `-D NAME` | `preproc` |
| `#error` / `#warning` | respected | `preproc` |
| Escape literals (`\n`, `\xNN`, `\u`, `\U`) | native UTF-8 | `escapes`, `char_escapes`, `utf8` |
| Verbatim strings `"""…"""` | no escapes or dedent | `string_slice_literals` |
| Interpolation `@"$(expr)"` | prints/formats with `print` and concatenation | `template_print`, `template_value` |
| Escaped identifiers `@class` | allow using reserved words as identifiers | `escaped_ident` |
| Unicode identifiers (`café`) | **no**: `valac` does not accept them either | `invalid/keyword_as_name` |

---

## 3. Types and Expressions

| Area | Supported | Test |
|---|---|---|
| Integers `int`, `int8…64`, `uint8…64`, `uintptr` | arithmetic, *divmod*, shifts, bitwise, promotions | `unsigned_ints`, `bitwise`, `divmod`, `uintptr_ptr` |
| Floating point `float`/`double` | intrinsics and comparisons | `float_double`, `math_int_fp_intrinsics` |
| `bool` | `&&`, `\|\|`, `!`, short-circuiting | `bool_type`, `shortcircuit`, `not_operator` |
| `char` / `unichar` | character methods, UTF-8 | `char_methods`, `unichar_and_chunk` |
| `string` | concatenation, content `==`/`!=`, `length`, indexing (read-only), slicing, literals | `string_*` (several) |
| `string?` + narrowing | `!= null` narrows the type | `nullable_narrowing` |
| String index assignment | **no** (immutable) | `invalid/string_index_assign` |
| 1D arrays `T[]` | `new T[n]`, `.length`, bounds-checked indexing, literals | `array_int`, `array_string`, `slice_*` |
| Arrays `uint8[]`/`int8[]`/`uint16[]`/`int16[]` | 1 or 2 B per element, foundation for binary data | `packed_arrays`, `bce_loops`, `byte_arrays_and_stdlib` |
| `in (array)` and `in (string)` | single evaluation, `NaN` never matches | `in_operator` |
| `arr.resize (n)`, `arr.move (src, dst, len)` | sign/overflow guards, *lvalue* receiver, disallowed on `[Compact]` and structs | `array_resize_move` |
| 2D arrays `T[,]` / `new T[r,c]` / `a[i,j]` / `a.length[d]` | **jagged** (`T[][]`): independent rows, per-dimension bounds checks | `multidim_2d` |
| `?.` (*null-conditional*) | unowned receiver, rejects structs and `?.resize` | `null_cond_operator` |
| `?:` and `??` | ternary and null-coalesce | `ternary_coalesce` |
| Casts `(T)`, `as`, `is` | type conversion and runtime type check | `null_and_cast`, `object_root` |
| `sizeof`, `assert`, `exit (n)` | `exit` requires an integer | `sizeof`, `exit_code`, `exit_expr` |
| `print` | **requires** `string` or template | `hello`, `invalid/print_needs_string` |
| `(fmt).printf (args)` | **literal** format (parsed at compile time): `%d %i %u %x %X %c %s %f %g %e %p %%`, flags `-`/`0`, width and `.precision` (integers); modifiers `l/ll/h/hh/z` ignored (all integers are 64-bit); dynamic format, `+`/space/`#`, `%o`, and precision on `%s`/`%f` are **rejected** | `printf_format`, `invalid/printf_dynamic_format`, `invalid/printf_arg_count`, `invalid/printf_arg_type`, `invalid/printf_unsupported_conv` |
| `main` | `int main ()` with no parameters; not `string` | `invalid/main_with_params`, `invalid/string_main` |

---

## 4. Statements and Control Flow

`if`/`else`, `while`, `do … while`, `for (…)`, `foreach` over arrays and over
types with `iterator ()`, `break`, `continue`, `return` inside loops,
`switch` with stacked `case a, b:`, `fallthrough`, `lock (expr) { }`
(non-recursive spinlock), and namespace `using`.

Tests: `if_else`, `while_loop`, `do_while`, `for_break_continue`, `foreach_array`,
`foreach_iterable`, `switch_stmt`, `case_list`, `fallthrough`, `lock_stmt`,
`using_namespace_qualified`.

---

## 5. Objects, Interfaces, and Structs

| Construct | Status | Test |
|---|---|---|
| `class` with fields, methods, constructors, `this`, `new` | supported | `class_basic` |
| Inheritance, `virtual`/`override`, `abstract` | supported; inheriting from `sealed` is an error | `class_inheritance`, `bad_override`, `instantiate_abstract`, `sealed_inherited` |
| Properties (auto and backed), fields + getter | supported | `properties_and_initializers`, `field_and_getter` |
| Indexers `T this[I i]` | **`planc` extension** (`valac` has no syntax for this) | `indexer` |
| `static` fields and methods | static field = global `Class.field` | `static_fields` |
| Destructor `~Class ()` + ARC | runs when refcount reaches 0 | `class_dtor_arc`, `refcount_loop` |
| `Object` as universal root | every class without a base derives from `Object` (divergence, section 6) | `object_root` |
| Interfaces: methods, properties, signals, `static`, defaults | supported | `interfaces`, `iface_property`, `iface_signals`, `iface_static`, `iface_default_sibling` |
| Class signals: `signal`, `.connect`, `.disconnect`, default handler | supported | `signals` |
| `[Compact]` | class without vtable or destructor, manual `free ()` | `compact_manual`, `compact_nested` |
| `struct` | value type: copied on assignment, pass, and return; nested fields; `string` fields; inside `[Compact]` | `struct_type` |
| `struct` arrays (`P[]`, contiguous strided slab) | single block of `n * stride` bytes, zero-initialized; `arr[i].field` is an *lvalue*, `P a = arr[i]` copies, `ref arr[i]` targets the slab, `foreach` copies the element; **POD** structs only | `struct_array`, `bounds/struct_array_oob`, `invalid/struct_array_ref_field`, `invalid/struct_array_resize` |
| `union` | parsed; delegate arrays are rejected with a diagnostic | `struct_union_delegate_arrays`, `invalid/delegate_array_unsupported` |
| `enum` (+ conversion with `int`) | supported | `enum_type` |
| Delegates and lambdas | captures, `weak`, nested types; capturing a local is **by copy** (section 7) | `delegates_and_lambdas`, `nullable_delegate`, `invalid/lambda_writes_captured_local` |
| Generics: classes, methods, functions, interfaces | monomorphization per type-argument list; inference from `T`/`T[]`; anti-DoS cap | `generics_and_array`, `generic_methods`, `generic_interfaces` |
| Namespaces and forward types | supported | `namespaces_and_forward_types` |
| Class field shadowing a global | field wins (read, write, and indexed write), matching standard Vala | `field_shadows_global` |

### `struct` in Arrays (Contiguous Slab)

`T[]` with `T` a struct is a **single block** of `16 + n * stride` bytes, with
`stride = 8 * struct_slots`:

* the header stores `n` as the element count, so `.length` and the bounds check
  (`index < n`) remain unchanged;
* `arr[i]` computes the element address (`i * stride`); on x86 `lea` only scales
  by 1/2/4/8, so any other stride multiplies the index first (`imul`) and then
  adds;
* `P a = arr[i]` and `f (arr[i])` copy the slots into a stack temporary: the
  value never aliases the slab;
* `arr[i].field = v`, `ref arr[i]`, and `arr[i]++` operate on the real element;
* `foreach (var p in arr)` copies the element on each iteration;
* the block arrives **zero-initialized** (recycled classes and large blocks are
  cleared on allocation, and new pages come zeroed from the kernel).

Restrictions, for runtime safety:

* **POD** structs only: a struct with reference fields (`string`, arrays,
  classes) is rejected because the block is freed without walking elements;
* `resize` and `move` are rejected on struct arrays (they would move inline
  elements without refcount handling);
* `in` is rejected (structs have no `==`);
* 2D (`P[,]`, `P[][]`) remains rejected.

Remaining limits: there is no fixed-size inline array field inside a struct
(`int16 lumps[8]`), and `&local` remains forbidden, so a struct cannot have its
address taken or escape its scope.
* A **POD** struct can be copied raw; one with `string`/array fields requires
  ref/unref routines (present on assignment, not in `memcpy`).

### Packed Arrays (1 and 2 Bytes per Element)

`uint8[]`, `int8[]`, `char[]`, and `uchar[]` store **1 byte per element**;
`uint16[]`, `int16[]`, `ushort[]`, and `short[]` store **2 bytes** (all other
arrays use an 8 B slot, and struct arrays use `8 * slots`). Measured with
`--trace-alloc`: `new uint8[1000000]` allocates 1,000,000 B, `new int16[1000000]`
allocates 2,000,000 B, `new int[1000000]` allocates 8,000,000 B, and the same
applies to literals (`new uint8[] { … }`) and `string.data`.

Rules that keep this representation safe:

* `.length` and bounds checks count **elements**, not bytes; the element
  address is `data + i * stride` (scale 1 for 1 B, scale 2 for 2 B), reads use
  8- or 16-bit `movzx`/`movsx` depending on signedness (`int8`/`int16` sign
  extend), and writes use an 8- or 16-bit `mov`;
* element width comes from the **declared type** everywhere an array can be
  named: parameters, locals, `new T[n]`, call results, 2D array rows, and
  literals; a packed array cannot be passed to a `T[]` parameter of a different
  width without explicit conversion;
* taking the address of an element is disallowed (`&a[i]` is a hard error, as
  are `ref`/`out` on a packed element, and `a[i] += v` on a packed element in
  `-O2`): a pointer to 1 or 2 bytes cannot be represented as an 8 B/element
  array;
* `resize`/`move`/`in`/`foreach`/`++` work on packed arrays because elements are
  scalars;
* a struct array **cannot** contain inline packed array fields (no fixed-size
  array fields exist), so strides cannot be mixed.

The `-O2` backend (register allocator) supports 1- and 2-byte elements in
indexed loads/stores (`a[i]`, `a[i] = v`, `a[i]++`) and `new T[n]`; any other
form (packed array with `resize`, `move`, `foreach`, or a layout the allocator
cannot deduce) falls back to the AST backend, which implements full packing.

---

## 6. Deliberate Differences from Standard Vala

| Rule | Reason | Alternative |
|---|---|---|
| `&local` is a hard error ("use `ref` or a class/array slot") | a stack address dies with the frame and the frame gets reused: silent corruption | `ref`/`out`, class field, array element, or keep that struct as a heap object |
| `[Packed]` requires strict POD (no `string`, class, array, delegate, or `Error`) and rejects `ref`/`out` on fields `< 8` B | avoids broken ARC on unaligned offsets and pointers to narrow fields | regular struct for owned fields; pass-by-value or 8 B field for `ref`/`out` |
| `[AsmBody]` allowed only in `stdlib/`, `kernel/`, `planetrt/`, and `.hlib` | inline asm cannot be audited in user code | helpers in stdlib (`Planet.Unsafe`, `Simd`, `mathlib` kernels) |
| `--strict-ownership` / `--no-strict-ownership` (**enabled by default**) | `unowned` cannot originate from or be rebound to a temporary; `ref`/`out` to owned parameters cannot accept borrowed values; assigning `this`/borrows to strong fields (except `weak`) or escaping a local borrow is disallowed (`--no-strict-ownership` disables it) | prevents avoidable UAF and double `free` from normal code | owned copy or `out unowned` parameter |
| `--debug-memory`: blocks never recycled, `0xDD` fill, and `__planc_check_ref` on every dereference | turns silent UAF into a localized panic | — |
| `[Compact]` has no destructor | no vtable to attach one to | do not put owned fields inside a `[Compact]`; use a `class` |
| `resize`/`move` disallow `[Compact]` and structs | recycling the element block would leave dangling references or partial copies | scalar/reference arrays, or reassign |
| No `.vapi`, `--pkg`, `[CCode]`, `typeof` | design decision: the dialect is the language, not bindings | `--import-lib`/`--library-dir` with `.dlib`/`.hlib` |
| `Object` is the implicit base of every class | allows `Object o = anything` without declaring the base | none: convenience only, semantics unchanged (`is`/`as`/`==` identical) |
| Visibility `private`/`protected`/`internal` (**enforced by default**) | `--enforce-visibility` is enabled by default (`--no-enforce-visibility` disables it, `--strict-visibility` downgrades to warnings) | enforces real encapsulation at compile time | use `public`/`internal` (module) or `--no-enforce-visibility` |
| Static bounds checking and `--strict-bounds` | by default rejects constant negative indices, provably `>= len` accesses, and off-by-one (`i <= arr.length`) at compile time; `--strict-bounds` requires static proof for every indexed access outside `!` or `try` | catches obvious overflows before execution; inside `!`, runtime failures return light error (`err_prop_slot = 1`) instead of panicking | `if` guards, `requires (...)`, canonical `for` loops, or `try` / `!` functions |
| `new string[n]` fills every slot with `""`, not `null` | non-nullable `string` arrays avoid `NullPointerError` mid-literal or on `.length` | declare the array as `string?[]` if null slots are actually needed; C's `NULL`-terminated table idiom does not translate automatically |
| `#pragma`/`#line`, `typeof`, `[NoReturn]`, `[SimpleType]`, `[PointerType]` | accepted as no-ops or unimplemented | — |

Other measured divergences and why they are not implemented (nested comments,
Unicode identifiers, `foreach` over `string`) are documented in
[slice-50-dialect-gaps.md](slice-50-dialect-gaps.md).

---

## 7. Memory and Concurrency

| Area | Capability | Test |
|---|---|---|
| Ownership | `unowned`, `weak`, `ref`, `out`, refcount ARC, `--check-leaks` | `unowned_ownership`, `weak_refs`, `out_ref_params`, `check_leaks_*` |
| Pointers | `void*`, `uintptr`, `C2VPtr`, `poke`/`peek` restricted to stdlib (`Planet.Unsafe`) | `safe_pointers`, `uintptr_ptr` |
| Safe arenas | `ArenaHandle` (offset + length + generation) in [stdlib/glib/arena.plan](../../stdlib/glib/arena.plan) | `safe_ext/arena`, `arena_stale`, `goose_arena_escape` |
| SIMD | `popcount`, `sum_u8`, `avg_u8` and private SSE4.1/AVX2/FMA3 kernels | `safe_ext/simd`, `math_int_fp_intrinsics` |
| `async`/`yield` | `Async.run ()`, `Async.run_parallel (n)`, heap state machines | `async_goroutines` |
| Channels and locks | `Channel<T>`, `Mutex`, `lock`, `GLib.Thread` → `SYS_THREAD_SPAWN` on PlanetOS | `channels_and_mutex`, `lock_stmt` |
| Errors | `errordomain`, `throw`, `throws`, `try`/`catch`; unknown domain and unhandled errors are compile errors | `error_handling`, `invalid/catch_unknown_domain`, `invalid/unhandled_error` |
| Lambda captures | value-type locals are captured **by copy**; writing that local anywhere after the lambda (inside or outside) is a compile error | `delegates_and_lambdas`, `invalid/lambda_writes_captured_local` |

### Lambda Captures

A lambda's environment is a heap block with one slot per capture:

* reference types (classes, strings, arrays) are captured by reference and
  refcounted, so the object is the same instance seen by the creator;
* value types (`int`, `bool`, `float`/`double`) are copied into the environment
  **when the lambda is created**, and writing that local after the lambda (by
  either the creator or the lambda itself) is now rejected with
  `lambda captures 'x' by value, but the enclosing function also writes it`.
  Mutating the copy never updates the original, so previously such programs
  silently appeared to work while doing nothing.

To share mutable state with a lambda, write to a **field** or a **global**, as
shown in `capture_field` inside `delegates_and_lambdas`. Boxing the local on the
heap (as Vala does) would route every access to a captured local through a
pointer; it is not implemented.

---

## 8. Compilation Modes

```
planc <sources.{plan,vala}>… -o <output> [flags]
```

| Flag | Effect |
|---|---|
| `--target=planetos` | userland ELF64 (`0x800000`..), `int 0x80` syscalls, `planetrt` runtime |
| `--target=windows` | PE/COFF host executable (used by the test suite) |
| `--target=spirv` | deterministic shader compiler (`frag_color`) |
| `--format=elf\|plan\|dlib` | binary, intermediate `plan` format, or shared library |
| `--import-lib=NAME`, `--import-dlib=PATH`, `--library-dir=DIR` | link `.dlib`/`.hlib` libraries |
| `--image-base=ADDR` | ELF load base (on `--target=planetos` the executable must fit in `[0x800000, 0x1800000)`; `planc` rejects it otherwise) |
| `--freestanding`, `--nostdlib` | no libc/host: kernel and `planetrt` |
| `--no-bounds-check`, `--no-null-check` | disable runtime checks (for compiler benchmarks/tests only) |
| `--check-leaks`, `--check-overflow` | leak and arithmetic overflow instrumentation (the global `.bss` `alloc_count`/`free_count` atomic counters are only emitted when `--check-leaks` is enabled) |
| `--debug-memory` | UAF: no recycling, `0xDD` fill, `__planc_check_ref` |
| `--trace-alloc[=N]` | writes `planc: alloc 0x<16 hex>` to stderr for every allocation of N bytes or more (default 1): locates leaks and size *churn* |
| `--strict-ownership` / `--no-strict-ownership` | enable/disable the borrow rules in section 6 (**enabled by default**) |
| `--strict-bounds` | require static `[0, arr.length)` proof on indexed accesses outside `!` functions or `try` |
| `--strict-null`, `--strict-unused`, `--no-warn-unused` | nullness and unused-variable strictness (locals starting with `_` and the blank discard `_` are exempt) |
| `--strict-visibility`, `--enforce-visibility` / `--no-enforce-visibility` | enforce `private`/`internal`/`protected` (`--enforce-visibility` **enabled by default**; `--strict-visibility` emits warnings) |
| `--allow-asm-anywhere`, `--no-asm` | asm exception / reject all asm |
| `--dump-text` | dump generated text |
| `--timings` | print per-phase compilation timings (`preproc`, `parse+mono`, `opt`, `codegen` subphases, `elf+write`, `TOTAL`) to `stderr` using `CLOCK_MONOTONIC` on Linux (or `GLib.get_monotonic_time ()` in Stage 0) |
| `--error-limit=N`, `--no-error-recovery` | control error recovery |
| `--threads=N` | worker count for preprocessing, optimizer, and codegen; default **4** (capped by core count). Parallelism needs a per-thread allocator, so `--target=windows`, `.dlib`, `--freestanding`, and PlanetOS always run single-threaded, as do programs with generic functions or tuples. `--threads=1` is cheapest in CPU and the deterministic path (see [slice 57](slice-57-threading.md)) |

`-O0`, `-O1`, and `-O2` share the same semantics. `-O1` optimizes the AST
(constant propagation, DCE, recursive LICM with integer casts, AST inlining with
visibility propagation and `[AlwaysInline]`, SRA) and bounds-check elimination
for canonical `for`/`while` loops (`for (int i = 0; i < a.length; i++)` and the
assignment-in-`init` form, provided the body does not mutate the array or call a
method on it). `-O2` adds the register allocator
([puzzle_ra.plan](../../planc/src/puzzle_ra.plan)), which supports leak-free
classes and objects (scalar fields, methods, constructors, null checks, and
virtual dispatch), CHA and speculative devirtualization (`VPTR_CMP_JMP_FALSE`),
IR inlining, *loop unswitching*, loop-invariant scalar field promotion
(`optimize_loop_fields`), straight-line `int64` CSE, backward local scalar DCE,
scalar `++`/`--`, short-circuit `||`/`&&`/`!`,
`!(a < b)` fusion, `while`/`loop` rotation, native `uint32` arithmetic with
`imm32` immediates, narrow scalars (`uint8`/`int8`/`uint16`/`int16`),
`unowned`/`in`, `+=`/`-=` on packed arrays, `switch`, `foreach`/`inverse_foreach`
over arrays, `rol32`/`rol64` bit rotates, BMI2 shifts (`shlx`/`sarx`/`shrx`),
`SIMD_ARR_COPY`/`SIMD_ARR_FILL` (32-byte AVX2), `SIMD_ARR_BINOP`
(`uint8[]`/`int16[]`/`int32[]`/`int64[]`/`double[]`), AVX2 `SIMD_ARR_REDUCE`
(`uint8[]`/`int16[]`/`int32[]`/`int64[]`), AVX2 `SIMD_ARR_AXPY`, and scalar
`float`/`double` (XMM + FMA3). When a function uses features not yet supported
in `PuzzleRA` (`throws`, `async`, `ref`/`out`, returning an array or class, or
`resize`/`move` on a local array) it automatically falls back to the AST
backend with identical semantics.

What must never diverge between backends lives in two shared modules:
[elem_layout.plan](../../planc/src/elem_layout.plan) (element type → width,
signedness, and packing) and [effects.plan](../../planc/src/effects.plan) (which
variables a tree writes, parameterized by the `ref`/`out` policy). Backends and
the optimizer supply only emission and admission rules: previously each kept its
own copy of the same analysis and a bug fixed in one stayed open in the others.

### `resize` and Growth Patterns

`a.resize (n)` **does not reuse capacity**: it allocates a new block, copies
`min (old_length, n)` elements, and frees the old block every time. That sets
the cost per call (~2.4 ns per copied element at `-O2`) and makes growing inside
a loop quadratic if the exact size is requested on each iteration. Measured with
`--target=windows`, per written element:

| Pattern | `int[]` (n = 3,000) | `uint8[]` (n = 4,000) |
|---|---|---|
| `new T[n]` up front | 14.9 ns | 9.7 ns |
| `resize` with doubled capacity (`cap *= 2`) | 29.3 ns | 14.3 ns |
| `resize (i + 1)` each iteration | 14,215 ns | 4,014 ns |
| `resize` in a helper function each iteration | 13,794 ns | — |

And a `resize` call to the **same** size on a 64 KB buffer costs ~157 µs (one
allocation plus a full copy): never put it on a hot path. Order of preference:
size once (`new T[n]`), then double capacity, and avoid linear growth.

### Runtime Diagnostics

| Message | When |
|---|---|
| `planc: panic: index out of bounds` | out-of-range index (enabled by default) |
| `planc: panic: null pointer dereference` | `null` dereference |
| `planc: panic: memory error (double free or corrupted block)` | `0xDEADDEAD`, corrupted `magic`, or resurrection of a *dying* object |
| `planc: panic: use after free or corrupted reference (debug memory)` | `--debug-memory` |
| `planc: panic: out of memory` | allocator cannot obtain pages |
| `planc: panic: integer overflow` | `--check-overflow` |
| `planc: panic: invalid class cast` | `as`/cast to an incompatible class |
| `planc: panic: memory leak detected` | `--check-leaks` at program exit |

---

## 9. Verification

```
planc/tests/run.sh          # full suite (temp work dir; KEEP=1 keeps it)
```

Recorded host status (`--target=windows`): **361 cases, 361 passing, 0 failing**.
Sections (source file counts):

| Section | What it tests | Files |
|---|---|---|
| `valid/` | compiles, runs, and compares stdout/exit | 152 |
| `invalid/` | rejects with positioned diagnostic | 97 |
| `bounds/` | bounds panics, negative sizes, and `n*stride` overflow | 16 |
| `visibility/` | `--strict-visibility` / `--enforce-visibility` | 5 |
| `safe_ext/` | arena and SIMD kernels | 3 |
| `ownership/` | confined asm, escapes, `unowned`/`ref`/`out` | 11 |
| `debugmem/` | UAF read and write, double `free`, *dying* object | 5 |
| `check_leaks/`, `null_and_cast/`, `compact/`, `multifile/`, `dwarf/`, `-O1`, `-O2` | instrumentation and interop | run in `run.sh` |

Conventions: a `valid/` case may include a `.out` file with expected output;
`invalid/` cases must fail compilation; `bounds/` and `debugmem/` cases must
abort with the panic declared in their `.panic` file; tests requiring their own
asm carry the `*.allow_asm` marker.

The C→Vala translator has its own differential suite (compiles with `gcc` and
compares output against the generated Vala):

```
python tools/c2vala_tests/run.py    # 23 cases (some require planc)
```

Translator rules that matter when porting C:

* an `extern T x;` **inside a function** names the global: `c2vala` does not
  emit a local shadowing it (`extern_local`), because in C that `extern` is a
  redeclaration whereas in Vala a fresh local would default to 0;
* `p = row_of_2d_array + n` preserves the **alias**: emitted as `T[] p = row;`
  plus `int _off_p = n;`, so writing through `p` mutates the array
  (`ptr_into_row`, which requires `planc` because jagged arrays do not exist in
  `valac`). Copying the row (the previous behavior) breaks any drawing code.
* `p = (byte *)view + n`, where `view` is a pointer to a *byte-view* struct
  (`T.at (buf, off)` emitted by `c2vala` for byte casts), is emitted as a
  **pair** `(buf, off)`: `p = ((!) view._c2v_data);` plus
  `int _off_p = view._off + n;`. Copying the buffer tail (the old behavior)
  turned every patch post into a full-lump copy (quadratic cost). The same
  applies when rebasing the view
  (`view = (post_t *)((byte *)view + view->length + 4)` becomes
  `new post_t.at (buf, view._off + length + 4)`); covered by `byte_view_alias`.
* `p->field[i]` on an inline array of a struct read from a buffer uses the
  `field_at`/`field_set` accessors on the view class: the `field` property
  materializes all remaining elements in the buffer (the flexible member
  `patch_t.columnofs` used to copy the entire lump on every access, 136 KB per
  column). Getters that construct the array emit `owned get` so `valac` accepts
  them too (`inline_array_member`).
* any `p = buffer + i + j` whose target already carries an offset (a local
  `uint8*` or `char*`, taken from a local array or global like `dest_screen` or
  `I_VideoBuffer`) is emitted as a `(buffer, offset)` pair; copying the tail of
  the buffer duplicated the screen on every patch (`byte_ptr_pair`).
* `memcpy`/`memmove` whose two pointers are offset become
  `c_memcpy_off`/`c_memmove_off`: buffers and offsets are passed separately and
  no array is sliced before copying.
* if the initializer cannot be translated, the outer array retains its declared
  size (scalars zeroed) instead of `null`, matching C.

---

## 10. Known Gaps (Priority Order)

1. **C arrays with initializers** (`c2vala`): uninitialized `T[]` globals,
   struct array members, and inner dimensions of multidimensional arrays are
   already allocated (see §9 and `c2vala_tests/cases/struct_array_members`).
   What remains unsupported are struct table initializers
   (`state_t states[] = {{...}}`) when the struct contains a union of function
   pointers: the literal selects a 0-parameter delegate while DOOM actions take
   2.
2. **Delegate arrays** (`Op[] ops = { f, g }`): unsupported. A delegate holds
   both code and closure environment, which is a reference: array elements do
   not retain it yet, so the compiler rejects the array instead of compiling a
   copy that would double-free (`invalid/delegate_array_unsupported`). Structs
   and unions in `struct_union_delegate_arrays` work, and standalone delegates
   work.
3. **Fixed-size array fields** inside a struct: no syntax exists; `c2vala` emits
   them as `T[]` and allocates them in the default constructor (with
   `this.field`, because a field does not shadow a homonymous global inside a
   constructor).
4. **`--dump-text`/`typeof`/`.vapi`**: out of scope by design, not due to lack
   of time.
