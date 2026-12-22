# Slice 55 — Advanced Arrays, `?.` Operator, and Compile-Time Visibility

Status: **implemented as a safe subset (2026-11-25); see "Implementation Status".**

This document defines the phased implementation plan to close three Vala dialect
gaps in `planc`, ordered by priority and incorporating **performance** and
**safety** criteria from the outset.

---

## Priority 1 — Array Handling and Operators

### 1.1 Boolean `in` Operator (`x in arr`, `sub in str`)
- **Scope**: `x in arr` on 1D arrays (`T[]`), `sub in str` on `string`, and (optionally) types with a `contains ()` method.
- **Parser ([parser.plan](../../planc/src/parser.plan))**:
  - Add `in` as a relational binary operator in `parse_relational ()` (`BinaryExpr { op = "in" }`), keeping `foreach (... in ...)` unambiguous.
- **Codegen ([codegen.plan](../../planc/src/codegen.plan))**:
  - `expr_type_full ()` returns `ValaType.BOOL`.
  - For `T[]`: emit an inline loop comparing by value (`==` for scalars/references, `__planc_str_eq` for `string`), exiting early on the first match.
  - For `string`: reuse `__planc_str_index_of != -1` (same path as `str.contains ()`).
- **Safety and performance**:
  - `null` guard on the right-hand operand (`emit_null_check_if_nullable`), with zero heap allocations or indirect calls.

### 1.2 `arr.resize (n)` and `arr.move (src, dst, len)` Methods
- **Codegen ([codegen.plan](../../planc/src/codegen.plan))**:
  - Register `resize` and `move` on `ValaType.ARRAY` in `is_builtin_method_call ()` and `check_builtin_method_args ()`.
  - `resize (int new_len)`: requires an assignable receiver (*lvalue*: local variable, `ref` parameter, or field); validates `new_len >= 0` (triggers a bounds panic if negative); allocates a new block, copies `0..min(old_len, new_len)-1`, zeroes new elements, and adjusts `ref`/`unref` on reference-typed elements when shrinking or replacing.
  - `move (int src, int dst, int len)`: validates `len >= 0`, `src >= 0`, `dst >= 0`, `src + len <= arr.length`, and `dst + len <= arr.length` before copying (overlap-safe `memmove`-style copy, clearing vacated slots without double `unref`).

### 1.3 Rectangular Multidimensional Arrays (`int[,]`, `new int[r, c]`, `a[i, j]`)
- **AST and Parser ([ast.plan](../../planc/src/ast.plan), [parser.plan](../../planc/src/parser.plan))**:
  - Add `rank` (`dims >= 2`) to array type representation, dimension list to `ArrayNewExpr`, and index list to `IndexExpr` / `IndexAssignStatement`.
- **Layout and Codegen ([codegen.plan](../../planc/src/codegen.plan))**:
  - Contiguous *row-major* block storing dimensions in the header for O(1) `a.length[d]` reads.
  - Linear index `((i * dim1) + j) * elem_size` with **independent bounds checks per dimension** (`0 <= i < dim0`, `0 <= j < dim1`) to prevent cross-row reads/writes even when the linear index would stay within the total buffer.

---

## Priority 2 — Null-Conditional Operator (`?.`)

- **Lexer ([lexer.plan](../../planc/src/lexer.plan))**:
  - Add `TokenKind.QUESTION_DOT` (`?.`), distinguished from the ternary `?` operator (only emit `QUESTION_DOT` when `?` is immediately followed by `.` and not a numeric literal `.5`).
- **AST and Parser ([ast.plan](../../planc/src/ast.plan), [parser.plan](../../planc/src/parser.plan))**:
  - Add `bool is_null_cond` on `MemberAccessExpr` and `MethodCallExpr`.
  - Support chaining in `parse_postfix ()` (`a?.b?.c ()`).
- **Codegen ([codegen.plan](../../planc/src/codegen.plan))**:
  - Evaluate the receiver **exactly once** into `rax` (no duplicate side effects).
  - Emit `test rax, rax; je l_is_null`; if non-null, evaluate the access/call and jump to `l_done`; at `l_is_null`, return `null`/`0` **short-circuited** without evaluating `method (args)` arguments.
  - If the member/return type is non-nullable, promote `expr_type_full ()` to nullable (`T?` for references) or reject incompatible value types without `?`.

---

## Priority 3 — Real Compile-Time Visibility (`private`, `protected`, `internal`, `public`)

The goal is **100% compile-time** visibility enforcement (zero runtime cost) while keeping compatibility with `stdlib/` and `user/`.

- **AST and Parser ([ast.plan](../../planc/src/ast.plan), [parser.plan](../../planc/src/parser.plan))**:
  - Store `Visibility { PUBLIC, PRIVATE, PROTECTED, INTERNAL }` explicitly on declarations of classes, structs, enums, interfaces, methods, fields, properties, signals, and constants (matching Vala 0.56 defaults).
- **Semantic verification ([codegen.plan](../../planc/src/codegen.plan))**:
  - Centralize a `check_member_visibility (Visibility vis, string owner_type, string member, int line, int col)` helper:
    - `PUBLIC`: always allowed.
    - `PRIVATE`: allowed only inside `owner_type`.
    - `PROTECTED`: allowed inside `owner_type` and its subclasses (`is_subclass_of ()`).
    - `INTERNAL`: allowed within the same compilation unit (blocked for symbols imported via `.hlib`).
  - Apply it to `MemberAccessExpr`, `MethodCallExpr`, constructors (`ClassNewExpr`), properties, signals, and static accesses (`Type.member`).
- **Safe rollout**:
  - Introduce a diagnostic mode first (`--strict-visibility` / warnings) to find members in `stdlib/` and `user/` that relied on the previous relaxation, fix them to `public`/`protected`, and then enable rejection by default with tests in `planc/tests/invalid/`.

---

## Verification Plan

- **Valid tests (`planc/tests/valid/`)**: cases for `in`, `resize`/`move`, `[,]` arrays, chained `?.` with side-effect short-circuiting, and valid `protected`/`private` access.
- **Invalid tests (`planc/tests/invalid/`)**: per-dimension out-of-bounds indices on `[,]`, `resize(-1)`, and invalid `private`/`protected` access outside the class/subclass.
- **Regression**: `planc/tests/run.sh`, `stdlib/` (`.dlib`) build, and self-hosting (`valac` stage 0).

---

## Implementation Status (2026-11-25)

Safety took priority over the original scope: features that could not guarantee
memory safety were restricted or rejected with a positioned diagnostic.

### 1.1 `in` — implemented
- `x in arr` (1D arrays of integers, floats, bytes, strings, and references) and
  `sub in str` (`__planc_str_index_of`), with single evaluation of both operands.
- `NaN` never matches; multidimensional arrays are rejected.
- Tests: `valid/in_operator`, `invalid/in_operator_type`.

### 1.2 `resize`/`move` — implemented with limits
- `resize(n)` accepts variables, fields, and elements as receiver; copies with
  retention of reference elements, fills non-nullable strings with `""`, and
  frees the old array.
- **Safety guards**: negative length → panic; length above
  `(INT64_MAX-16)/stride` → panic (prevents `n*stride` overflow); struct,
  `[Compact]`, and multidimensional arrays are rejected.
- `move(src, dst, len)` validates every argument and both bounds, copies with
  overlap handling, and clears vacated source slots in reference arrays.
- Tests: `valid/array_resize_move`, `bounds/array_resize_negative`,
  `bounds/array_resize_overflow`, `bounds/array_move_oob`,
  `invalid/array_resize_lvalue`, `invalid/array_resize_compact`.

### 1.3 Multidimensional arrays — implemented (rank 2 only, jagged representation)
- `T[,]`, `new T[r,c]`, `a[i,j]`, and `a.length[d]`.
- **Safety deviation**: backed by `T[][]` (independent rows), not a contiguous
  block. Each dimension retains its own bounds check and no index multiplication
  can overflow; the trade-off is losing row-major contiguity.
- **Restrictions**: rank 2 only; struct/delegate/array elements, `[Compact]`
  classes, nullable strings, `resize()`, `move()`, `in`, and bare `.length`
  without a dimension are rejected. `new` checks both extents (negative and
  overflow), and `length[d]` checks the dimension and absence of row 0.
- Tests: `valid/multidim_2d`, `bounds/multidim_oob_row`,
  `bounds/multidim_oob_col`, `bounds/multidim_negative_dim`,
  `bounds/multidim_overflow`, `invalid/multidim_*`.

### 2. `?.` — implemented with restrictions
- Member access and method call with single receiver evaluation and full
  short-circuiting (arguments are not evaluated if the receiver is null).
- **Safety restrictions**: receiver must be a reference type; receiver is cached
  in an **unowned** temporary (no extra `ref`/`unref`); `?.` is rejected on
  `resize()` because it reassigns the receiver.
- Tests: `valid/null_cond_operator`, `invalid/null_cond_struct_receiver`,
  `invalid/null_cond_resize`.

### 3. Visibility — implemented and enabled by default (`--enforce-visibility`)
- Stores `private`/`protected`/`internal`/`public` on functions and class/struct
  fields; `private` inside the type only, `protected` also in subclasses,
  `internal` within the same compilation unit.
- `--enforce-visibility` is now **enabled by default** (with
  `--no-enforce-visibility` to disable and `--strict-visibility` to emit
  warnings instead of errors). Synthetic closures propagate `access_class` and
  inlining in `opt.plan` preserves the original check via
  `skip_visibility_check`.
- Coverage: field reads/writes, method calls, and constructors.
- Tests: `planc/tests/visibility/` (integrated into `run.sh`).

### Security review fixes applied
Four findings from the diff review were fixed: double `unref` on the `?.`
receiver, `n*stride` overflow in `resize`/`new T[n]`, `?.resize` reassigning
through the temporary, and struct receivers accepted by `?.`; `resize` on
`[Compact]` class arrays is also rejected.

### Verification
`planc/tests/run.sh`: **260 cases, 259 passing** (at the time this slice
landed). The single failure (`struct_union_delegate_arrays`, delegate array
literal) was pre-existing prior to this slice.
