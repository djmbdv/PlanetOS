# Slice 56 — operator pipeline: bounded recursion and cheaper integer operators

Analysis of how `planc` handles operators (`lexer` → `parser` → `opt` → AST codegen →
`PuzzleRA`) found two defects and several easy instruction-selection wins. All are
implemented here; the dialect is unchanged.
## 1. Expression recursion no longer overflows the compiler stack

**Symptom.** A flat chain such as `a+b+a+b+…` crashed the compiler at ~64 operators
(`0xC00000FD`, `STATUS_STACK_OVERFLOW`) at `-O0`, and at ~70 at `-O1`. A *balanced*
tree of 65 535 operators compiled fine, so the problem was depth, not size.

**Cause.** `Vala` compiles `gen_expr_impl` and `expr_type_full` into single C functions
with one stack slot per temporary, so each recursive level cost
**32 KB** (`mov $0x7d28,%eax` / `mov $0x7ec8,%eax` before `___chkstk_ms`). With a 1 MB
stack that is ~30 levels of headroom, not 64.

**Fix, part 1 — smaller frames.**
- `codegen.vala`: the `BinaryExpr` branch of `gen_expr_impl` moved to `gen_binary ()`
  and the `BinaryExpr` branch of `expr_type_full` moved to `type_of_binary ()`, so the
  recursive frames shrank to **200 B** and **232 B** (~100× smaller).
- Explicit depth guards: `MAX_EXPR_DEPTH = 400` in `gen_expr`, `expr_type_full` and
  `prepare_expr` (each wrapped in `try/finally` so the counter never leaks), `600` in
  `Optimizer.opt_expr` (deeper subtrees are left unoptimized), `600` in
  `PuzzleRA.check_expr_supported` (deeper functions fall back to the AST path) and
  `400` in `SpirvBackend.gen_expr` (which had the same hazard and died at 10 000
  operators).

**Fix, part 2 — the tree must never get that deep.** A tree still deep enough to
overflow has to be freed, and the finalizers are recursive too, so a post-parse check
cannot save the process: at 10 000 operators (and at 2 000 with a syntax error later in
the file, i.e. with no codegen at all) the compiler still died while tearing the AST
down. The parser therefore bounds depth **while building**:

- `chain_step ()` counts the operators of each precedence level and rejects more than
  400 in one expression;
- `parse_ternary` tracks parenthesis/ternary nesting and rejects more than 400 levels;
- `check_expr_depth ()` walks the finished tree with an explicit stack (no recursion)
  and catches the case that multiplication across levels can still produce, e.g. a
  300-term chain of a 300-term chain.

All three report a positioned syntax error:

```
x.vala:2:813: syntax error: expression nested too deeply (more than 400 levels)
```

Measured after the change: `-O0` compiles 399 chained operators and rejects 405 with
that diagnostic; 4 000 and 40 000 operators, and 20 000 nested parentheses, are rejected
cleanly instead of crashing (they used to die at 64).

## 2. Division and modulo by a power of two leave `idiv` out

`idiv` costs 20–40 cycles and, in `PuzzleRA`, pins `rax`/`rdx` while forcing the divisor
into `rcx`, which creates puzzle constraints and extra moves. `x / 2^k` and `x % 2^k`
now lower to shifts:

| Form | Unsigned | Signed |
|---|---|---|
| `x / 2^k` | `shr x, k` | `sar (x + ((x >> 63) & (2^k-1))), k` |
| `x % 2^k` | `and x, 2^k-1` | `x - ((x / 2^k) << k)` |

The sign bias keeps C semantics (truncation toward zero) for negative operands, which a
plain `sar` would get wrong. Two implementations: instruction selection in
`gen_binary` (AST backend, `-O1`) and an IR decomposition in `PuzzleRA.lower_expr`
(`-O2`, so the allocator never sees the `idiv` constraints). `x / 1` and `x % 1` fold
to `x` and `0`; an unsigned quotient needs no mask, so it also takes `k > 31`, while the
masked forms require `k <= 31` to fit in an `imm32`.

## 2b. Other constant divisors use a verified reciprocal

Divisors that are not powers of two (3, 7, 10, 1000, …) now use
**mulhi + shift** instead of `idiv`. `DivReciprocal.get (d)` (in
[ast.vala](../../planc/src/ast.vala)) searches `s` for the smallest reciprocal that is
*proved* exact, using the Granlund–Montgomery condition (also Warren, *Hacker's
Delight* §10-8): with `p = 64 + s` and `m = floor (2^p / d) + 1`, the identity
`floor (m*x / 2^p) = floor (x / d)` holds for every `x` in `[0, 2^64)` as soon as
`m*d - 2^p <= 2^s` **and** `m` fits in 64 bits. The check is exact (`div_128_by_64` +
`mul_64x64`), so a divisor that fails it — about 30 % in `[3, 20000)`, e.g. 7 and 14 —
keeps the `idiv` path and no result can change.

Sequence (`q = x / d`, `rem = x % d`):

| Step | Signed | Unsigned |
|---|---|---|
| absolute value | `m = x >> 63`; `a = (x ^ m) - m` | `a = x` |
| quotient | `rdx:rax = a * multiplier`; `q = (rdx >> shift) ^ m) - m` | `q = (a * multiplier) >> (64+shift)` |
| remainder | `rem = x - q*d` | same |

Reading the product as unsigned is what makes `INT64_MIN` exact: `|INT64_MIN| = 2^63`
fits an unsigned 64-bit register, which the signed `idiv` path also relies on. `%`
keeps `x` on the stack while `q` is computed, so it costs one push/pop pair.

`PuzzleRA` gets a `MULHI` IR op whose interval clobbers `rax`/`rdx` (like `BIN` with
`/`), so the constraint stays local to the instruction instead of forcing the whole
`idiv` register pinning. `MULHI` reads both operands before writing `rax`, so an
operand already in `rax` is still correct.


## 3. Fewer instructions for small constants and for `reg + reg`

| Case | Before | After |
|---|---|---|
| `x * 2`, `* 3`, `* 5`, `* 9` | `imul` | `lea d, [x + x*2^k]` |
| `d = l + r` (three registers) | `mov d, l` + `add d, r` | `lea d, [l + r]` |

`emit_lea_index ()` refuses to encode an `rsp`/`r12` index (SIB index `100` means "no
index") and returns `false` so the caller falls back — `r12` is allocatable, and
emitting the wrong form silently dropped the addend.

## 4. Operator dispatch without `g_strcmp0`

`op == "+"` compiles to a `g_strcmp0` call in Vala. The condition-code helpers that run
once per comparison (`setcc`, `inverted_branch`, `direct_branch` in `codegen.vala`;
`cmp_cc`, `inverted_br` in `puzzle_ra.vala`) now dispatch on `op[0]` and `op.length`,
which removes 5–6 calls per emitted comparison.

## 5. Floating-point locals stay in `xmm0`

The AST backend moved every `double`/`float` local through a general-purpose register:

```
movq rax, xmm0 ; mov [rbp-8], rax        store a double local
mov rax, [rbp-8] ; movq xmm0, rax        load it back
```

`Emitter.load_local_fp` / `store_local_fp` emit `movsd xmm0, [rbp-8]` and
`movsd [rbp-8], xmm0` instead: one instruction per access instead of two, and no
detour through `rax`. The same applies to the parameter spill (eight `xmm` registers,
via `store_local_fp_x`) and to the FP binary-op sequence, where
`movq rax, xmm0; movq xmm1, rax` became `movapd xmm1, xmm0`.

Three details keep it safe:

- the direct path is skipped when the slot is addressed indirectly (async task frame)
  or when the slot lives in a register (`get_slot_reg`), falling back to the old pair;
- it invalidates the `last_store_local` peephole, which reasons about `rax` and an
  adjacent load, so an integer slot is never cancelled across an FP store;
- it is used only for non-`by_ref`, non-struct, non-weak locals, and `float` keeps
  working because the slot has always held the full 64-bit `xmm` value.

Measured on eight `double` locals updated in a tight loop (30 M iterations): 346.5 →
290.8 ms at `-O2` (**16 %**), and the same gain at `-O0`/`-O1` since all levels share
this path. A first benchmark built around `divsd` and function calls showed nothing,
because it was latency-bound elsewhere — the win only shows when local traffic is on
the critical path.


## Measured

Division-heavy loop (`s += a[i]/8 + a[i]%8 + a[i]*3`, 20 M iterations,
`--target=windows`, best of 5):

| Compiler | `-O1` | `-O2` |
|---|---|---|
| before | 154.6 ms | 149.3 ms |
| after (power-of-two divisors) | 77.0 ms | 48.9 ms |

Same shape with non-power-of-two divisors (`a[i]/10 + a[i]%10 + a[i]/1000`), which is
what the reciprocal adds (best of 5):

| Compiler | `-O1` | `-O2` |
|---|---|---|
| before | 255.1 ms | 262.9 ms |
| after | 132.1 ms | **103.4 ms** |

Self-compile of `planc/src/*.vala` (200 k lines, `--target=planetos`):

| Level | before | after |
|---|---|---|
| `-O0` | 1.55 s wall / 5.56 s CPU | 1.05 s wall |
| `-O2` | 1.67 s wall / 7.89 s CPU | 1.37 s wall / 5.67 s CPU |

The compiler's own `/` and `%` are mostly by small constants in `Emitter` and the
relocation code, so the self-compile stays at ~1.9 s wall / 7.7 s CPU with or without
the reciprocal; the win is in generated user code.

The reduced forms were checked against the `idiv` path for every operand in
`[-2000, 2000]`, for `int64` extremes (`INT64_MIN`, `INT64_MAX`, ±2⁴⁰) and for
`uint64` up to `UINT64_MAX`, at `-O0`, `-O1` and `-O2`
(`planc/tests/valid/divmod_constants.vala`). A wider sweep over 17 divisors
(3, 5, 6, 7, 9, 10, 11, 12, 15, 21, 25, 60, 100, 1000, 9999, 123456, 1000000007),
41 signed boundaries and 400 LCG values per divisor also reported `bad=0`.

## Tests added

| Case | What it pins |
|---|---|
| `valid/divmod_constants.vala` (`.out`, `.code`, plus `-O1`/`-O2` runs) | reduced `/` and `%` match the `idiv` path for powers of two and reciprocals, signed, unsigned, and at the 64-bit boundaries |
| `valid/divmod_regpressure.vala` (`.out`, `.code`, plus `-O1`/`-O2` runs) | the reciprocal still holds when the multiplier vreg is allocated to `rax` |
| `valid/deep_expr_chain.vala` (`.code`, plus `-O2` run) | a 300-operator chain compiles (it used to crash) |
| `valid/comparison_operators.vala` (`.out`, `.code`, plus `-O1`/`-O2` runs) | all six comparison operators keep their meaning for signed and unsigned operands, as values and as branches |
| `valid/fp_locals.vala` (`.out`, `.code`) | FP parameters (8 in `xmm`, 2 on the stack), FP locals, compound assignment, `float` round trips, and FP/int slots sharing a frame |
| `invalid/expr_too_deep.vala` | 800 levels is a positioned diagnostic, not a stack overflow |
| `invalid/expr_huge_chain.vala` | 4 000 operators is rejected by the parser before a tree that would overflow on teardown is built |

## Not done (deliberately)

- **A per-expression type cache** was judged unnecessary from operator chains alone
  (compile time per operator is flat: 50 → 399 operators all land around 35–58 ms), but
  this work found a case where it is the real fix: **chained method calls are
  exponential**. `c.next().next()…` costs 0.15 s at six links and 3.0 s at eight
  (`-O0` and `-O1`; `-O2` is fast because the optimizer runs first), which matches
  `expr_type_full` re-deriving the receiver's type several times per level, i.e. a
  factor per link. That is a pre-existing defect, reproduced identically with the
  compiler built from the previous commit, and it needs a cache keyed by the
  `non_null_vars` generation (see [slice 51](slice-51-throughput.md)) — a slice of its
  own.

  **Fixed without a cache.** `MethodCallExpr` resolution typed the receiver up to
  three times per node: once in `expr_type_full_node`, again inside
  `check_method_call`, and again inside `resolve_method_call_fn`. The type is now
  computed once per call node (`method_receiver_type`) and passed to
  `check_method_call_typed`/`resolve_method_call_fn_typed`/`resolve_member_delegate_typed`,
  so a chain costs one receiver typing per link instead of a factor. The
  `begin`/`connect`/`disconnect` pseudo receivers (`ping.begin()`, `Async.run()`,
  `s.conn.connect()`) are excluded there and keep resolving by name, as before. An
  eight-link chain went from 4.6 s to 0.17 s (≈28×) with identical output; the wrappers
  without a precomputed receiver keep the previous behaviour.
- **`enum BinOp` in the AST**: 440 `op`/`sop` string comparisons remain across
  `codegen`/`opt`/`puzzle_ra`; converting them is mechanical but touches every
  expression site, so only the hottest helpers were switched to character dispatch.
  It is also not worth much: at ~20 `g_strcmp0` per binary node and ~300 k nodes in a
  200 k-line build, the cost is on the order of 30 ms (≈1.5 % of the compile), so the
  440-site churn would buy less than it risks.
- **Floating-point register allocation**: `float`/`double` still go through the stack
  machine at every level; `check_expr_supported` rejects non-integer types, so `-O2`
  keeps using `gen_binary` for FP. Adding an `xmm` bank to the puzzle allocator (with
  the `xmm` calling convention and 16-byte spill slots) is the next real win, but it is
  a slice of its own. The instruction-selection work above (section 5) took the cheap
  part of it.
