# El dialecto `planc`: catálogo de capacidades

Referencia de lo que el compilador acepta, lo que rechaza y cómo se comporta en
ejecución. Todo lo marcado como soportado tiene un caso en `planc/tests/`; el
nombre del test va entre paréntesis para poder verificarlo.

`planc` compila un subconjunto **seguro y sin interoperabilidad con C** de Vala
0.56 a x86-64 (`--target=planetos`, `--target=windows`, `--target=spirv`). Cada
decisión de semántica se midió contra `valac` 0.56.19 antes de implementarla, y
las divergencias deliberadas están listadas en la sección 5.

---

## 1. Modelo de ejecución y ABI

`planc` no usa el ABI de C. Su unidad de medida es el **slot de 8 bytes**:

| Concepto | Regla |
|---|---|
| `int`, `uint`, `int64`, `bool`, `char`, punteros, referencias | 1 slot (8 B) |
| `float`/`double` | 1 slot, en registro XMM |
| `enum` | 1 slot; admite conversión a/desde `int` |
| `struct` | `8 * slots` bytes, campos en orden de declaración (`[Packed]`: POD empaquetado a ancho natural, almacenamiento redondeado a múltiplos de 8 B) |
| `sizeof (T)` / `sizeof (expr)` | devuelve el tamaño de **almacenamiento** en este ABI (`sizeof (int)` = 8, `sizeof (uint8)` = 8; para `[Packed]` es `align8 (packed_size (T))`) |
| `packed_size (T)` / `packed_size (expr)` | devuelve el tamaño de la **imagen empaquetada** para tipos POD (`packed_size (uint8)` = 1, `packed_size (PackedHdr)` = 7); error de compilación en tipos con referencias. Nota: `sizeof (uint8)` es 8, pero un campo `uint8` dentro de `[Packed]` ocupa 1 B (`packed_size`) |
| `uint8`/`int8` | arrays *byte-view*: 1 byte por elemento |
| `uint16`/`int16` | arrays empaquetados: 2 bytes por elemento |

Por eso `sizeof` de `planc` no sirve para calcular buffers de C: para datos
binarios hay que usar los arrays `uint8[]` y las vistas de bytes (sección 6).

### Objetos y memoria

Cada bloque del heap lleva cabecera de 16 B: `refcount` (`+0`), `kind` (`+4`),
clase de tamaño (`+5`), `magic 0x504C` (`+6`), longitud o vtable (`+8`), y
páginas reservadas para bloques grandes (`+12`). Los datos empiezan en `+16`.
El detalle completo, con las reglas de `unowned`/`weak`, los estados envenenado y
*dying*, `--debug-memory` y las arenas, está en
[memory-safety.md](memory-safety.md).

---

## 2. Léxico y preprocesador

| Capacidad | Notas | Test |
|---|---|---|
| Comentarios `//`, `/* */` | los anidados no se permiten (igual que valac) | — |
| `#if` / `#elif` / `#else` / `#endif` | por líneas, consciente de strings y comentarios; define `PLANC` y `VALA_0_<n>`; `-D NAME` | `preproc` |
| `#error` / `#warning` | se respetan | `preproc` |
| Literales de escape (`\n`, `\xNN`, `\u`, `\U`) | UTF-8 nativo | `escapes`, `char_escapes`, `utf8` |
| Cadenas verbatim `"""…"""` | sin escapes ni dedent | `string_slice_literals` |
| Interpolación `@"$(expr)"` | imprime/compone con `print` y concatenación | `template_print`, `template_value` |
| Identificadores escapados `@class` | permiten usar palabras reservadas | `escaped_ident` |
| Identificadores Unicode (`café`) | **no**: valac tampoco los acepta | `invalid/keyword_as_name` |

---

## 3. Tipos y expresiones

| Área | Soportado | Test |
|---|---|---|
| Enteros `int`, `int8…64`, `uint8…64`, `uintptr` | aritmética, *divmod*, *shifts*, bit a bit, promociones | `unsigned_ints`, `bitwise`, `divmod`, `uintptr_ptr` |
| Coma flotante `float`/`double` | intrínsecos y comparaciones | `float_double`, `math_int_fp_intrinsics` |
| `bool` | `&&`, `\|\|`, `!`, cortocircuito | `bool_type`, `shortcircuit`, `not_operator` |
| `char` / `unichar` | métodos de carácter, UTF-8 | `char_methods`, `unichar_and_chunk` |
| `string` | concatenación, `==`/`!=` por contenido, `length`, indexación (solo lectura), slicing, literales | `string_*` (varios) |
| `string?` + *narrowing* | `!= null` estrecha el tipo | `nullable_narrowing` |
| Asignación a índice de string | **no** (inmutable) | `invalid/string_index_assign` |
| Arrays 1D `T[]` | `new T[n]`, `.length`, indexación con *bounds check*, literales | `array_int`, `array_string`, `slice_*` |
| Arrays `uint8[]`/`int8[]`/`uint16[]`/`int16[]` | 1 o 2 B por elemento, base de los datos binarios | `packed_arrays`, `bce_loops`, `byte_arrays_and_stdlib` |
| `in (array)` y `in (string)` | evaluación única, `NaN` nunca coincide | `in_operator` |
| `arr.resize (n)`, `arr.move (src, dst, len)` | guards de signo/overflow, receptor *lvalue*, no sobre `[Compact]` ni structs | `array_resize_move` |
| Arrays 2D `T[,]` / `new T[r,c]` / `a[i,j]` / `a.length[d]` | **jagged** (`T[][]`): filas independientes, bounds por dimensión | `multidim_2d` |
| `?.` (*null-conditional*) | receptor no poseído, rechaza struct y `?.resize` | `null_cond_operator` |
| `?:` y `??` | ternario y *coalesce* | `ternary_coalesce` |
| Casts `(T)`, `as`, `is` | conversión de tipos y comprobación dinámica | `null_and_cast`, `object_root` |
| `sizeof`, `assert`, `exit (n)` | `exit` exige entero | `sizeof`, `exit_code`, `exit_expr` |
| `print` | **exige** `string` o plantilla | `hello`, `invalid/print_needs_string` |
| `(fmt).printf (args)` | formato **literal** (se analiza al compilar): `%d %i %u %x %X %c %s %f %g %e %p %%`, flags `-`/`0`, ancho y `.precisión` (enteros); modificadores `l/ll/h/hh/z` ignorados (todo entero es 64 bits); formato dinámico, `+`/espacio/`#`, `%o`, precisión en `%s`/`%f` se **rechazan** | `printf_format`, `invalid/printf_dynamic_format`, `invalid/printf_arg_count`, `invalid/printf_arg_type`, `invalid/printf_unsupported_conv` |
| `main` | `int main ()` sin parámetros; no `string` | `invalid/main_with_params`, `invalid/string_main` |

---

## 4. Sentencias y control de flujo

`if`/`else`, `while`, `do … while`, `for (…)`, `foreach` sobre arrays y sobre
tipos con `iterator ()`, `break`, `continue`, `return` en mitad de bucle,
`switch` con `case a, b:` apilados, `fallthrough`, `lock (expr) { }` (spinlock no
recursivo) y `using` de namespace.

Tests: `if_else`, `while_loop`, `do_while`, `for_break_continue`, `foreach_array`,
`foreach_iterable`, `switch_stmt`, `case_list`, `fallthrough`, `lock_stmt`,
`using_namespace_qualified`.

---

## 5. Objetos, interfaces y structs

| Construcción | Estado | Test |
|---|---|---|
| `class` con campos, métodos, constructores, `this`, `new` | soportado | `class_basic` |
| Herencia, `virtual`/`override`, `abstract` | soportado; heredar de `sealed` es error | `class_inheritance`, `bad_override`, `instantiate_abstract`, `sealed_inherited` |
| Propiedades (auto y con cuerpo), campos + getter | soportado | `properties_and_initializers`, `field_and_getter` |
| Indexadores `T this[I i]` | **extensión de planc** (valac no tiene sintaxis) | `indexer` |
| `static` campos y métodos | campo estático = global `Clase.campo` | `static_fields` |
| Destructor `~Clase ()` + ARC | se ejecuta al llegar el refcount a 0 | `class_dtor_arc`, `refcount_loop` |
| `Object` como raíz universal | toda clase sin base deriva de `Object` (divergencia, sección 6) | `object_root` |
| Interfaces: métodos, propiedades, señales, `static`, defaults | soportado | `interfaces`, `iface_property`, `iface_signals`, `iface_static`, `iface_default_sibling` |
| Señales de clase: `signal`, `.connect`, `.disconnect`, handler por defecto | soportado | `signals` |
| `[Compact]` | clase sin vtable ni destructor, `free ()` manual | `compact_manual`, `compact_nested` |
| `struct` | valor: copia en asignación, paso y retorno; campos anidados; campos `string`; dentro de `[Compact]` | `struct_type` |
| Arrays de `struct` (`P[]`, slab contiguo con stride) | un solo bloque de `n * stride` bytes, cero-inicializado; `arr[i].campo` es un *lvalue*, `P a = arr[i]` copia, `ref arr[i]` alcanza el slab, `foreach` copia el elemento; solo structs **POD** | `struct_array`, `bounds/struct_array_oob`, `invalid/struct_array_ref_field`, `invalid/struct_array_resize` |
| `union` | se parsea; los arrays de delegates se rechazan con diagnóstico | `struct_union_delegate_arrays`, `invalid/delegate_array_unsupported` |
| `enum` (+ conversión con `int`) | soportado | `enum_type` |
| Delegates y lambdas | capturas, `weak`, tipos anidados; la captura de un local es **por copia** (sección 7) | `delegates_and_lambdas`, `nullable_delegate`, `invalid/lambda_writes_captured_local` |
| Genéricos: clases, métodos, funciones, interfaces | monomorfización por lista de argumentos; inferencia desde `T`/`T[]`; tope anti-DoS | `generics_and_array`, `generic_methods`, `generic_interfaces` |
| Namespaces y tipos hacia delante | soportado | `namespaces_and_forward_types` |
| Campo de la clase con el mismo nombre que un global | el campo gana (lectura, escritura y escritura indexada), como en Vala estándar | `field_shadows_global` |

### `struct` en arrays (slab contiguo)

`T[]` con `T` struct es **un solo bloque** de `16 + n * stride` bytes, con
`stride = 8 * slots del struct`:

* el header guarda `n` como número de elementos, así que `.length` y el
  *bounds check* (`indice < n`) no cambian;
* `arr[i]` calcula la dirección del elemento (`i * stride`); en x86 `lea` solo
  escala por 1/2/4/8, así que cualquier otro stride multiplica el índice antes
  (`imul`) y luego suma;
* `P a = arr[i]` y `f (arr[i])` copian los slots a un temporal de pila: el valor
  nunca aliasa el slab;
* `arr[i].campo = v`, `ref arr[i]` y `arr[i]++` operan sobre el elemento real;
* `foreach (var p in arr)` copia el elemento en cada iteración;
* el bloque llega **cero-inicializado** (clases recicladas y bloques grandes se
  limpian al asignar, y las páginas nuevas vienen a cero del kernel).

Restricciones, por seguridad del runtime:

* solo structs **POD**: un struct con campos de referencia (`string`, arrays,
  clases) se rechaza, porque el bloque se libera sin recorrer elementos;
* `resize` y `move` se rechazan sobre arrays de structs (moverían elementos
  inline sin refcount);
* `in` se rechaza (los structs no tienen `==`);
* 2D (`P[,]`, `P[][]`) sigue rechazado.

Límites que quedan: no hay campo array de tamaño fijo dentro de un struct
(`int16 lumps[8]`), y `&local` sigue prohibido, así que un struct no puede
direccionarse ni escapar de su ámbito.
* Un struct **POD** puede copiarse en crudo; uno con campos `string`/array
  necesita las rutinas de ref/unref (las tiene en asignación, no en `memcpy`).

### Arrays empaquetados (1 y 2 bytes por elemento)

`uint8[]`, `int8[]`, `char[]` y `uchar[]` guardan **1 byte por elemento**;
`uint16[]`, `int16[]`, `ushort[]` y `short[]` guardan **2 bytes** (el resto de
los arrays usa un slot de 8 B, y un array de structs `8 * slots`). Medido con
`--trace-alloc`: `new uint8[1000000]` reserva 1 000 000 B, `new int16[1000000]`
reserva 2 000 000 B, `new int[1000000]` reserva 8 000 000 B, y lo mismo vale para
los literales (`new uint8[] { … }`) y para `string.data`.

Las reglas que hacen segura esa representación:

* `.length` y el *bounds check* cuentan **elementos**, no bytes; la dirección del
  elemento es `data + i * stride` (escala 1 para 1 B, escala 2 para 2 B) y la
  lectura es `movzx`/`movsx` de 8 o 16 bits según el tipo (con signo para
  `int8`/`int16`), la escritura es un `mov` de 8 o 16 bits;
* el ancho sale del **tipo declarado** en todos los sitios que pueden nombrar un
  array: parámetros, locales, `new T[n]`, resultado de una llamada, filas de un
  array 2D y los literales; un array empaquetado no puede pasarse a un parámetro
  `T[]` de otro ancho sin conversión explícita;
* no se puede tomar dirección de un elemento (`&a[i]` es error duro, y `ref`/`out`
  de un elemento empaquetado también, igual que `a[i] += v` sobre elemento
  empaquetado en `-O2`): un puntero a 1 o 2 bytes no puede representarse como un
  array de 8 B por elemento;
* `resize`/`move`/`in`/`foreach`/`++` funcionan sobre arrays empaquetados porque
  son escalares;
* un array de structs **no** puede contener campos array empaquetados inline (no
  hay campos array de tamaño fijo), así que no hay mezcla de strides.

El backend de `-O2` (asignador de registros) soporta elementos de 1 y 2 bytes en
las cargas/almacenes indexados (`a[i]`, `a[i] = v`, `a[i]++`) y en `new T[n]`;
cualquier otra forma (un array empaquetado con `resize`, `move`, `foreach`, o un
layout que el asignador no sabe deducir) hace que la función caiga al backend de
AST, que implementa el empaquetado completo.

---

## 6. Diferencias deliberadas con Vala estándar

| Regla | Motivo | Alternativa |
|---|---|---|
| `&local` es error duro ("use `ref` or a class/array slot") | una dirección de pila muere con el frame y el frame se reutiliza: sería corrupción silenciosa | `ref`/`out`, campo de clase, elemento de array, o dejar ese struct como objeto de heap |
| `[Packed]` exige POD estricto (sin `string`, clase, array, delegate ni `Error`) y rechaza `ref`/`out` sobre campos `< 8` B | evita ARC roto con offsets no alineados y punteros a campos estrechos | struct normal para campos con dueño; paso por valor o campo de 8 B para `ref`/`out` |
| `[AsmBody]` solo en `stdlib/`, `kernel/`, `planetrt/` y `.hlib` | el asm no se puede auditar en código de usuario | helpers en la stdlib (`Planet.Unsafe`, `Simd`, kernels de `mathlib`) |
| `--strict-ownership` / `--no-strict-ownership` (**activo por defecto**) | `unowned` no puede nacer de un temporal ni rebindearse a uno; los `ref`/`out` hacia parámetros owned no pueden recibir valores prestados; no se permite asignar `this`/borrows a campos fuertes (salvo `weak`) ni escapar un borrow local (`--no-strict-ownership` lo desactiva) | elimina UAF y dobles `free` evadibles desde código normal | copia con ownership propio o parámetro `out unowned` |
| `--debug-memory`: bloques que nunca se reciclan, relleno `0xDD` y `__planc_check_ref` en cada desreferencia | convierte UAF silencioso en panic localizado | — |
| `[Compact]` no tiene destructor | no hay vtable donde engancharlo | no metas campos con dueño dentro de un `[Compact]`; usa una `class` |
| `resize`/`move` no admiten `[Compact]` ni structs | reciclar el bloque de elementos dejaría referencias colgando o copias a medias | arrays de tipos escalares/referencia, o reasignar |
| Sin `.vapi`, `--pkg`, `[CCode]`, `typeof` | decisión de diseño: el dialecto es el lenguaje, no los bindings | `--import-lib`/`--library-dir` con `.dlib`/`.hlib` propias |
| `Object` es la base implícita de toda clase | permite `Object o = cualquierCosa` sin declarar la base | ninguno: es una comodidad, no rompe semántica (`is`/`as`/`==` idénticos) |
| Visibilidad `private`/`protected`/`internal` (**aplica por defecto**) | `--enforce-visibility` está activo por defecto (`--no-enforce-visibility` la desactiva y `--strict-visibility` la reduce a aviso) | impone encapsulación real desde la compilación | usar `public`/`internal` (módulo) o `--no-enforce-visibility` |
| Verificación estática de rangos y `--strict-bounds` | por defecto rechaza en compilación índices negativos constantes, accesos `>= len` probables y errores *off-by-one* (`i <= arr.length`); `--strict-bounds` exige prueba estática de todo acceso indexado fuera de `!` o `try` | detecta desbordamientos evidentes antes de ejecutar; dentro de `!` los fallos en runtime devuelven error ligero (`err_prop_slot = 1`) en lugar de *panic* | guardas `if`, `requires (...)`, bucle `for` canónico o bloque `try` / función `!` |
| `new string[n]` rellena cada hueco con `""`, no con `null` | un array de `string` no admitidos como nulos evita el `NullPointerError` a mitad de un literal o de un `.length` | declarar el array como `string?[]` si de verdad hacen falta huecos nulos; el idioma C de tabla terminada en `NULL` no se traduce solo |
| `#pragma`/`#line`, `typeof`, `[NoReturn]`, `[SimpleType]`, `[PointerType]` | aceptados e inertes o no implementados | — |

Otras divergencias medidas y por qué no se implementan (comentario anidado,
identificadores Unicode, `foreach` sobre `string`) están en
[slice-50-dialect-gaps.md](slice-50-dialect-gaps.md).

---

## 7. Memoria y concurrencia

| Área | Capacidad | Test |
|---|---|---|
| Ownership | `unowned`, `weak`, `ref`, `out`, ARC por refcount, `--check-leaks` | `unowned_ownership`, `weak_refs`, `out_ref_params`, `check_leaks_*` |
| Punteros | `void*`, `uintptr`, `C2VPtr`, `poke`/`peek` acotados a la stdlib (`Planet.Unsafe`) | `safe_pointers`, `uintptr_ptr` |
| Arenas seguras | `ArenaHandle` (offset + longitud + generación) en [stdlib/glib/arena.plan](../../stdlib/glib/arena.plan) | `safe_ext/arena`, `arena_stale`, `goose_arena_escape` |
| SIMD | `popcount`, `sum_u8`, `avg_u8` y kernels SSE4.1/AVX2/FMA3 privados | `safe_ext/simd`, `math_int_fp_intrinsics` |
| `async`/`yield` | `Async.run ()`, `Async.run_parallel (n)`, máquinas de estado en heap | `async_goroutines` |
| Canales y cerrojos | `Channel<T>`, `Mutex`, `lock`, hilos `GLib.Thread` → `SYS_THREAD_SPAWN` en PlanetOS | `channels_and_mutex`, `lock_stmt` |
| Errores | `errordomain`, `throw`, `throws`, `try`/`catch`; dominio desconocido y error no capturado son error de compilación | `error_handling`, `invalid/catch_unknown_domain`, `invalid/unhandled_error` |
| Captura en lambdas | un local de tipo valor se captura **por copia**; escribir ese local en cualquier punto posterior a la lambda (dentro o fuera de ella) es error de compilación | `delegates_and_lambdas`, `invalid/lambda_writes_captured_local` |

### Captura en lambdas

El entorno de una lambda es un bloque en heap con una entrada por captura:

* los tipos referencia (clases, strings, arrays) se capturan como referencia y se
  refcuentan, así que el objeto es el mismo que ve el creador;
* los tipos valor (`int`, `bool`, `float`/`double`) se copian al entorno **en el
  momento de crear la lambda**, igual que antes de esta revisión, pero ya no se
  puede compilar el caso que se rompía en silencio: si ese local se escribe
  después de la lambda (por el creador o por la propia lambda), `planc` lo
  rechaza con `lambda captures 'x' by value, but the enclosing function also
  writes it`. Escribir la copia no cambia el original, así que el programa
  «funcionaba» sin hacer nada.

Para compartir estado mutable con una lambda, escribe un **campo** o un
**global**, que es lo que hace el caso `capture_field` de
`delegates_and_lambdas`. Empaquetar el local en heap (`boxing`, como hace Vala)
haría que cada acceso a un local capturado pasara por un puntero; no está
implementado.

---

## 8. Modos de compilación

```
planc <fuentes.vala>… -o <salida> [flags]
```

| Flag | Efecto |
|---|---|
| `--target=planetos` | ELF64 de userland (`0x800000`..), syscalls `int 0x80`, runtime `planetrt` |
| `--target=windows` | PE/COFF para ejecutar en el host (lo usa la suite) |
| `--target=spirv` | compilador de shaders determinista (`frag_color`) |
| `--format=elf\|plan\|dlib` | binario, formato intermedio `plan`, o librería |
| `--import-lib=NAME`, `--import-dlib=PATH`, `--library-dir=DIR` | enlazar `.dlib`/`.hlib` |
| `--image-base=ADDR` | base de carga del ELF (en `--target=planetos` el ejecutable debe caber en `[0x800000, 0x1800000)`; `planc` lo rechaza si no) |
| `--freestanding`, `--nostdlib` | sin libc/host: kernel y `planetrt` |
| `--no-bounds-check`, `--no-null-check` | desactivan las comprobaciones (solo para benchmarks/tests del compilador) |
| `--check-leaks`, `--check-overflow` | instrumentación de fugas y de desbordamiento aritmético |
| `--debug-memory` | UAF: sin reciclado, relleno `0xDD`, `__planc_check_ref` |
| `--trace-alloc[=N]` | escribe `planc: alloc 0x<16 hex>` en stderr por cada reserva de N bytes o más (por defecto 1): localiza fugas y *churn* por tamaños |
| `--strict-ownership` / `--no-strict-ownership` | activa/desactiva las reglas de préstamos de la sección 6 (**activo por defecto**) |
| `--strict-bounds` | exige prueba estática `[0, arr.length)` en accesos indexados fuera de funciones `!` o `try` |
| `--strict-null`, `--strict-unused`, `--no-warn-unused` | rigor de nulos y de variables sin usar (las variables locales que empiezan por `_` y el descarte `_` quedan exentos) |
| `--strict-visibility`, `--enforce-visibility` / `--no-enforce-visibility` | aplican `private`/`internal`/`protected` (`--enforce-visibility` **activo por defecto**; `--strict-visibility` los emite como avisos) |
| `--allow-asm-anywhere`, `--no-asm` | excepción de asm / rechazo total de asm |
| `--dump-text` | volcado del texto generado |
| `--error-limit=N`, `--no-error-recovery` | control de la recuperación de errores |
| `--threads=N` | número de hilos para el preprocesado, el optimizador y el codegen; por defecto **4** (limitado por los núcleos). El paralelismo necesita el allocador por hilo, así que `--target=windows`, `.dlib`, `--freestanding` y PlanetOS van siempre monohilo, igual que un programa con funciones genéricas o tuplas. `--threads=1` es el más barato en CPU y el camino determinista (ver [slice 57](slice-57-threading.md)) |

Los niveles `-O0`, `-O1` y `-O2` comparten semántica. `-O1` optimiza el AST
(propagación de constantes, DCE, LICM recursivo con casts enteros, inlining de
AST con propagación de permisos de visibilidad y `[AlwaysInline]`, SRA) y la
eliminación de *bounds checks* de bucles `for`/`while` canónicos (`for (int i
= 0; i < a.length; i++)` y la forma con asignación en el `init`, siempre que el
cuerpo no modifique el array, ni con una llamada a un método sobre él); `-O2`
añade el asignador de registros ([puzzle_ra.vala](../../planc/src/puzzle_ra.vala)),
que ahora soporta además clases y objetos sin fugas (campos escalares,
métodos, constructores, chequeos de nulo y dispatch virtual), devirtualización
por CHA y especulativa (`VPTR_CMP_JMP_FALSE`), inlining en IR, *loop unswitching*,
promoción de campos escalares en bucles (`optimize_loop_fields`), `++`/`--`
escalar, cortocircuito de `||`/`&&`/`!`, fusión `!(a < b)`, rotación de
`while`/`loop`, aritmética nativa `uint32` con inmediatos `imm32`, escalares estrechos (`uint8`/`int8`/`uint16`/`int16`), `unowned`/`in`, `+=`/`-=` sobre arrays empaquetados, `switch`, `foreach`/`inverse_foreach` sobre arrays, rotación de bits `rol32`/`rol64`, shifts BMI2 (`shlx`/`sarx`/`shrx`), `SIMD_ARR_COPY`/`SIMD_ARR_FILL` (32 bytes AVX2), `SIMD_ARR_BINOP` (`uint8[]`/`int16[]`/`int32[]`), `SIMD_ARR_REDUCE` AVX2 (`uint8[]`/`int16[]`/`int32[]`/`int64[]`) y `SIMD_ARR_AXPY` AVX2.
Cuando una función usa características aún no soportadas en `PuzzleRA` (`float`/`double`, `throws`, `async`, `ref`/`out`, retorno de array o clase, o `resize`/`move` sobre un array local) cae automáticamente al backend de AST, que mantiene la semántica idéntica.

Lo que no puede diferir entre backends vive en dos módulos compartidos:
[elem_layout.plan](../../planc/src/elem_layout.plan) (tipo de elemento →
ancho, signo y empaquetado) y [effects.plan](../../planc/src/effects.plan)
(qué variables escribe un árbol, con la política de `ref`/`out` como parámetro).
Los backends y el optimizador aportan sólo la emisión y las reglas de admisión:
antes cada uno tenía su copia del mismo análisis y un hueco corregido en una
quedaba abierto en las demás.

### `resize` y los patrones de crecimiento

`a.resize (n)` **no reutiliza capacidad**: reserva un bloque nuevo, copia
`min (longitud anterior, n)` elementos y libera el viejo, siempre. Eso fija el
coste de cada llamada (~2,4 ns por elemento copiado en `-O2`) y hace que crecer
dentro de un bucle sea cuadrático si se pide el tamaño justo en cada vuelta.
Medido con `--target=windows`, por elemento escrito:

| Patrón | `int[]` (n = 3 000) | `uint8[]` (n = 4 000) |
|---|---|---|
| `new T[n]` de una vez | 14,9 ns | 9,7 ns |
| `resize` con capacidad duplicada (`cap *= 2`) | 29,3 ns | 14,3 ns |
| `resize (i + 1)` en cada vuelta | 14 215 ns | 4 014 ns |
| `resize` en una función auxiliar por vuelta | 13 794 ns | — |

Y una llamada de `resize` al **mismo** tamaño sobre un búfer de 64 KB cuesta
~157 µs (una reserva y una copia completa): nunca va en un camino caliente.
Orden de preferencia: dimensionar una vez (`new T[n]`), luego duplicar capacidad,
y evitar el crecimiento lineal.

### Diagnósticos de runtime

| Mensaje | Cuándo |
|---|---|
| `planc: panic: index out of bounds` | índice fuera de rango (por defecto activo) |
| `planc: panic: null pointer dereference` | desreferencia de `null` |
| `planc: panic: memory error (double free or corrupted block)` | `0xDEADDEAD`, `magic` roto, o resurrección de un objeto *dying* |
| `planc: panic: use after free or corrupted reference (debug memory)` | `--debug-memory` |
| `planc: panic: out of memory` | el asignador no consigue páginas |
| `planc: panic: integer overflow` | `--check-overflow` |
| `planc: panic: invalid class cast` | `as`/cast a una clase incompatible |
| `planc: panic: memory leak detected` | `--check-leaks` al terminar |

---

## 9. Verificación

```
planc/tests/run.sh          # suite completa (work dir temporal; KEEP=1 lo conserva)
```

Estado actual en host (`--target=windows`): **361 casos, 361 pasan, 0 fallan**.
Secciones (conteo de ficheros fuente):

| Sección | Qué prueba | Ficheros |
|---|---|---|
| `valid/` | compila, ejecuta y compara stdout/exit | 152 |
| `invalid/` | rechazo con diagnóstico posicionado | 97 |
| `bounds/` | panics de rango, tamaños negativos y overflow de `n*stride` | 16 |
| `visibility/` | `--strict-visibility` / `--enforce-visibility` | 5 |
| `safe_ext/` | arena y kernels SIMD | 3 |
| `ownership/` | asm confinado, escapes, `unowned`/`ref`/`out` | 11 |
| `debugmem/` | UAF de lectura y escritura, doble `free`, objeto *dying* | 5 |
| `check_leaks/`, `null_and_cast/`, `compact/`, `multifile/`, `dwarf/`, `-O1`, `-O2` | instrumentación e interoperabilidad | ejecutados en `run.sh` |

Convenciones: un caso `valid/` puede llevar un `.out` con la salida esperada; los
`invalid/` deben fallar en compilación; los `bounds/` y `debugmem/` deben abortar
con el panic declarado en su `.panic`; los tests que necesitan asm propio llevan
el marcador `*.allow_asm`.

El traductor C→Vala tiene su propia suite diferencial (compila con gcc y compara
la salida con la del Vala generado):

```
python tools/c2vala_tests/run.py    # 23 casos (algunos necesitan planc)
```

Reglas del traductor que importan al portar C:

* un `extern T x;` **dentro de una función** nombra al global: c2vala no crea un
  local que lo ensombrezca (el caso `extern_local`), porque en C ese `extern` es
  una redeclaración y en Vala un local nuevo valdría 0;
* `p = fila_de_array_2D + n` conserva el **alias**: se emite `T[] p = fila;` más
  `int _off_p = n;`, así que escribir por `p` toca el array (el caso
  `ptr_into_row`, que necesita planc porque los arrays *jagged* no existen en
  valac). Copiar la fila, que es lo que hacía antes, rompe cualquier pintado.
* `p = (byte *)vista + n`, donde `vista` es un puntero a un struct con *byte
  view* (el `T.at (buf, off)` que c2vala genera para los casts de bytes), se
  emite como **par** `(buf, off)`: `p = ((!) vista._c2v_data);` más
  `int _off_p = vista._off + n;`. Copiar la cola del búfer (lo que hacía antes)
  convertía cada post de un patch en una copia de todo el lump, es decir coste
  cuadrático. Lo mismo al re-basar la vista
  (`vista = (post_t *)((byte *)vista + vista->length + 4)` ahora es
  `new post_t.at (buf, vista._off + length + 4)`); es el caso `byte_view_alias`.
* `p->campo[i]` sobre un array *inline* de un struct leído de un búfer usa
  los accesores `campo_at`/`campo_set` de la clase de vista: la propiedad
  `campo` materializa todos los elementos que quedan en el búfer (el miembro
  flexible `patch_t.columnofs` copiaba el lump entero en cada acceso, 136 KB
  por columna). Los `get` que construyen el array se emiten con `owned get` para que valac también los acepte; el caso es
  `inline_array_member`.
* cualquier `p = buffer + i + j` cuyo destino ya lleva offset (un `uint8*` o
  `char*` local, tomado de un array local o de un global como `dest_screen` o
  `I_VideoBuffer`) se emite como par `(buffer, offset)`; copiar la cola del
  buffer duplicaba la pantalla en cada patch. Es el caso `byte_ptr_pair`.
* `memcpy`/`memmove` cuyos dos punteros vienen desplazados pasan a
  `c_memcpy_off`/`c_memmove_off`: los buffers y los offsets van por separado y
  no se corta ningun array antes de copiar.
* si el inicializador no se puede traducir, el array exterior queda con el
  tamaño declarado (escalares a cero) en vez de nulo, que es lo que C haría.

---

## 10. Huecos conocidos (orden de prioridad)

1. **Arrays de C con inicializador** (`c2vala`): los globales `T[]` sin
   inicializador, los miembros array de un struct y las dimensiones internas de un
   array multidimensional ya se asignan (ver §9 y el caso
   `c2vala_tests/cases/struct_array_members`). Lo que sigue sin cubrirse son los
   inicializadores de tablas de structs (`state_t states[] = {{...}}`) cuando el
   struct contiene una unión de punteros a función: el literal elige un delegado
   de 0 parámetros y las acciones de DOOM llevan 2.
2. **Arrays de delegates** (`Op[] ops = { f, g }`): no soportados. Un delegate
   guarda a la vez el código y el entorno de la clausura, que es una referencia:
   los elementos de un array no la retienen todavía, así que el compilador
   rechaza el array en vez de compilar una copia que se liberaría dos veces
   (`invalid/delegate_array_unsupported`). Los structs y uniones de
   `struct_union_delegate_arrays` sí funcionan, y los delegates sueltos también.
3. **Campos array de tamaño fijo** dentro de un struct: no hay sintaxis; `c2vala`
   los emite como `T[]` y los asigna en el constructor por defecto (con
   `this.campo`, porque un campo no ensombrece a un global homónimo dentro de un
   constructor).
4. **`--dump-text`/`typeof`/`.vapi`**: fuera de alcance por decisión, no por falta
   de tiempo.
