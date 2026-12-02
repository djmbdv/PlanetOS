# PJS — ECMAScript 2016 (ES7) Specification Roadmap & Lookup Guide

Reference specification: **ECMA-262 7.0 (ECMAScript 2016)**  
URL: https://262.ecma-international.org/7.0/index.html

Every runtime helper, opcode, and built-in in `ports/pjs/` should carry an inline comment citing its spec section (e.g. `// ES7 §7.1.3 ToNumber`) so semantics can be audited directly against ECMA-262 7.0.

---

## 1. Quick Lookup Index (By Spec Section)

| Spec Section | Topic | PJS Module(s) |
|---|---|---|
| **§6** | ECMAScript Data Types and Values (`Undefined`, `Null`, `Boolean`, `String`, `Symbol`, `Number`, `Object`, Property Descriptors) | `value.plan`, `object.plan` |
| **§7.1** | Type Conversion (`ToPrimitive`, `ToBoolean`, `ToNumber`, `ToInteger`, `ToInt32`, `ToUint32`, `ToString`, `ToObject`, `ToPropertyKey`) | `value.plan`, `object.plan` |
| **§7.2** | Testing and Comparison (`SameValue`, `SameValueZero`, `Strict Equality ===`, `Abstract Equality ==`, `Abstract Relational <`) | `value.plan` |
| **§7.3** | Operations on Objects (`Get`, `Set`, `CreateDataProperty`, `HasProperty`, `Call`, `Construct`, `EnumerableOwnNames`) | `object.plan`, `vm.plan` |
| **§7.4** | Operations on Iterator Objects (`GetIterator`, `IteratorNext`, `IteratorStep`, `IteratorValue`) | `vm.plan`, `builtins.plan` |
| **§8** | Executable Code and Execution Contexts (Lexical Environments, Realms, Execution Contexts, Jobs & Job Queues §8.4) | `object.plan`, `vm.plan` |
| **§9** | Ordinary and Exotic Objects Behaviours (`[[Get]]`, `[[Set]]`, `[[Call]]`, `[[Construct]]`, `Array` exotic `length` §9.4.2) | `object.plan` |
| **§11** | Lexical Grammar (Tokens, Numbers, Strings, Template Literals, Comments, ASI §11.9) | `lexer.plan` |
| **§12** | Expressions (Precedence, `**` Exponentiation §12.6, Destructuring, Spread, Arrow/Function, `new`) | `compiler.plan`, `vm.plan` |
| **§13** | Statements and Declarations (`var`, `let`/`const` TDZ, `if`, `while`, `for`, `for-in`, `for-of`, `switch`, `try/catch/finally`) | `compiler.plan`, `vm.plan` |
| **§14** | Functions and Classes (Function Definitions, Arrow Functions §14.2, Method Definitions, Generators §14.4, Classes §14.5) | `compiler.plan`, `vm.plan` |
| **§15** | Scripts and Modules (`import` / `export` §15.2) | `compiler.plan`, `module.plan` |
| **§18** | The Global Object (`eval`, `parseInt`, `parseFloat`, `isNaN`, `isFinite`, `encodeURI*`/`decodeURI*`) | `builtins.plan` |
| **§19** | Fundamental Objects (`Object`, `Function`, `Boolean`, `Symbol`, `Error` + subclasses) | `builtins.plan` |
| **§20** | Numbers and Dates (`Number`, `Math`, `Date`) | `builtins.plan` |
| **§21** | Text Processing (`String`, `RegExp` backed by `GLib.Regex`) | `builtins.plan` |
| **§22** | Indexed Collections (`Array` incl. `Array.prototype.includes` §22.1.3.11, `TypedArray`) | `builtins.plan` |
| **§23** | Keyed Collections (`Map`, `Set`, `WeakMap`, `WeakSet` backed by `GLib.HashTable`) | `builtins.plan` |
| **§24** | Structured Data (`ArrayBuffer`, `DataView`, `JSON.parse` / `JSON.stringify`) | `builtins.plan` |
| **§25** | Control Abstraction Objects (`Iterator`, `Generator`, `Promise` §25.4) | `builtins.plan`, `vm.plan` |
| **§26** | Reflection (`Reflect`, `Proxy`) | `builtins.plan`, `object.plan` |

---

## 2. GLib Integration Mapping

- **Atoms & Keyed Collections:** `GLib.HashTable<K, V>` (`str_hash`/`str_equal`, `int_hash`/`int_equal`)
- **RegExp (§21.2):** `GLib.Regex` & `GLib.MatchInfo`
- **Math (§20.2):** `GLib.Math`
- **String Building / JSON (§24.3):** `GLib.StringBuilder`
- **Timers & Microtasks / Promise Jobs (§8.4, §25.4):** `GLib.MainLoop` / `GLib.Timeout`
- **Date (§20.3):** `GLib.DateTime`
- **Binary Buffers (§24.1):** `GLib.Bytes` / `uint8[]`

---

## 3. Milestone Checklist

### Milestone 0 — Core Runtime Foundation (Done)
- [x] `JSValue` tagged value representation (`value.plan`)
- [x] `JSAtomTable` interned identifiers/keys (`atom.plan`)
- [x] `JSObject`, `JSPropertySlot`, dense arrays, prototype chain, `JSContext` (`object.plan`)
- [x] `build.sh` compiling `/tmp/planetos-qemu/pjs.elf` with 0 errors

### Milestone 1 — Executable Core Language (§6, §7, §8.1–8.3, §11, §12, §13, §14.1) — Done
- [x] §7.1–§7.2 Abstract Operations (`to_boolean`, `to_number`, `to_integer`, `to_int32`, `to_uint32`, `strict_equals`, `abstract_equals`, `same_value_zero`, `abstract_relational`)
- [x] §11 Lexer (`lexer.plan`): numbers, strings, escapes, template literals, comments, operators (incl. `**`, `**=`, `=>`, `...`), keywords, ASI tracking
- [x] §12–§14.1 Bytecode + Single-pass Compiler (`bytecode.plan`, `compiler.plan`): expressions, `var`/`let`/`const`, control flow (`if`, `while`, `do-while`, `for`, `for-in`, `for-of`, `switch`), `try/catch`, functions & closures (`JSVarRef`)
- [x] §8 Stack VM (`vm.plan`): `JSGeneratorState` / `run_state`, opcodes, `this` binding, exception unwinding

### Milestone 2 — Objects, Prototypes & Core Built-ins (§9, §18–§22.1, §24.3) — Done
- [x] `Object` (`keys`, `values`, `entries`, `assign`, `create`, `getPrototypeOf`, `setPrototypeOf`, `hasOwnProperty`, `toString`)
- [x] `Function.prototype` (`call`, `apply`, `bind`)
- [x] `Error`, `TypeError`, `RangeError`, `SyntaxError`, `ReferenceError`
- [x] `Array` (`isArray`, `push`, `pop`, `shift`, `unshift`, `slice`, `concat`, `join`, `reverse`, `indexOf`, `includes` §22.1.3.11, `forEach`, `map`, `filter`, `reduce`, `find`, `findIndex`, `some`, `every`)
- [x] `String`, `Number`, `Math` (`GLib.Math`), `JSON` (`parse` & `stringify`), `parseInt`, `parseFloat`, `isNaN`, `isFinite`, `console.log`

### Milestone 3 — Modern ES6/ES7 Features (§12.2.5, §14.2, §14.5, §21.2, §23, §25.4) — Mostly Done
- [x] Arrow functions (`=>`), default/rest/spread parameters, array/object destructuring, template literals, object shorthand
- [x] `class` / `extends` / `super` / `static`
- [x] `for-of` / `for-in` iteration
- [x] `RegExp` backed by `GLib.Regex` (incl. capture groups `(...)`, `(?:...)`, alternation `|`)
- [x] `Map` & `Set` backed by `GLib.HashTable`
- [x] `Promise` & microtask job queue (§8.4, §25.4) + `async` / `await` (ES2017)
- [ ] `Symbol` primitive & well-known symbols (`Symbol.iterator`, `Symbol.toPrimitive`)

### Milestone 4 — Full Compatibility Extensions (§14.4, §15.2, §20.3, §22.2, §24.1, §26) — Core Done
- [x] Generators (`function*` / `yield`, two-way `.next(val)`)
- [x] ES Modules (`import` / `export` / `export default`)
- [x] `Date` backed by `GLib.DateTime` (`now`, UTC getters, `toISOString`)
- [x] `ArrayBuffer` & `TypedArray` (`Uint8Array`, `Int32Array`, `Float64Array` using `GLib.Math.dbl_bits` / `bits_to_dbl`)
- [x] `Proxy` & `Reflect` (`get`, `set`, `has`, `apply`, `ownKeys`, `construct`)
- [x] CLI (`--test`, `-e`, `<file.js>`, `--repl` / `-i`) & QEMU regression suite (`46 passed, 0 failed` in `run_tests.sh`)

---

## 4. Remaining Gaps for Complete ES7 Compliance

1. **Runtime & Syntax Edge Cases:**
   - `Symbol` type and `Symbol.iterator` protocol dispatch
   - `try { ... } finally { ... }` blocks and labeled `break`/`continue`
   - `var` function-level hoisting, `let`/`const` TDZ runtime checks, and `arguments` object in non-arrow functions
   - `Object.defineProperty`, getters/setters (`get`/`set`), and property descriptor flags enforcement
   - RegExp literals (`/pattern/flags`) in `lexer.plan` (currently constructed via `new RegExp(pattern, flags)`)
   - `delete obj.prop`, `eval()`, `Function()` constructor, `yield*`
2. **Additional Built-in Methods & Host Timers:**
   - `Array.prototype.splice`, `sort`, `reduceRight`, `lastIndexOf`
   - `String.prototype.replace` with `RegExp` + `g` flag, `encodeURI*`/`decodeURI*`
   - `WeakMap`, `WeakSet`, `DataView`, and remaining TypedArray widths (`Int8`, `Uint16`, `Uint32`, `Float32`)
   - `Date.parse()` and local-timezone getters
   - `setTimeout` / `setInterval` backed by `GLib.MainLoop` / `GLib.Timeout`
   - `Error.stack` trace capture
