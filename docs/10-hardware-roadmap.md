# 10 — Hardware roadmap (de QEMU al equipo real)

Status: **propuesta**. Este documento fija el orden de trabajo para que
PlanetOS deje de depender del hardware que QEMU le fabrica y arranque en un
equipo físico. No cambia ningún invariante de [README §2](../README.md#2-invariants);
las tensiones que aparecen se resuelven con decisiones nuevas (D-16…D-19), no
reinterpretando los existentes.

## 1. Objetivo y criterio de cierre

Objetivo del ciclo completo: **una imagen USB que arranque por UEFI, muestre su
consola por framebuffer, detecte la RAM y el disco real, monte un sistema de
archivos, acepte teclado USB y llegue al shell; `exit` apaga por ACPI**, sin
`-kernel`, sin virtio, sin BGA y sin asumir 1 GiB de RAM contigua.

Cada fase se considera cerrada cuando su criterio de aceptación (§4–§10) pasa en
**QEMU con el modelo de dispositivo equivalente** y en el equipo de referencia
de §14. La regla de [06](06-verification.md) sigue vigente: lo que no se mide no
existe. R-22 ya avisa de que QEMU oculta fallos de hardware, así que ninguna
fase se cierra solo en emulador.

## 2. Orden de prioridad

| # | Fase | Por qué en este lugar | Depende de |
|---|---|---|---|
| 0 | **Habilitadores de observación** (bootloader UEFI, consola por framebuffer, ACPI mínimo, verificación de CPU) | No es producto: sin ver la salida y sin poder leer `RSDP` no se puede depurar ninguna otra fase en un portátil sin COM1 | — |
| 1 | **Mapa de memoria completo y fin del supuesto de RAM contigua** | Todo lo demás asigna memoria: drivers, módulos, superficies. Si el `Pmm` miente sobre la memoria, cada fase posterior falla de forma intermitente | F0 |
| 2 | **Bloque: AHCI/NVMe + tablas de particiones** | Sin disco no hay sistema instalable ni swap de módulos; el arranque real necesita leer la partición que eligió el firmware | F1 |
| 3 | **USB: xHCI + HID + MSC y FAT32/exFAT** | Un portátil no tiene PS/2 real ni ATA en modo IDE. FAT32 hace falta igual para montar el ESP del firmware | F1, F2 (MSC reutiliza la capa de bloque) |
| 4 | **Carga de drivers y actualización del kernel sin reinicio** | Requiere memoria virtual propia (F1), almacenamiento para módulos (F2) y arranque de APs para quiesce/IPI | F1, F2 |
| 5 | **Gráficos** | El compositor ya es software: solo cambia el destino de scanout. La aceleración real es un proyecto propio | F1, F2 |
| 6 | **Sonido** | Última por dependencia: necesita DMA validado, timers y, si es USB Audio, F3 | F1, F2, F3 |

El orden 1→2→3→4→5→6 es el pedido y además el que evita retrabajo: F1 reubica
las ventanas de VA que F2–F6 van a usar; F2 da la capa de bloque que F3
extiende; F4 necesita F1 para mapear texto de módulo y F2 para leerlo.

**Premisa de CPU:** se asume **x86-64-v3** (AVX2, BMI1/2, FMA, MOVBE, `ABM`).
Eso convierte el uso de AVX2 en `Fb.copy_fast` y `mathlib.dlib` en una decisión
válida, no en un bug; lo que sigue faltando es **verificar** el nivel al arrancar
y negarse con un mensaje claro en vez de morir con `#UD` (HW-04). Consecuencia
de la premisa: los equipos anteriores a Haswell/Excavator quedan fuera de
soporte (D-20, R-47).

## 3. Punto de partida: las suposiciones que bloquean

| Suposición | Dónde vive | Qué rompe en hardware real |
|---|---|---|
| `mem_upper` de Multiboot1, sin mapa | `Pmm.init` ([kernel/pmm.vala](../kernel/pmm.vala)) | Ignora huecos (`0xC0000000..0x100000000`), MMIO y regiones de firmware |
| Tope de 1 GiB (`MAX_BYTES`) | [kernel/pmm.vala](../kernel/pmm.vala) | La metadata es 2 bytes por marco en una ventana fija: 64 GiB pedirían 32 MiB de bitmap |
| RAM contigua desde `RESERVED_END` | `Pmm.add_free_range`, `reserve_arena` | Un mapa E820 real tiene 5–15 huecos; la arena de 32 MiB puede no existir |
| Ventana baja fija `0x100000…` | [kernel/layout.vala](../kernel/layout.vala) | No está reservada en el mapa: el firmware puede usar esa zona |
| Mapa identidad de 1 GiB | [planetrt/boot_mb2.vala](../planetrt/boot_mb2.vala) | RAM por encima de 1 GiB inalcanzable; `MAX_SPLIT_ADDR` = 1 GiB en `Vmm` |
| Ventana compartida en `0x30000000` | `KernelLayout.SHARED_WINDOW_BASE` | Cae dentro del mapa identidad y dentro de la RAM física de cualquier equipo con ≥ 768 MiB |
| MMIO solo en `0xC0000000..0xFFFFFFFF` | `Vmm.map_mmio_2m` (exige `PDPT[3]`) | Un BAR de 64 bits por encima de 4 GiB no se puede mapear |
| Framebuffer = BGA/Bochs en PD3 | [kernel/fb.vala](../kernel/fb.vala) | No hay BGA; el firmware entrega el framebuffer por GOP/VBE con *pitch* propio |
| AVX2 incondicional en `Fb.copy_fast`, sin comprobar `CPUID` | [kernel/fb.vala](../kernel/fb.vala) | Válido con x86-64-v3, pero una CPU menor muere con `#UD` en lugar de negarse con un mensaje (HW-04) |
| PIC 8259 + PIT 100 Hz | [kernel/cpu.vala](../kernel/cpu.vala) | Sin MadT/IOAPIC el enrutado real de IRQ es distinto; los MSI usan `0xFEE00000` fijo |
| ATA PIO en `0x1F0` | [kernel/ata.vala](../kernel/ata.vala) | Un portátil expone AHCI o NVMe; el modo IDE está en desuso |
| XFS en el LBA 0 del disco | [kernel/xfs.vala](../kernel/xfs.vala), [tools/mkdisk.py](../tools/mkdisk.py) | El disco real tiene GPT; el superbloque no está en el byte 0 |
| PCI por `0xCF8`, bus 0, `dev 0..31` | `fb.vala`, `virtio_*.vala` | Sin ECAM no se ven dispositivos detrás de puentes ni en bus > 0, y no se recorren funciones |
| PS/2 como única entrada | [kernel/keyboard.vala](../kernel/keyboard.vala) | Teclado USB y touchpad I2C no pasan por el i8042 |
| `exit` termina con `hlt` | [kernel/syscall.vala](../kernel/syscall.vala) | No hay S5 ni reset ACPI |
| Logs solo por COM1 | [planetrt/serial.vala](../planetrt/serial.vala) | Un portátil no tiene puerto serie |

> [docs/04-kernel.md](04-kernel.md) describe Limine, higher-half, ACPI/IOAPIC y
> un mapa de memoria completo; el código real no hace nada de eso. Para esta
> hoja de ruta manda el código: 04 se corrige a medida que cada fase aterriza.

## 4. Fase 0 — habilitadores de observación

No agrega funcionalidad al sistema; hace medibles las fases siguientes.

1. **Medio arrancable.** Multiboot2 vía Limine (UEFI + BIOS), más `-kernel`
   intacto para no romper `tests/qemu.py`: `planc --boot=limine` (entrada
   `_start`, imagen ≥ `0xffffffff80000000`), `.data` en `[AsmBody]` para el
   bloque de peticiones, `tools/mkfat32.py` para el ESP y `run-uefi.ps1` para
   arrancarlo con OVMF.
2. **Consola por framebuffer desde la primera línea.** `print`, `panic` y `Klog`
   escriben en el framebuffer del bootloader usando el rasterizador que ya
   existe ([kernel/console_font.vala](../kernel/console_font.vala)); la salida
   por COM1 queda como canal secundario si hay UART.
3. **ACPI mínimo:** `RSDP` → `XSDT` → `FADT` (reset/S5), `MADT` (LAPIC/IOAPIC),
   `MCFG` (ECAM), `HPET`. Se necesita en F1 (reservar tablas), F2 (rutear IRQ) y
   F4 (hotplug).
4. **Verificación de CPU (x86-64-v3).** Comprobar `CPUID` (AVX2, BMI1/2, FMA,
   MOVBE, `ABM`) antes de ejecutar código vectorial y, si falta algo, imprimir
   el modelo y el nivel detectado y detenerse. `Fb.copy_fast` y `mathlib.dlib`
   pueden usar AVX2 sin ramas; lo que no puede faltar es el diagnóstico.
5. **Log persistente:** volcar `Klog` a un archivo (ESP o partición de datos) en
   `panic`, para diagnosticar reinicios.

**Aceptación.** La imagen arranca por UEFI en OVMF y en el equipo real, imprime
version + resumen de ACPI por el framebuffer, y `panic` deja rastro legible sin
COM1.

### 4.1 Estado de implementación

| Ítem | Estado | Verificación |
|---|---|---|
| 4. Verificación de CPU (HW-04) | **hecho y verificado en QEMU**: `Hal.report_cpu_level` imprime `cpu:v3=…` en serial y pantalla, y el kernel se detiene con diagnóstico si falta algo | `-cpu max` → `cpu:v3=1 …` y arranque completo (exit 1 de `isa-debug-exit`); `-cpu Nehalem` → `cpu:v3=0 …` + `cpu:unsupported … (D-20); halting` y parada sin `#UD`; con `-kernel` y por UEFI; caso `cpu` en `tests/cases/` |
| 1. Medio arrancable UEFI | **hecho y verificado**: `planc --boot=limine` enlaza el kernel en la mitad alta, [planetrt/boot_limine.vala](../planetrt/boot_limine.vala) es la entrada de 64 bits, [tools/mkfat32.py](../tools/mkfat32.py) arma el ESP y [run-uefi.ps1](../run-uefi.ps1) arranca con OVMF | `.\run-uefi.ps1` llega a `kernel:ok` con `exit=1`; el camino Multiboot1 sigue verde (mismo `cpu:v3=1`, `acpi:ok=1`, `kernel:ok`) |
| 2. Consola por framebuffer desde la primera línea | **hecho y verificado**: [kernel/fbcon.vala](../kernel/fbcon.vala) dibuja el mismo flujo de `print` en el framebuffer del firmware (fuente 10x20 ya existente, `pitch` real, scroll, ESC) y `__planet_console_write` lo llama tras COM1. Direcciones de 64 bits porque el framebuffer puede estar en identidad (<1 GiB), en la ventana MMIO o en el HHDM | `fbcon:ok=1 cols=128 rows=40 lit=168 hhdm=1` con `limine:fb=1280x800 pitch=5120`; el autotest cuenta píxeles encendidos, así que "dibujó algo" es un número |
| 3. ACPI mínimo | **hecho y verificado**: `kernel/acpi.vala` toma el RSDP del `rsdp_request` de Limine (UEFI no tiene EBDA) o lo busca en la EBDA y el área `0xE0000..0xFFFFF`, recorre XSDT/RSDT y publica FADT (`FACP`), MADT (`APIC`), MCFG, HPET, LAPIC, IOAPIC e ISOs. Direcciones de 64 bits: identidad bajo 1 GiB, HHDM por encima | `-M pc`: `acpi:ok=1 tables=4 … lapic_ok=1`; `-M q35`: `mcfg=1 ecam_ok=1`; **UEFI**: `acpi:ok=1 tables=6 fadt=1 madt=1 mcfg=1 hpet=1 ioapics=1 isos=5 lapic_ok=1 ecam_ok=1 reset_sup=1` |
| 5. Log persistente | pendiente: necesita ESP (F3) o partición (F2) | — |

### 4.2 Lo que costó arrancar por UEFI (medido)

La entrada Limine expuso cinco supuestos del camino Multiboot1; cada uno se vio
como un fallo concreto en QEMU:

1. **`lgdt` no recarga CS.** Limine entra con `CS=0x28` y `SS=0x30`, y el GDT
   propio ponía el TSS en `0x28`: el primer `iretq` de un IRQ fallaba con
   `#GP(0x28)`. El TSS pasa a `0x38` y `0x28`/`0x30` conservan copias
   código/datos para el bootloader.
2. **IDT con direcciones de 32 bits.** `addr_isr_*` devolvía `int`, así que en
   la mitad alta las puertas apuntaban a `0x0000000080000xxx`: el primer
   temporizador daba `#PF` y luego `#DF`. Ahora devuelven `uint64`.
3. **El “CR3 del kernel” no es una constante.** `Pmm` cambiaba a
   `KernelLayout.PAGE_TABLES` (0x100000) para zero/poison; bajo Limine ese PML4
   está vacío. `Vmm.capture_kernel_cr3 ()` guarda el CR3 real y el kernel
   compara contra `Vmm.kernel_cr3 ()`.
4. **IOAPIC heredado del firmware.** OVMF deja líneas enrutadas por IOAPIC;
   `Hal.mask_ioapics ()` enmascara las 24 entradas antes de `sti`.
5. **`MB_INFO` con basura.** Sin Multiboot1, `Pmm.init` leía un puntero
   inválido; la entrada Limine lo pone a 0.
6. **La dirección del framebuffer llega sesgada por el HHDM.** Limine devuelve
   `hhdm + phys` (medido: `fb_pa_mb` era `hhdm+0x80000000`), así que escribir en
   ella como si fuera física daba `#GP` de dirección no canónica. La entrada la
   normaliza restando el HHDM y `Fbcon` lo vuelve a aplicar (`hhdm=1`).
7. **Un fallo fatal se interrumpía por el timer.** `fault_dispatch` se quedaba
   en `hlt` con IF=1; el IRQ0 entraba y su `iretq` volvía sobre un stack que el
   stub ya había realineado, produciendo una tormenta de `nested fault`. Las
   dos salidas fatales apagan interrupciones antes de detenerse.

Dos límites de este hito, que pertenecen a F1:

- Las tablas ACPI se leen con direcciones de 64 bits: identidad por debajo
  de 1 GiB y HHDM por encima, y el RSDP se pide a Limine porque UEFI no tiene
  EBDA. Antes del arreglo el arranque UEFI informaba `acpi:ok=0 tables=0`.
- `Vmm.create_user_space` clona solo la ventana baja, no el PML4 del kernel:
  bajo Limine un proceso no tendría el kernel mapeado. Por eso el hito llega a
  `kernel:ok` pero no al shell.

Dos reglas que salieron de medir el parser:

- **`Acpi.init ()` va antes de `Vmm.init ()`**: el puntero de la EBDA vive en
  `0x40E`, dentro de la página 0, que `Vmm.init` desmapea a propósito. Llamarlo
  después produjo `#PF cr2=0x40e` en la primera prueba.
- **El parser ya no tiene techo de 1 GiB.** Antes solo leía hasta
  `IDENT_LIMIT` (el alcance del mapa identidad de la entrada); con `-m 2048M`
  las tablas quedan por encima (medido: RSDP en `0x7fb7e000`, en una región ACPI
  que el HHDM de Limine no cubre) y el kernel informaba `acpi:ok=0 …
  skipped=1` en vez de morir, porque `Acpi` comprueba el mapa antes de cada
  lectura (§5.8). El mapa directo propio de §5.9 lo resuelve: hoy esas mismas
  tablas se leen en identidad y el informe dice `acpi:ok=1 … high=1` (el campo
  `high` sustituye al viejo `hhdm` y significa "alguna tabla estaba por encima
  de 1 GiB").
- Las firmas en disco no son las siglas del documento: la tabla fija es
  **`FACP`** y la de APIC es **`APIC`** (`FADT`/`MADT` son los nombres en la
  especificación). Comparar contra `FADT`/`MADT` da `fadt=0 madt=0` con tablas
  presentes: fue el primer defecto medido.
- Resultados de referencia medidos (`-M <máquina>,accel=tcg`): `pc`/512M y
  `pc`/1G → `ok=1 tables=4 fadt=1 madt=1 mcfg=0 hpet=1 ioapics=1 isos=5
  lapic_ok=1`; `q35`/1G → `tables=5 mcfg=1 ecam_ok=1 reset_sup=1`;
  `pc`/8G → `acpi:ok=0 tables=0` (tablas por encima de 1 GiB) y el arranque
  continúa hasta `kernel:ok`.
- **Trampa de medición en Windows:** `-accel tcg` a secas lo pisa la máquina
  por defecto y el arranque acaba usando WHPX, que devolvió `CPUID` hoja 1
  ECX a cero de forma intermitente (`cpu:v3` alternando entre arranques).
  El acelerador tiene que ir en la máquina (`-M pc,accel=tcg`), que es lo que
  ahora usa `tests/qemu.py`. Con eso, 6 arranques consecutivos dieron el mismo
  resultado.

Estado de la consola: `print` escribe a COM1 y, cuando el firmware dio
framebuffer, también a él ([kernel/fbcon.vala](../kernel/fbcon.vala) vía
`__planet_console_tap`); `Vga` sigue siendo la ruta de texto del arranque
Multiboot1. En un equipo sin puerto serie, lo que se ve en pantalla es el mismo
flujo de `print`.

## 5. Fase 1 — mapa de memoria completo y fin de la contigüidad

### 5.1 Fuente del mapa

- Un solo intérprete de mapa: Multiboot2/Limine `mmap` (UEFI y BIOS) con caída a
  E820 si se arranca por Multiboot1. Entradas normalizadas a
  `{base, length, tipo}` con tipos RAM / reservada / ACPI-reclaimable / NVS /
  MMIO.
- `Pmm.init` deja de leer `mem_upper` y recorre el mapa: la RAM utilizable es la
  suma de los tramos `RAM`, no un intervalo `[0, mem_upper]`.

### 5.2 Cuatro opciones de layout

Hay tres espacios de direcciones que hoy se confunden en uno: **físico**,
**VA del kernel** y **VA de usuario**. Cada opción es una respuesta a “¿dónde
está la frontera de los 64 bits?”. La restricción real es que hoy toda dirección
del kernel es un `int` de 32 bits (`mmio_read32(int addr)`,
`KernelLayout` como literales, `invoke_syscall` con punteros de 32 bits en
[05 §2](05-userland-and-abi.md)), así que cualquier opción tiene que declarar
qué cambia de tipo y qué no.

#### A — Mitad alta completa (físico y ambos VA de 64 bits)

```
0x0000_0000_0000_0000–0x0000_003F_FFFF_FFFF  256 GiB  VA de usuario (PML4[0..255])
0xFFFF_8000_0000_0000 +                             mapa directo HHDM (phys + K), solo hasta el máximo físico del mapa
0xFFFF_C000_0000_0000–0xFFFF_C01F_FFFF_FFFF    512 MiB  ventana MMIO (slots 2 MiB, por encima del HHDM)
0xFFFF_C020_0000_0000–0xFFFF_C11F_FFFF_FFFF     4 GiB   ventana compartida por tarea
0xFFFF_FFFF_8000_0000–0xFFFF_FFFF_FFFF_FFFF     2 GiB   imagen del kernel (RX/R/RW)
```

- **Gana:** 256 GiB de VA de usuario, sin muros ni ventanas para BARs de 64 bits.
- **Cuesta:** los punteros de usuario pasan a 64 bits, así que cambian
  `ArgsSys`/`invoke_syscall`, las bases de imagen (hoy `0x800000` y
  `0x1800000`) y **todo el userland se recompila**.
- **Cuándo:** cuando haya que dar a una app más de 4 GiB de VA o FFI de 64 bits.

#### A′ — Mitad alta con VA de usuario de 32 bits (recomendada)

Mismo mapa de kernel que A, pero la mitad inferior se limita a los primeros
4 GiB y conserva la disposición actual de userland:

```
0x0000_0000_0000_0000–0x0000_0000_FFFF_FFFF     4 GiB  VA de usuario (ABI actual: 0x8 MiB imágenes, 0x18 MiB .dlib, arena de superficies arriba)
0xFFFF_8000_0000_0000 +                                mapa directo HHDM (hasta el máximo físico del mapa)
0xFFFF_C000_0000_0000–0xFFFF_C01F_FFFF_FFFF   512 MiB  ventana MMIO por slots
0xFFFF_C020_0000_0000–0xFFFF_C11F_FFFF_FFFF     4 GiB  ventana compartida por tarea
0xFFFF_FFFF_8000_0000–0xFFFF_FFFF_FFFF_FFFF     2 GiB  imagen del kernel
```

- **Gana:** RAM completa y BARs por encima de 4 GiB sin tocar la ABI ni
  recompilar `init/shell/pcm4/compositor`; el `int` de usuario sigue siendo
  válido y `SYS_ALLOC_PAGE` solo cambia *qué* VA devuelve, no el tipo.
- **Cuesta:** `uint64` en HAL, `Pmm`, `Vmm`, `Fb` y las variables de BAR de los
  drivers; los literales absolutos de los `[AsmBody]` pasan a `movabs` cuando
  dejan de caber en 32 bits; `check_layout.py` aprende constantes de 64 bits.
- **Cuándo:** ahora. Es el destino útil sin deuda de ABI.

#### B — Ventanas puras de 32 bits (todo `int`, RAM acotada)

```
0x0000_0000–0x000F_FFFF   1 MiB   hueco BIOS/EBDA/VGA (nunca mapeado)
0x0010_0000–0x00FF_FFFF  15 MiB   ventana fija de arranque + imagen del kernel
0x0100_0000–0x3FFF_FFFF   ~1 GiB  mapa identidad de RAM (RAM_CAP)
0x4000_0000–0x7FFF_FFFF   1 GiB   ventana MMIO por slots
0x8000_0000–0xBFFF_FFFF   1 GiB   ventana compartida por tarea
0xC000_0000–0xFFFF_FFFF   1 GiB   VA de usuario (imágenes, heap, stacks, superficies)
```

- **Gana:** el diff más pequeño posible; ningún tipo cambia; se puede hacer en
  días y es fácil de auditar con `check_layout.py` como está.
- **Cuesta:** `RAM_CAP` explícito (1 GiB, o 2 GiB sacrificando VA de usuario);
  la RAM por encima se pierde o necesita una ventana *bounce*; dos BARs grandes
  compiten por la ventana MMIO; el muro de 4 GiB sigue ahí para siempre.
- **Cuándo:** si el objetivo fuera solo “arrancar y demostrar”, no como destino.

#### C — Sin mapa directo: marco → VA bajo demanda

`Pmm` entrega marcos; `Vmm.map_frame` los mapea en un *arena* de VA y los
desmapea al liberarlos. Nada de identidad, nada de HHDM.

- **Gana:** el alias desaparece por construcción: usar un marco liberado es un
  `#PF`, no una escritura silenciosa; RAM sin tope; MMIO y DMA triviales de 64
  bits.
- **Cuesta:** cada acceso a RAM pide un VA (rendimiento y TLB); las IRQ no
  pueden asignar VA, así que hace falta scratch pre-mapeado por CPU; el kernel
  no puede guardar direcciones físicas como punteros, lo que reescribe el
  estilo de todo el código de drivers.
- **Cuándo:** nunca completa; sí como **modo de depuración** (`--strict-frames`)
  que desmapea marcos liberados para que un *use-after-free* explote en el acto.

| Criterio | A | **A′** | B | C |
|---|---|---|---|---|
| RAM utilizable | toda | toda | ≤ 2 GiB | toda |
| BAR > 4 GiB (framebuffer) | sí | sí | solo dentro de 1 GiB de ventana | sí |
| VA de usuario | 256 GiB | 4 GiB (ABI actual) | 1 GiB | toda la mitad baja |
| Físicos de 64 bits | sí | sí | no | sí |
| Cambia la ABI de syscalls | **sí** | no | no | no |
| Recompilar userland | **sí** | no | no | no |
| Coste de implementación | alto | medio | bajo | alto |
| Bugs de alias posibles | no | no | **sí** | no |
| Seguro en IRQ sin preparación | sí | sí | sí | **no** |
| Invierte trabajo si se migra después | no | — | sí | — |

**Recomendación:** **A′ ahora**, con C disponible como modo de depuración y A
como extensión cuando el VA de usuario se quede corto (F4 con módulos grandes o
F5 con superficies 4K multi-plano). B solo se justifica si se necesita hardware
en semanas y se acepta tirar el layout después.

**Decidido: A′** (D-21). Esta hoja de ruta se implementa sobre el mapa de §5.3;
A y C quedan como extensiones y B se descarta.

### 5.3 Modelo elegido (A′, decidido en D-21): qué cambia y qué no

| Región | Contenido | Reemplaza a |
|---|---|---|
| `HHDM + phys` | mapa directo de toda la RAM, incluidos los marcos del `Pmm` | identidad de 1 GiB de `boot_mb2.vala` |
| `0xFFFF_FFFF_8000_0000` | imagen del kernel (`.text` RX, `.rodata` R, `.data/.bss` RW) | `IMAGE_BASE = 0x400000` |
| `0xFFFF_C000_0000_0000` | ventana MMIO por slots de 2 MiB con refcount | `PDPT[3]` fijo de `Vmm.map_mmio_2m` |
| `0xFFFF_C020_0000_0000` | ventana compartida por tarea con el bitmap actual | `SHARED_WINDOW_BASE = 0x30000000` |
| `0x8 MiB … 0x1FFF_FFFF` | VA de usuario sin cambios (imágenes, `.dlib`, heap) | — |
| arena `0x4000_0000…0xFFFF_FFFF` | superficies y buffers que hoy devuelve `SYS_ALLOC_PAGE` como identidad | `map_user_4k(addr)` identidad |

Cambian de tipo (**físico y VA de kernel**): primitivas `mmio_*`, `port_*`,
`pci_cfg_*`, `rdmsr64`/`wrmsr64`, `Fb`, `Pmm` (marco → `phys` vía
`frame << 12` en 64 bits), los recorridos de tablas de `Vmm`, y la variable de
BAR de cada driver.

**No** cambian: `invoke_syscall`/`SYS_*` (punteros de usuario de 32 bits),
`ArgsSys`, las bases `0x800000`/`0x1800000`, ni el formato de los `.dlib`.

Convenciones que se vuelven obligatorias:

- Un solo par `phys_to_virt` / `virt_to_phys` (suma y resta de `K`); ningún
  módulo vuelve a escribir `phys + 0xFFFF…` a mano.
- Los literales absolutos de los `[AsmBody]` (anillos PS/2, `TICK`, tabla de
  syscalls, tablas de arranque) se expresan como `movabs` con la VA de kernel;
  los que solo existen antes de paginar (PML4/PDPT/PD, stack de arranque)
  siguen siendo físicos y así se documentan en `KernelLayout`.
- `KernelLayout` pasa a `{phys: uint64, size}` y sus accesores suman `K`; el
  `Pmm` indexa **marcos** (`int`, cubre 16 TiB) y no bytes.
- `check_layout.py` compara en 64 bits, sigue exigiendo disjunción y ahora
  también verifica que ningún VA de kernel cae dentro de un tramo reservado del
  mapa.

### 5.4 Fin de la contigüidad

- `alloc_contiguous` deja de ser el camino de las superficies: una superficie es
  una lista de marcos mapeados en VA contigua dentro de la ventana de usuario
  (`Vmm` gana `map_frames_va`). `SYS_ALLOC_PAGE`/`SYS_MAP_SHARED` conservan la
  interfaz; lo que cambia es que el VA es estable y el físico ya no importa.
- La arena de `Pmm.reserve_arena` (32 MiB contiguos al boot) se convierte en una
  zona pedida al allocator cuando el mapa lo permite, o desaparece cuando el
  mapeo por marcos la haga innecesaria. `docs/paging-analysis.md` defectos 2 y 5
  quedan cerrados aquí.
- `reserve_arena`, `res_start/res_end` (8–16 MiB), `dlib` (24–32 MiB) y
  `RESERVED_END` pasan a ser reservas derivadas del mapa y del layout, no
  constantes.

### 5.5 Reservas obligatorias

Firmware (E820 “reserved”), tablas ACPI, `MCFG`/MMIO, ECAM, LAPIC/IOAPIC, el
propio bootloader y sus estructuras (incluidos los módulos que Limine cargue en
la ventana baja), la ventana baja de datos fijos, la imagen del kernel, la propia
ventana MMIO y los stacks. `tools/check_layout.py` se amplía: además de la
disjunción de la ventana, comprueba que cada región declarada aparece como
reservada en el mapa de arranque.

### 5.6 Ubicación fina: qué se mueve y por qué

Los cambios de §5.3 son el esqueleto; estos son los que quitan las suposiciones
que quedan y que hoy producen fallos intermitentes:

1. **Zonas del `Pmm`.** `DMA` (< 16 MiB, para dispositivos que solo direccionan
   32 bits), `normal` (< 4 GiB) y `high` (el resto). `alloc_frame(zone)`
   devuelve siempre un marco que el dispositivo pedido puede direccionar; sin
   esto, un `PRDT`/`PRP` de 32 bits con un marco alto corrompe memoria.
2. **Metadata por zona.** Cada zona guarda su bitmap de marcos al principio de
   la zona que describe; su tamaño sale del mapa. Desaparece `PMM_BITMAP`
   (`0x80200` fijos) y con él el tope de 1 GiB.
3. **Ventana fija mínima.** Antes de paginar solo hace falta PML4/PDPT/PD y el
   stack de arranque; todo lo demás (IDT, anillos PS/2, `TICK`, slots de exec,
   tabla de fds) se declara `{phys,size}` y se accede por `HHDM`. Cuando el
   compilador gane buffers estáticos en `.bss`, ese resto se muda a símbolos y
   `KernelLayout` queda casi vacío.
4. **`IO_SCRATCH` por CPU** (16 KiB cada una) en vez de un buffer global en la
   ventana baja: hoy dos CPUs harían *copy* sobre el mismo staging.
5. **`ALLOC_TABLE` dinámica.** La tabla de 4096 entradas de propiedad de marcos
   es lo que R-40 vio agotarse; pasa a bitmap por zona indexado por marco, sin
   slots.
6. **Stacks y TCBs dinámicos.** `TCB_TABLE` (16) y `FXSAVE_AREA` (16) dejan de
   ser arrays fijos; se piden al allocator con tope y diagnóstico, y el stack
   lleva página guarda.
7. **Framebuffer.** Se mapea en la ventana MMIO solo la región visible, con el
   `pitch` real; el doble buffer vive en RAM y se mapea en VA de usuario, nunca
   en dirección física.
8. **`.dlib` y superficies en VA de usuario.** La ventana `0x1800000..0x2000000`
   deja de ser un hueco físico reservado: los `.dlib` se cargan *read-only* en
   VA de usuario y las superficies salen de la arena de §5.3. Así `Pmm` puede
   usar la RAM baja completa y no hay que reservar 8 MiB de nada.
9. **Primer MiB nunca mapeado** (ni en kernel ni en usuario): convierte el
   `NULL` y los punteros salvajes en `#PF` desde el arranque. `0xB8000` solo
   existe en la ruta BIOS/`-vga std`.

### 5.7 TLB y espacios ajenos

`map_user_*` sobre un `cr3` que no es el actual necesita *shootdown* (IPI en F4)
o recarga de CR3 documentada; hoy solo hace `invlpg` si el CR3 coincide
(`docs/paging-analysis.md`, defecto 4).

### 5.8 Rebanada 1: el asignador come del mapa real (medido)

`Pmm` ya no inventa la RAM a partir de `mem_upper`: [kernel/memmap.vala](../kernel/memmap.vala)
normaliza el mapa de las dos rutas de arranque y [kernel/pmm.vala](../kernel/pmm.vala)
construye la lista de marcos libres recorriendo esa lista.

- **UEFI (Limine `memmap`).** `MemMap.set_response` guarda la respuesta;
  `pmm:source=1`. Con `-m 1024M` → `ram_mb=1022 total_frames=261702` y
  `pmm:free=237242` (≈926 MiB utilizables, contra 1535 marcos del modelo
  contiguo anterior). Con `-m 2048M` → `ram_mb=1024 total_frames=262144`
  porque el techo `MAX_BYTES` sigue en 1 GiB: los marcos por encima existen en
  el mapa pero todavía no se usan (F1.4).
- **Multiboot1 (`mmap` del bloque de información).** `pmm:source=2`; con
  `-m 512M` → `ram_mb=511 total_frames=131040 pmm:free=117215`, con `-m 1024M`
  → `ram_mb=1023 total_frames=262112 pmm:free=248287`. Si el bloque no trae
  `mmap` (bit 6 a cero) `Pmm` cae a `mem_upper` y lo informa como `source=0`.
- **El paso entre entradas no es el que dice la especificación.** Las entradas
  Multiboot1 se documentan como `{size, base, len, type}` con `size=20` y paso
  `size+4`; QEMU/SeaBIOS entrega 20 bytes por entrada, así que ese paso leía
  basura (`size=2810351720595476`) y solo la primera entrada era válida:
  `ram_mb=0 total_frames=159 pmm:free=0`, arranque sin memoria. `MemMap` ahora
  deduce el paso de los datos (`mb_step`): si los bytes en `+24` parecen un
  `size` válido usa 24, si no usa 20.
- **Cortes que aplica el asignador.** Cada rango usable se recorta a
  `[RESERVED_END, MAX_BYTES]` y se le restan las dos ventanas que el kernel
  reserva (8–16 MiB para imágenes de usuario, 24–32 MiB para `.dlib`s
  compartidos) antes de entrar en las listas buddy; el bitmap de 2 bytes por
  marco sigue viviendo en `KernelLayout.PMM_BITMAP`. Que la ventana de `.dlib`
  se colara se vio al comparar: sin restarla `pmm:free` daba 119263 en vez de
  117215 con `-m 512M`, es decir 8 MiB de más en el pool.
- **Cobertura de memoria >1 GiB: el límite que motivó §5.9.** Con `-m 2048M`
  por UEFI el firmware deja el RSDP y las tablas en `0x7fb7e000`, por encima del
  mapa identidad de 1 GiB y en una región ACPI que el HHDM de Limine no cubre:
  el primer intento murió con `#PF … cr2=0xffff80007fb7e014` en `acpi_rd8`.
  Se contuvo con `Acpi.readable`, que solo acepta direcciones dentro del mapa
  identidad o de un rango del mapa, comprobado por cada lector (`rd8`, `rd16`,
  `rd32`, `rd64`) antes de desreferenciar (`acpi:ok=0 … skipped=1` en vez de
  morir). El mapa directo de §5.9 lo cierra del todo: hoy ese arranque informa
  `acpi:ok=1 tables=6 … high=1`.

### 5.9 Mapa directo propio: identidad sobre todo el mapa (medido)

[kernel/dmap.vala](../kernel/dmap.vala) recorre el mapa **después** de
`Pmm.init` —necesita marcos para las tablas intermedias— y **antes** de
`Acpi.init`, y rellena páginas de 2 MiB para cada región del mapa en su propia
dirección física, asignando las tablas que falten de `Pmm` y sin reescribir
nunca una entrada presente (el 1 GiB bajo, la imagen del kernel y la ventana
MMIO del framebuffer quedan como estaban).

Se eligió **identidad y no HHDM** por una razón medida, no estética: las páginas
que describen el mapa se alcanzan por dirección física. Extender el subárbol de
HHDM del bootloader exige leer sus tablas, que viven por encima de 1 GiB, a
través de ese mismo HHDM que no cubre todas las regiones (el sondeo dio
`hhdm_1g=1 hhdm_2g=0` con el RSDP justo en el hueco). La identidad, en cambio,
se construye con tablas propias por debajo de 1 GiB, alcanzables sin ayuda. El
HHDM del bootloader se conserva solo para dos cosas: leer las respuestas de
Limine al principio y alcanzar las tablas que él creó arriba.

Medido (`accel=tcg`):

| Arranque | RAM | `dmap:` | `acpi:` |
|---|---|---|---|
| UEFI | 1 GiB | `pages=130 tables=1 top_mb=3840` | `ok=1 tables=6 … high=0` |
| UEFI | 2 GiB | `pages=642 tables=2 top_mb=3840` | `ok=1 tables=6 … high=1` |
| UEFI | 4 GiB | `pages=1666 tables=4 top_mb=6144` | `ok=1 tables=6 … high=1` |
| Multiboot1 | 512 MiB / 1 GiB | `pages=0 tables=0` (todo bajo 1 GiB) | `ok=1 tables=4` |
| Multiboot1 | 2 GiB | `pages=512 tables=1 top_mb=2048` | `ok=1 tables=4 … high=1` |
| Multiboot1 | 4 GiB | `pages=1024 tables=2 top_mb=3072` | `ok=0 tables=0` |

`pages` cuenta páginas de 2 MiB nuevas, `tables` las tablas intermedias
asignadas (≈1 por GiB de RAM más 1 por entrada de PML4 alta). Los dos casos
`Multiboot1` de 512 MiB y 1 GiB dan `pages=0` porque la entrada ya mapeaba la
identidad completa: el mapa no añade nada, que es justo lo que debe pasar.

Dos límites que siguen en pie, y a quién pertenecen:

- **`MAX_BYTES` sigue en 1 GiB** (`total_frames=262144` con `-m 2048M`): ahora
  los marcos de arriba *se pueden direccionar*, pero el bitmap de 2 bytes por
  marco no cabe en `PMM_BITMAP` (`0x80200`) para 4 GiB. Subir el techo exige
  mover/ampliar esa ventana en `KernelLayout` — es F1.4.
- **Multiboot1 con 4 GiB no encuentra el RSDP**: su mapa lista 4 regiones y el
  firmware deja el RSDP fuera de la EBDA y del área `0xE0000..0xFFFFF` que se
  escanea, así que informa `acpi:ok=0` y el arranque continúa. Es una
  limitación heredada del camino BIOS, no del mapa directo; el camino objetivo
  (UEFI) sí lo encuentra.

Verificación de las dos rebanadas (todas con `-cpu max`/`Haswell`, `accel=tcg`):
`python tests/qemu.py` → 26/27 en dos pasadas seguidas, con un caso distinto
fallando cada vez (`binary-ext`, `directories`, `c2plan`): los tres son casos de
shell y fallan también aislados y sobre el árbol sin estos cambios, así que es
una carrera del arnés en este equipo (el shell no llega al prompt), no una
regresión. `check_layout.py` sigue limpio (22 regiones, imagen
`0x4000e8..0x4868d0`).

### 5.10 Espacios de usuario con el kernel dentro (medido)

`Vmm.create_user_space` clonaba solo la ventana baja: el PML4 nuevo se quedaba
con la entrada 0 y nada más. Bajo Multiboot1 eso bastaba porque el kernel vive
en esa misma ventana; bajo Limine no, porque la imagen está en la mitad alta
(`PML4[511]`), y los marcos que `Pmm` entrega por encima de 1 GiB tampoco eran
alcanzables desde un `CR3` de usuario. El primer `syscall` de una tarea en ring 3
moría ahí.

Ahora [kernel/vmm.vala](../kernel/vmm.vala) copia además, con el bit de usuario
apagado:

- las entradas `1..511` del PDPT bajo (`KernelLayout.PDPT`), que son el mapa
  directo por encima de 1 GiB que construye Dmap (§5.9);
- **todas** las entradas presentes del PML4 del kernel (`PML4[1..511]`):
  la imagen en la mitad alta y el HHDM que el bootloader mapeó.

Esas entradas apuntan a tablas del kernel y se comparten: nunca se liberan en
`destroy_user_space`, y la ventana baja sigue siendo privada (copias de sus
tablas con el bit de usuario limpio, que solo `map_user_*` concede).

**Prueba de arranque, no de fe.** `main` construye un espacio, se cambia a él y
sigue imprimiendo: el `print` es el test, porque para llegar a la consola hacen
falta el código del kernel, su pila, sus buffers y el framebuffer (HHDM o
identidad). Medido: `usp:on-user-cr3=1` y `usp:ok=1 kernel_reads=1 high=2` con
UEFI a 1 GiB y 2 GiB (`high=2` = imagen en la mitad alta + HHDM), y
`high=0` con Multiboot1, donde el kernel ya estaba en la ventana baja. Caso
nuevo `usp` en `tests/cases/`.

`run-uefi.ps1` gana `-Disk` y `-Machine`: con un disco de datos el camino UEFI
monta XFS y llega al mismo punto que el de BIOS. El disco tiene que ir por ATA
(el driver y por tanto XFS son PIIX IDE), así que esas corridas usan
`-Machine pc` — con `q35` no hay IDE y el arranque se queda en `xfs:mounted=0`.

**El shell tardó más, pero la causa no era el clon.** Con disco, el arranque
llegaba a `kernel:ok` y el shell no imprimía el prompt: en ring 3, en
`0x805229` (la entrada de `banner.elf`), llegaba `#GP(0)` y su entrega volvía a
fallar (`check_exception old: 0xd new: 0xd`) → `#DF` → triple fault, sin línea
`[fault]` porque el manejador no llegaba a correr. Se reproducía igual sobre el
árbol sin estos cambios y también por Multiboot1: el culpable era el descriptor
del TSS, en §5.11.

### 5.11 El TSS tenía una base basura: el GDTR caía encima de su descriptor

`QEMU -d int` fue lo que lo destapó: el registro de tarea se imprimía como
`TR =0038 4000004f00104100 …`, es decir el TSS —que vive en `0x104100`— se
describía con una base basura en su mitad alta.

[kernel/layout.vala](../kernel/layout.vala) tenía

```
GDT  = 0x104000
GDTR = GDT + 0x40     <-- justo donde va la mitad alta del descriptor del TSS
TSS  = GDT + 0x100
```

y el descriptor de TSS de 64 bits ocupa **16 bytes**: `GDT+0x38..0x47`.
`Hal.init_gdt_tss` escribía el descriptor y a continuación el GDTR
(`GDT+0x40`, límite `0x4F` + base `0x104000`), que pisaba esos 8 bytes y dejaba
la base del TSS no canónica. `ltr` acepta ese descriptor sin quejarse, así que el
fallo no aparece hasta que **la CPU lee `rsp0` para entrar a ring 0**, y eso solo
pasa con la primera excepción o interrupción tomada desde ring 3: `#GP`, `#DF`,
triple fault. De ahí que el shell arrancara "casi siempre" y fallara según cuándo
llegaba el timer: la carrera que hacía fallar un caso distinto en cada pasada del
arnés.

Arreglo: `GDTR = GDT + 0x50` (zona libre, el TSS empieza en `GDT+0x100`) y el
descriptor se escribe campo a campo con su mitad alta explícitamente a cero, sin
folds de 64 bits sobre constantes de 32 (R-37). Verificado con `-d int`:
`TR =0038 0000000000104100 00000067 …`.

**Resultado medido.** Con el arreglo:

- `tests/qemu.py` → **28/28** (antes 26/27 y 27/28, con un caso de shell distinto
  fallando en cada pasada: era este mismo defecto).
- UEFI con disco (`.\run-uefi.ps1 -Machine pc -Disk …`), 1 GiB y 2 GiB: llega al
  banner y al prompt `PlanetOS Shell v0.2 … 🪐 :`, y se queda esperando entrada.
  El camino UEFI ejecuta código de usuario de verdad, en ring 3, con el kernel
  mapeado por el clon de §5.10.

**Aceptación.**

- `-m 8G` (QEMU q35) reporta ~2 M marcos y `Pmm.free_frames` coincide con el
  mapa menos las reservas; lo mismo con `-m 1G` (sin regresión).
- Una superficie 1280×720 se construye desde marcos no contiguos y el
  compositor la pinta sin `surface-alloc` fallido.
- Boot en hardware con el hueco `0xC0000000..0x100000000` y con 16 GiB sin
  *page fault* ni doble asignación.
- Ningún VA de usuario, compartido o MMIO se superpone con el mapa directo
  (test de colisión en `check_layout.py` + aserción en `KernelLayout.verify`).

## 6. Fase 2 — bloque: AHCI/NVMe y tablas de particiones

### 6.1 Capa de bloque

`BlockDev` (`read_sector`, `write_sector`, `count`, `flush`, `id`) con
implementaciones `Ata`, `VirtioBlk`, `Ahci`, `Nvme` y, más adelante, `UsbMsc`.
`Xfs.mount` deja de llamar a `Ata` y recibe un `BlockDev` con su desplazamiento
de partición. Los contadores de sector pasan a 64 bits: hoy `Ata.init` calcula
`(hi << 32) | lo`, que la restricción R-37 deja en 32 bits.

### 6.2 Enumeración PCI real

- `MCFG` → ECAM por segmento; caída a `0xCF8` si no hay MCFG.
- Recorrido completo bus/dispositivo/función, multifunción (`header type`),
  puentes PCI-PCI con recursión, y `BAR` de 64 bits arriba de 4 GiB asignados a
  la ventana MMIO de §5.3.
- Una tabla de dispositivos por clase/vendor: AHCI (`0x01/0x06`), NVMe
  (`0x01/0x08`), xHCI (`0x0C/0x03`), HDA (`0x04/0x03`), red, GPU.

### 6.3 AHCI

ABAR (BAR5), `CAP/CAP2`, `GHC` (AE, IE), puertos `PxCMD` (ST, FRE, CR, FR),
`PxCLB/PxCLBU/PxFB`, command list de 32 cabeceras, FIS `H2D` de 20 bytes,
`PRDT` con `I` en la última entrada, `PxCI`/`PxIS`/`PxIE`, MSI o MSI-X. `IDENTIFY
DEVICE`, `READ DMA EXT`/`WRITE DMA EXT` (48 bits), `FLUSH CACHE EXT`.

### 6.4 NVMe

`CAP`, `CC` (EN, CSS, IOSQES, IOCQES, MPS), `AQA`, `ASQ/ACQ`, `DOORBELL`, colas
admin y de I/O, `Identify Controller/Namespace`, `Create I/O CQ/SQ`, `Read`/
`Write` (PRP1/PRP2 o PRP list), `Flush`, MSI-X por vector, `CSTS.RDY`.

### 6.5 Particiones

- **GPT** (protector MBR en LBA 0, cabecera en LBA 1, entradas en LBA 2..33,
  CRC32 de cabecera y tabla, backup al final) y **MBR** clásico como caída.
- Descubrimiento por `PARTUUID`, montaje del `ESP` (FAT32, requiere F3 para
  lectura completa) y de la partición de datos.
- `XFS`: dos caminos explícitos — (a) formateador propio determinista, el que ya
  entiende el driver, ejecutado por el instalador; (b) lectura de XFS v5 real
  (`mkfs.xfs`: CRC, AG múltiples, `dir3`). Se elige (a) para esta fase y (b) se
  agenda cuando haya que leer discos ajenos. Montaje por UUID y `read-only` por
  defecto hasta que (b) exista.

### 6.6 Instalador

Escribe GPT, ESP (bootloader), partición de datos con el formateador propio y el
árbol `init/shell/planc/library/…` que hoy arma `tools/mkdisk.py`; registra la
entrada de arranque UEFI. No toca discos sin confirmación explícita y deja el
`PARTUUID` en la configuración del bootloader.

**Aceptación.**

- QEMU q35 con NVMe y con AHCI (`ich9-ahci`) arranca, monta y corre el caso
  `system` completo.
- Un disco con GPT+ESP+datos generado por el instalador arranca por UEFI.
- Sectores > 2 TiB (LBA48 completo, imagen dispersa de 4 TiB) se leen sin
  truncar.
- `xfs` monta por `PARTUUID` y `Ata` sigue funcionando como fallback.

## 7. Fase 3 — USB (xHCI, HID, MSC) y FAT32/exFAT

### 7.1 xHCI

`CAPLENGTH/HCIVERSION/HCSPARAMS1/2/HCCPARAMS1/DBOFF/RTSOFF`, `USBCMD`
(R/S, HCRST, INTE), `USBSTS` (HCH, EINT), `CONFIG`, `PORTSC` (CCS, CSC, PR, PLS,
speed), device slots (`SLOTID`, `DEVCTX`, `INPUT_CTX`), command ring (Enable
Slot, Address Device, Configure Endpoint, Reset Device), event ring, transfer
rings por endpoint (TRB normal/link, `IOC`), control transfers a EP0
(`SETUP/DATA/STATUS`), y `ERST`.

### 7.2 HID

Descriptor de configuración/interfaz/endpoint, `SET_PROTOCOL(Boot)` cuando exista,
HID report descriptor mínimo, teclado (boot report de 8 bytes) y ratón (3–5
bytes). Fallback PS/2 se mantiene para equipos con i8042 emulado por EC.

### 7.3 MSC (USB mass storage)

`BOT`: `CBW` (31 bytes) → data → `CSW` (13 bytes); `READ(10)`, `WRITE(10)`,
`INQUIRY`, `TEST UNIT READY`, `REQUEST SENSE`, `READ CAPACITY(10/16)`. Se
expone como `BlockDev` y entra por la capa de §6.1. `UAS` queda fuera de alcance.

### 7.4 FAT32

BPB (`bytes/sector`, `sectors/cluster`, `reserved`, `num FATs`, `root cluster`,
`FSInfo`), tabla FAT de 32 bits con `EOC`, directorios de 32 bytes, LFN en
UTF-16LE con checksum, validación de `cluster chain`, `fsinfo` best-effort. Esta
fase no es solo para memorias USB: **el ESP del firmware es FAT32** y sin
lectura de FAT32 no hay bootloader instalable ni log persistente en F0.

### 7.5 exFAT

Sector de arranque `EXFAT`, `FAT offset/length`, `cluster heap`, `root
directory cluster`, `volume length`, `upcase table`, `allocation bitmap`,
directorios de 32 bytes (`0x85` file, `0x81` stream extension, `0xC0` name en
UTF-16), asignación contigua con `NoFatChain`. Implementación desde la
especificación pública (OSP de Microsoft); no se copia código GPL de terceros
(§7 de [07](07-risks-and-decisions.md)).

### 7.6 Ciclo de vida

Montaje/desmontaje por volumen (`PARTUUID`/`label`), invalidación de caché al
extraer (detección por `CSC`/`PR`), y nunca escribir con el dispositivo sin
`synchronize cache`.

**Aceptación.**

- QEMU `qemu-xhci` + `usb-kbd` + `usb-storage` (imagen FAT32 y exFAT de 64 MiB)
  arranca, recibe teclas, monta `/mnt/usb`, lee y escribe archivos, y desmonta
  sin corromper.
- El instalador lee y escribe el ESP FAT32 real.
- En el equipo: teclado USB y memoria USB funcionan; `chkdsk`/`fsck.fat` sobre
  el volumen no reporta errores tras usarlo.

## 8. Fase 4 — carga de drivers y actualización del kernel sin reinicio

Esta fase choca de frente con no-requisitos escritos
([00 §9](00-requirements.md)): *“Multiple object formats or dynamic linking: one
format, one linker, static”* y *“C-compatible ABI, `dlopen`, FFI”*. No se
reinterpretan: se define **qué** se permite y con qué criterio, en tres niveles
de riesgo creciente.

### 8.1 Nivel 1 — drivers en userland reencarnables (recomendado primero)

Es la vía compatible con el diseño: el kernel mantiene MMIO/DMA/doorbell y el
driver lógico vive en un proceso (`mercury`/`atlas`). “Cargar un driver sin
reiniciar” = lanzar/reiniciar un servicio, lo que ya es posible. Requisitos:
D-15 (IOMMU) para que el driver toque su BAR sin poder escribir memoria ajena,
y reintento supervisado (si el servicio muere, se relanza y el kernel retira
sus recursos por `release_allocs`). Esto cubre red, sonido USB y, a futuro, GPU
por usuario.

### 8.2 Nivel 2 — módulos ring-0 cargables (decisión D-16)

Código privilegiado cargado en caliente, **fuera** del modelo C/`dlopen`:

- formato: `ET_REL` propio que `planc` ya sabe emitir (TC-01/TC-03), cargado por
  un `ModuleLoader` interno que aplica sus propias relocaciones (el linker de
  `planc` se reutiliza como biblioteca, no como proceso externo);
- ABI de kernel versionada: se extiende `SYS_ABI_VERSION` (61)
  con `KABI_VERSION` y una tabla de símbolos exportados con versión por símbolo;
  un módulo con ABI distinta se rechaza antes de ejecutar código, igual que hoy
  hace el loader de `.dlib` (`ensure_shared_dlib_ino` → *unsupported ABI
  version*);
- integridad: hash y firma del toolchain (D-17), sin `dlopen` y sin FFI;
- ciclo de vida: `insmod`/`rmmod` con conteo de referencias sobre *hooks*
  (IRQ, `Fuente`, `BlockDev`), memoria de módulo asignada y mapeada RW→RX
  (W^X, KR-03); `rmmod` se rechaza si queda código vivo, IRQ registrada o DMA
  en vuelo;
- concurrencia: `insmod`/`rmmod` bajo quiesce (stop-the-world por IPI, requiere
  F4.4) o con un *big kernel lock* temporal documentado.

### 8.3 Nivel 3 — parcheo en vivo del kernel (decisión D-18, investigación)

Cambiar código ya cargado sin reiniciar. Alcance mínimo honesto: sustituir una
función completa por otra de la misma firma, con todas las CPUs quiescidas,
`CR0.WP` apagado solo durante la copia, `invlpg`/flush, y rollback si falla el
`addr2line`/checksum. No se promete parcheo de estructuras ni de semántica.
Alternativa preferida si el nivel 2 existe: **reencarnar el kernel completo**
(cargar la nueva imagen y saltar a ella con el estado mínimo serializado) —
mucho más simple de razonar y de probar.

### 8.4 Hotplug y actualización del sistema

- PCIe hotplug por `_OSC` + `SHPC`/`PCIe PM` de ACPI (F0 ya tiene `FADT/MCFG`).
- USB hotplug ya cubierto por F3 (`PORTSC.CSC`).
- Actualización: dos ranuras A/B en la partición de datos con el kernel y
  `library/` versionados; el bootloader elige la última que pasó el arranque
  (`boot-count`/`good`), con rollback automático.

### 8.5 Prerrequisitos

SMP real (arranque de APs por `INIT`/`SIPI`, IDT/GDT/TSS/FXSAVE por CPU,
IPIs, TLB shootdown). Hoy el kernel corre en una CPU aunque la documentación
prometa SMP: sin él, ni `rmmod` ni parcheo son seguros.

**Aceptación.**

- Cargar/descargar un módulo de prueba 100 veces seguidas sin fuga de marcos ni
  de slots de IRQ; el segundo `rmmod` con un IRQ vivo devuelve error, no panic.
- Un módulo con `KABI_VERSION` distinta se rechaza con diagnóstico.
- Reiniciar el driver de red en userland (matar el proceso) deja la red
  operativa sin reiniciar el equipo.
- Parcheo en vivo: una función sustituida se comporta distinto y el rollback la
  restaura, con 4 CPUs y tráfico de IRQ concurrente.

## 9. Fase 5 — gráficos

1. **Scanout desde el bootloader.** Framebuffer con `base`, `width`, `height`,
   `pitch` (no `width*4`), `bpp`, `pixel format` (RGB/BGR). `Fb.info` publica el
   `pitch` real; el compositor lo respeta.
2. **Abstracción `Scanout`.** `present(rect, src)` implementado por GOP/BGA
   (software), blitter de GPU y, a futuro, un plano de hardware. `Fb` deja de
   llamar a `bga_write`.
3. **Modos.** En BIOS, `VBE` `SET_MODE`; en UEFI, `GOP` con
   `SetMode` (o quedarse con el modo del firmware). Brillo por ACPI
   (`_BCM`/`_BQC`) cuando exista.
4. **Aceleración real (alcance explícito).** Un driver Intel/AMD/NVIDIA completo
   (modeset + memoria + motores) es un proyecto mayor que todo lo anterior
   junto. Orden realista: (a) scanout software sobre GOP; (b) *blit* 2D por
   motor de copia si el hardware lo expone de forma simple; (c) Vulkan sobre
   hardware real solo si se decide escribir un ICD propio (D-13 sigue abierta).
   Hasta entonces, `virtio-gpu`/Venus queda como banco de pruebas en QEMU.
5. **CPU de referencia:** x86-64-v3 es el mínimo (premisa de §2), así que el
   camino vectorial no necesita ramas; solo la verificación de arranque de F0.

**Aceptación.** El compositor pinta en el equipo con el modo que entrega el
firmware, sin BGA ni virtio, y con `pitch != width*4` en un panel que lo exija.
El caso `graphics` sigue verde en QEMU con `-vga std`.

## 10. Fase 6 — sonido

1. **HDA** (Intel, clase `0x04/0x03`): BAR0 `MMIO`, `GCAP/GCTL/STATESTS`,
   `CORB/RIRB` (o comandos inmediatos en `ICOI/ICII/ICIS`), enumeración de
   codecs, grafo de widgets (`AFG`, `DAC`, `ADC`, `PIN`, `MIX`),
   `SET_STREAM_FORMAT`, `BDL` (buffer descriptor list) por stream de salida, MSI
   por stream.
2. **USB Audio** sobre F3 (clase `0x01`, isócrono `OUT`, `SET_INTERFACE`,
   `sampling freq`), para auriculares USB.
3. **Contrato de I/O:** el dispositivo es “framed” ([08](08-io-data-path.md)):
   anillo validado por el kernel, mezcla y política de formato en userland.
4. **Tiempo:** pacing por `HPET`/TSC-deadline; sin eso hay *underrun* audible.

**Aceptación.** Reproduce un WAV a 48 kHz sin *xrun* durante 60 s, con volumen
por código y sin reiniciar el equipo al cambiar de dispositivo.

## 11. Requisitos nuevos propuestos

Se agregan a [00](00-requirements.md) como sección 10 cuando la fase arranque;
mientras tanto viven aquí con su verificación.

| ID | Requisito | Fase | Verificación |
|---|---|---|---|
| **HW-01** | El kernel MUST obtener la memoria de un mapa del bootloader y MUST reservar firmware, ACPI, MMIO, bootloader y sus propias estructuras | 1 | `/info/mem` coincide con el mapa; `check_layout.py` verifica reservas |
| **HW-02** | Ninguna asignación de usuario MUST requerir frames físicamente contiguos | 1 | Superficie 1280×720 desde marcos dispersos; sin `surface-alloc` fallido |
| **HW-03** | Ningún VA de usuario, compartido o MMIO MUST superponerse al mapa directo | 1 | Aserción en boot + test de colisión |
| **HW-04** | El kernel MUST comprobar x86-64-v3 (`AVX2`, `BMI1/2`, `FMA`, `MOVBE`, `ABM`) al arrancar y MUST negarse a continuar con un diagnóstico si falta algo | 0 | `-cpu Haswell` arranca; `-cpu Nehalem` imprime el rechazo en el framebuffer y se detiene sin `#UD` |
| **HW-05** | Todo acceso a disco MUST pasar por `BlockDev` con desplazamiento de partición y LBA de 64 bits | 2 | Caso `system` sobre GPT+NVMe y sobre GPT+AHCI |
| **HW-06** | El sistema MUST montar FAT32 y exFAT, y MUST leer el ESP | 3 | Volúmenes de prueba montados y verificados con `fsck` |
| **HW-07** | El sistema MUST enumerar PCI por ECAM con puentes y multifunción | 2 | Dispositivo detrás de puente visible |
| **HW-08** | Cargar o descargar un módulo MUST ser reversible sin reiniciar y sin fuga | 4 | 100 ciclos `insmod`/`rmmod` |
| **HW-09** | Un módulo con KABI distinta MUST rechazarse antes de ejecutar código | 4 | Caso negativo |
| **HW-10** | `exit` y reinicio MUST usar ACPI (S5/reset) | 0 | El equipo se apaga y reinicia desde el shell |
| **HW-11** | El sistema MUST arrancar por UEFI desde medio extraíble | 0 | Imagen USB en el equipo de referencia |
| **HW-12** | El scanout MUST respetar el `pitch` y el formato de píxel del firmware | 5 | Panel con `pitch > width*4` correcto |
| **HW-13** | Todo panic MUST dejar rastro legible sin COM1 | 0 | Panic provocado y log recuperado tras reinicio |
| **HW-14** | La salida de audio MUST NOT depender de spinning acotado | 6 | 60 s sin `xrun` |

## 12. Riesgos y decisiones nuevas

| ID | Riesgo / decisión | Señal | Respuesta |
|---|---|---|---|
| **R-42** | El firmware varía (GOP sin modo útil, ACPI roto, `MCFG` ausente) y el mismo binario no arranca en dos equipos parecidos | Funciona en uno y no en otro | Modo “diagnóstico”: volcar mapa, tablas y dispositivos antes de inicializar drivers; caídas documentadas por modelo |
| **R-43** | Secure Boot bloquea el bootloader | El firmware no lista la entrada | Firmar el loader (`shim`/MOK) o documentar desactivar SB; nunca depende de que SB esté apagado |
| **R-44** | Un módulo ring-0 con un bug corrompe el kernel igual que el kernel monolítico | `panic` al cargar/descargar | Firma, KABI, conteo de referencias, y preferir nivel 1 (userland) |
| **R-45** | Parcheo en vivo con IRQ en vuelo deja una CPU ejecutando código liberado | Fallo intermitente tras el parche | Quiesce por IPI obligatorio; sin él, la función no se parchea |
| **R-46** | exFAT/FAT32 escriben mal y corrompen la memoria USB | `fsck` reporta errores | Escritura solo tras `synchronize cache`; pruebas con volúmenes desechables |
| **D-16** | Módulos ring-0: se permiten como `ET_REL` propio con KABI versionada y firma; no como `dlopen`/FFI | — | Se cierra cuando `insmod`/`rmmod` pasan HW-08/HW-09 y el símbolo auditado no muestra C |
| **D-17** | Confianza del módulo: firma del toolchain + hash | — | Se cierra cuando un módulo alterado no carga |
| **D-18** | Alcance del parcheo en vivo: función completa con rollback, o reencarnación del kernel | — | Se cierra con una de las dos rutas verde en HW-08 extendido |
| **D-19** | Formato de datos en disco: formateador propio vs XFS v5 real | — | Se cierra cuando el instalador produce un volumen montable por el driver y legible por `xfs_db` (o se declara formato propio y se documenta) |
| **R-47** | El parque de equipos incluye CPUs anteriores a v3 y el sistema no arranca en ellas | Rechazo explícito en pantalla | Es una decisión de soporte, no un bug: se documenta el mínimo (D-20) y se ofrece un binario de diagnóstico que solo informe el nivel detectado |
| **D-20** | CPU mínima: x86-64-v3 asumido, sin camino SSE2 de reserva | — | Se cierra cuando HW-04 pasa en ambas direcciones (arranca en v3, rechaza con mensaje en v2) |
| **D-21** | Layout de memoria: se adopta la opción **A′** de §5.2 — mitad alta de 64 bits para kernel y físico, VA de usuario de 32 bits con la ABI actual | — | Se cierra cuando HW-01, HW-02 y HW-03 están verdes con `-m 8G` y `-m 16G`, sin regresión con `-m 1G` |

## 13. Enmiendas a documentos existentes

| Documento | Cambio |
|---|---|
| [00](00-requirements.md) | Nueva sección 10 con HW-01…HW-14 cuando cada fase arranque; §9 gana la excepción explícita de D-16 y el mínimo de CPU de D-20 |
| [04](04-kernel.md) | 2.1 pasa de Limine “usado” a “usado a partir de F0”; 3.3 suma IOAPIC/ECAM; 4 suma mapa real y HHDM; 5 suma HPET/TSC; 6 suma SMP |
| [05](05-userland-and-abi.md) | Ventana de VA de usuario (§5.3) y `KABI_VERSION` junto a `SYS_ABI_VERSION` |
| [06](06-verification.md) | Casos nuevos: `memmap`, `ahci`, `nvme`, `gpt`, `usb`, `fat32`, `exfat`, `module`, `scanout`, `audio` |
| [07](07-risks-and-decisions.md) | R-42…R-46 y D-16…D-19 |
| [08](08-io-data-path.md) | `BlockDev` como contrato común de bloque; audio como dispositivo “framed”: anillo en el kernel, mezcla en userland |
| [paging-analysis.md](paging-analysis.md) | Defectos 2, 4 y 5 se cierran en F1; el defecto 1 (buffers en `.bss`) sigue dependiendo del compilador |

## 14. Matriz de hardware de referencia

| Eje | Mínimo soportado | Objetivo | Prueba |
|---|---|---|---|
| Firmware | BIOS+CSM o UEFI | UEFI sin CSM | Imagen USB en ambos |
| CPU | x86-64-v3 (AVX2, BMI1/2, FMA, MOVBE, ABM) | igual, sin ramas vectoriales | `-cpu Haswell` y `-cpu max` |
| CPU fuera de soporte | — | rechazo con diagnóstico, nunca `#UD` | `-cpu Nehalem` (HW-04) |
| RAM | 1 GiB | 16 GiB con huecos | `-m 1G`, `-m 8G`, `-m 16G` |
| Disco | AHCI SATA | NVMe | q35 + `ich9-ahci` / `nvme` |
| Vídeo | GOP lineal | GPU con blit 2D | OVMF, panel con `pitch` raro |
| Entrada | PS/2 (si hay EC) | xHCI + HID | `usb-kbd`, `usb-tablet` |
| Red | — | Intel `e1000e`/`igb` o Realtek `r8169` | P2, no bloquea el cierre |
| Audio | — | HDA o USB Audio | `ich9-intel-hda`, `usb-audio` |

## 15. Orden de trabajo sugerido

| Hito | Contenido | Desbloquea |
|---|---|---|
| M-0 | Multiboot2/UEFI + consola por framebuffer + ACPI mínimo + dispatch de CPU + panic persistente | Medir todo lo demás |
| M-1 | Mapa real, HHDM, ventanas de VA, fin de la contigüidad, reservas verificadas | Drivers y módulos sobre base sana |
| M-2 | `BlockDev` + ECAM/puentes + AHCI + NVMe + GPT + instalador | Sistema instalable |
| M-3 | xHCI + HID + MSC + FAT32 (ESP) + exFAT | Portátil usable e instalable por USB |
| M-4 | SMP/IPI → módulos ring-0 (D-16/D-17) → parcheo o reencarnación (D-18) | Actualizar drivers y kernel sin reiniciar |
| M-5 | `Scanout` por GOP y modo del firmware | Escritorio en hardware |
| M-6 | HDA y/o USB Audio | Multimedia |

Cada hito lleva su caso en `tests/cases/` y su fila en §11; un hito sin caso no
se marca como hecho ([VE-06](00-requirements.md)).

## 16. Fuera de alcance de esta hoja de ruta

Wi-Fi (firmware + WPA supplicant), Bluetooth, suspensión a RAM, IOMMU completo
más allá de lo que exija D-15, drivers completos de GPU con 3D, y cualquier
forma de compatibilidad binaria con Linux. Se agendan después de M-6 o cuando
una fase los necesite de verdad.

## 17. Estado actual del trabajo en curso

Resumen de avances integrados y pendientes tras las primeras pruebas en portátil
real UEFI (16 GiB RAM, `ecam=1`, `nvme=1`, `xhci=2`, `s5=1`):

- **Completado y verificado en QEMU (`acpi`, `system`, `exec`, `fault`, `run-uefi.ps1 -Mem 8192M`):**
  - **F1.4 (`layout.vala`, `dmap.vala`, `pmm.vala`):** eliminación del tope de 1 GiB, `META` dinámico en `<1 GiB`, `ZONE_LOW`/`ZONE_HIGH`, `alloc_frame64`/`free_frame64` y lectura/escritura 64-bit en `Dmap`.
  - **HW-02 / ventanas de VA (`vmm.vala`, `syscall.vala`, `elf_loader.vala`, `saturn.plan`):** `MMIO_WINDOW_BASE` (`0xFFFFC00000000000`), arena de usuario (`USER_ARENA_BASE = 0x21000000..0x30000000`), pila de usuario fija (`USER_STACK_BASE = 0x20000000`) y creación bajo demanda de tablas en `ensure_pt_in_pd` para `user_dir`.
  - **HW-10 (`acpi.vala`, `syscall.vala`, `shell.plan`):** parser `_S5_` en DSDT, `RESET_REG` en FADT, `Acpi.poweroff`/`reset` (`SYS_POWER`) y comandos `poweroff`/`reboot`.
  - **Fase 2 parcial (`pci.vala`, `blockdev.vala`, `ata.vala`, `xfs.vala`):** enumeración PCI por ECAM con recursión de puentes y BARs de 64 bits, abstracción `BlockDev`/`PartBlockDev`, `AtaBlockDev` LBA48 y `Xfs.mount_dev`.
  - **Arranque real UEFI + `MemBlockDev` (`boot_limine.vala`, `limine.vala`, `main.vala`, `sched.vala`, `mouse.vala`, `cpu.vala`, `keyboard.vala`, `serial.vala`):** carga de `disk.img` como módulo Limine hacia `MemBlockDev` cuando no hay disco IDE/ATA, limpieza de estado de planificador al arranque, guardas contra lecturas `0xFF` sin UART/PS2 (`serial_rx_ready`, `serial_try_read`, `ps2_drain`, `Mouse.init`) y ajuste de `user_range_ok` para punteros del kernel en `ZONE_LOW` (`<= 0x80000000`).
  - **Compilador (`planc/src/codegen.vala`):** corrección de `@(uint64[] ...)` para preservar `ElemLayout.SLOT`.
- **Pendiente para cerrar hardware real:**
  - **M-2:** drivers AHCI / NVMe y GPT sobre `BlockDev` para almacenamiento persistente sin depender de `disk.img` en RAM.
  - **M-3:** xHCI + HID (teclado/ratón USB) y soporte FAT32/exFAT para leer desde la unidad USB real.
  - **M-5:** backend `DisplayBackend` sobre UEFI GOP (`FbCon`) en `kernel/fb.vala` para habilitar el compositor (`saturn`) y aplicaciones gráficas (`doom`) en hardware real.
