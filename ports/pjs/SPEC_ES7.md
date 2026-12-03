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
- [x] `Object` (`keys`, `values`, `entries`, `assign`, `create`, `defineProperty`, `getPrototypeOf`, `setPrototypeOf`, `hasOwnProperty`, `toString`)
- [x] `Function` (`Function(...)` constructor, `call`, `apply`, `bind`)
- [x] `Error`, `TypeError`, `RangeError`, `SyntaxError`, `ReferenceError`
- [x] `Array` (`isArray`, `push`, `pop`, `shift`, `unshift`, `slice`, `splice`, `sort`, `concat`, `join`, `reverse`, `indexOf`, `lastIndexOf`, `includes` §22.1.3.11, `forEach`, `map`, `filter`, `reduce`, `reduceRight`, `find`, `findIndex`, `some`, `every`)
- [x] `String` (incl. `replace` with `RegExp` + `g` flag & callback), `Number`, `Math` (`GLib.Math`), `JSON` (`parse` & `stringify`), `eval`, `encodeURI*`/`decodeURI*`, `parseInt`, `parseFloat`, `isNaN`, `isFinite`, `console.log`

### Milestone 3 — Modern ES6/ES7 Features (§12.2.5, §14.2, §14.5, §21.2, §23, §25.4) — Done
- [x] Arrow functions (`=>`), default/rest/spread parameters, array/object destructuring, template literals, object shorthand & computed keys
- [x] `class` / `extends` / `super` / `static`
- [x] `Symbol` & iterable protocol (`Symbol.iterator`, `Symbol.for`, `Symbol.keyFor`, `for-of`, `[...iter]`)
- [x] `RegExp` backed by `GLib.Regex` (incl. `/pattern/flags` literals, capture groups `(...)`, `(?:...)`, alternation `|`)
- [x] `Map`, `Set`, `WeakMap`, `WeakSet` backed by `GLib.HashTable`
- [x] `Promise`, microtask job queue (§8.4, §25.4), `setTimeout` / `clearTimeout`, and `async` / `await` (ES2017)

### Milestone 4 — Full Compatibility Extensions (§14.4, §15.2, §20.3, §22.2, §24.1, §26) — Core Done
- [x] Generators (`function*` / `yield`, `yield*`, `.next(val)`, `.return()`, `.throw()`)
- [x] ES Modules (`import` / `export` / `export default`)
- [x] `Date` backed by `GLib.DateTime` (`now`, UTC getters, `toISOString`)
- [x] `ArrayBuffer`, `DataView`, & `TypedArray` (`Int8Array`, `Uint8Array`, `Uint16Array`, `Int32Array`, `Uint32Array`, `Float64Array` using `GLib.Math.dbl_bits` / `bits_to_dbl`)
- [x] `Proxy` & `Reflect` (`get`, `set`, `has`, `apply`, `ownKeys`, `construct`)
- [x] `try / catch / finally`, labeled `break`/`continue`, `delete obj.prop`, `arguments`, getters/setters & `Object.defineProperty` (`writable`/`configurable`)
- [x] CLI (`--test`, `--test262`, `--test262-batch`, `-e`, `<file.js>`, `--repl` / `-i`) & QEMU suites (`64 passed` + `16 passed` in `run_tests.sh`)

### Milestone 5 — ES8 Complete & Practical ES2020 (ES2017–ES2020) — Done
- [x] **ES8 (ES2017):** `async` / `await`, `Object.values`, `Object.entries`, `Object.getOwnPropertyDescriptors`, `String.prototype.padStart` / `padEnd`, trailing commas in function parameters/calls
- [x] **ES2018–ES2019:** `Promise.prototype.finally`, `Object.fromEntries`, `Array.prototype.flat` / `flatMap`, `String.prototype.trimStart` / `trimEnd`, optional `catch {}` binding, object spread `{ ...a }` & rest `{ a, ...rest }`
- [x] **ES2020 (Practical):** Optional chaining `?.`, nullish coalescing `??`, `globalThis`, `Promise.allSettled`, `String.prototype.matchAll`, dynamic `import(spec)`
- [x] **`BigInt` (`stdlib/glib/bigint.plan` + PJS):** `GLib.BigInt` arbitrary-precision signed integer in `stdlib`, `123n`/`0x`/`0b`/`0o` literals, `BigInt()`, `BigInt.asIntN`/`asUintN`, `BigInt.prototype.toString(radix)`, full arithmetic/bitwise/comparison ops, `TypeError` on Number mixing

---

## 4. Remaining Gaps — Completed

All previously listed gaps have been implemented:
- [x] `var` function-level hoisting and `let`/`const` TDZ `ReferenceError` runtime checks
- [x] `Float32Array` (IEEE-754 binary32 TypedArray)
- [x] `Date.parse()`, `Date.UTC()`, `new Date(isoString)`, and local-timezone getters (`getFullYear`, `getMonth`, `getDate`, `getDay`, `getHours`, `getMinutes`, `getSeconds`, `getMilliseconds`, `getTimezoneOffset`)
- [x] `setInterval` / `clearInterval`
- [x] `Error.stack` trace capture (`call_stack` frame formatting)
