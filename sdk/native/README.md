# Native ARM code from the Mac (sdk/native)

Aurora68 Native SDK 1.1.1 (`VERSION`; `A68_SDK_VERSION` in `a68ask.h`, `mkdual.py --version`). 1.1.1 fixes the
C library's `sqrt`, `floor`, `ceil`, `round` and `trunc`: on the 68k (and `sqrt` on the ARM at `-Os`) they called
themselves for ever; they are now the CPU's own instructions, with `sqrtf`, `floorf`, `ceilf`, `roundf` and
`truncf` added for the 68k, and `test/dual_test.sh` checks them on both CPUs. New in 1.1: a C
library for the ARM half (`--libc`: stdio with files through the Mac, malloc, printf, math.h), calls that ask the
Mac along the way, and Aurora68 Life, an example of a frame loop. 1.0 was the first kit: native calls and
`mkdual.py` with `--arm-only`.

A classic Mac OS program on Aurora68 can hand work to the Pi's ARM core: its own C code, compiled for
AArch64, called like a Toolbox routine. Aurora68 Native Demo (`mac/native/`) draws the same Mandelbrot set on
both, zooms into it, takes a tour of seven places, and times each: in QEMU the ARM half is four to eight times
as fast as the 68k under the JIT. QEMU emulates both, so those figures say little about a real Pi, where the
gap should be larger: the kernel's 68k emulation pays for every memory access a native loop does not.
With a screen of 256 colours or more (on the SE board, the HDMI screen) it draws in colour there, a byte a pixel
in 64 colours, up to 768 x 512; View > Colour switches between that and black and white on the main screen.

The ARM code runs **on core 0, the core that runs the 68k, and the 68k waits** for it. A call is synchronous,
like a trap: nothing else on the Mac runs (no interrupts, no VBL tasks, no sound callbacks) until it returns.
Keep calls short, a fraction of a second, or split long work into several calls. A call that runs longer than
`mac.native.limit` (2 seconds unless cmdline.txt says otherwise; 0 for no limit) is stopped.

It runs **unprivileged (EL0), in a space of its own**: whatever the code does, it cannot crash the Pi or the
Mac's emulation. The worst a broken image can do is spoil the Mac memory it was given. See "Faults" below.

| File | What |
|---|---|
| `a68native.h` | The Mac side, header only: `A68NativeAvailable`, `A68NativeLoad`, `A68NativeCall`, `A68NativeCallv`, `A68NativeFree`, `A68NativeInfo`. Any 68k C compiler: GCC (`mac/c`, Retro68), THINK C, MPW C, CodeWarrior |
| `a68arm.h` | The ARM side: `A68_MAIN(env, sel, a)`, the entry point; `A68Env` (log, microseconds, Mac pointers) |
| `a68arm.ld` | The ARM image's link: everything at 0 |
| `a68arm_rt.c` | `memcpy`, `memset`, `memmove`, `memcmp`: the library routines GCC calls by itself |
| `mkblob.py` | The linked ELF as an ARM image (and, with `--c`, as a C array to put in a program) |
| `a68dual.h`, `mkdual.py` | One C source for both: the ARM half and the 68k half made from it, and the calls that choose (below) |
| `libc/` | The C library for the ARM half (`mkdual.py --libc`, below): `a68libc.c`, `a68math.c`, `a68setjmp.S`, `include/` |
| `a68ask.h`, `a68serve.h` | The library's asks (files, memory), and the Mac side that answers them, header only |

The **Aurora68 Native** extension must be in the System Folder: at startup it checks that the kernel offers
native calls and installs the Gestalt selector `'a68n'`. Without it (or on another Mac, in Classic Mode, or
with `mac.native=off` or `mac.mmu=full` in cmdline.txt) `A68NativeAvailable()` is false, and the program uses
its 68k code. The Aurora68 Accelerator control panel's Features page can also turn native calls off (and on again)
at any moment: `A68NativeAvailable()` stays true, and every call but `A68NativeFree` answers `a68nErrOff`.

## The ARM half

```c
#include "a68arm.h"

A68_MAIN(env, sel, a)                 /* env, the selector, the arguments a[0]..a[5] */
{
    switch (sel) {
    case 1: {                         /* invert(buffer, length) */
        uint8_t *p = a68_mac(env, a[0], a[1]);
        if (!p) return A68_BAD_ADDRESS;
        for (uint32_t i = 0; i < a[1]; i++) p[i] = ~p[i];
        return 0;
    }
    }
    return A68_BAD_SELECTOR;
}
```

- **Mac pointers** arrive as 32-bit numbers. `a68_mac(env, address, length)` turns one into an ARM pointer if
  the whole range is the Mac's RAM in one piece (a `NewPtr` block, a locked handle's block, a screen buffer in
  RAM); it returns NULL otherwise. 24-bit addresses are fine.
- **Byte order:** the Pi runs big-endian, as the 68k does: Mac data needs no swapping.
- **Sizes:** a Mac `long` is `uint32_t` here (an ARM `long` is 64 bits). A Mac `int` is 32 bits with GCC and 16
  with THINK C. Use the `stdint.h` types in anything both sides read. `double` is the same on both (the 68881's
  64-bit format); `extended` and `long double` are not, and there is no library for `long double` on the ARM.
- **What it may use:** its own code and data, a stack of 256 KB, the Mac's RAM through `a68_mac`, and `env`:
  `env->log(fmt, ...)` writes a line to the Pi's log (printf's `%d %i %u %x %X %o %s %p %c`, with widths and
  `l`; at most 64 lines a call), `env->micros()` is a microsecond clock. Floating point and NEON work. There is
  no libc, no `malloc` (use a buffer from the Mac), and no constructors.
- **What it cannot reach:** the kernel's memory and code, the Mac's ROM for writing, the Mac's I/O (the VIAs,
  SCSI, SCC, the screen of the board's own video: the 68k reaches those through the kernel's emulation, which
  ARM code cannot use), privileged instructions, and code anywhere but its own image. It can write anywhere in
  the Mac's RAM, as a 68k program can.
- **Faults:** any of the above, a bad pointer, an undefined instruction, `__builtin_trap()`, WFI, running off
  the stack (guard pages lie on both sides) ends the call with `a68nErrFault` (-6) on the Mac and a line in the
  Pi's log saying what happened, the address, and where in the image; a call past the time limit ends with
  `a68nErrTimeout` (-9). The Mac goes on and the image stays loaded. Aurora68 Native Demo's View > Crash Tests
  runs seventeen ways of misbehaving and checks each.
- **State:** static variables keep their values from one call to the next until the image is freed. The BSS
  is zeroed when the image is loaded.

Build (the Linux cross compiler, as the kernel's build uses):

```bash
aarch64-linux-gnu-gcc -mbig-endian -march=armv8-a -O2 -ffreestanding -fno-pic -fno-pie -mcmodel=small \
    -mno-outline-atomics -fno-stack-protector -fno-asynchronous-unwind-tables -I sdk/native -c invert.c
```

```bash
aarch64-linux-gnu-gcc -mbig-endian -march=armv8-a -O2 -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns \
    -fno-pic -fno-pie -I sdk/native -c sdk/native/a68arm_rt.c
```

```bash
aarch64-linux-gnu-ld -EB -T sdk/native/a68arm.ld --emit-relocs --no-warn-rwx-segments -o invert.elf invert.o a68arm_rt.o
```

```bash
python3 sdk/native/mkblob.py invert.elf -o invert.armc --c invert_armc invert_armc.h
```

`mkblob.py` refuses an ELF whose relocations need more than the load address added to 64-bit words (built
`-fpic`, or with `-mcmodel=large`), and says which. The `.armc` file can go into the program as a resource
(`'ARMc'` by convention: `GetResource`, `HLock`, `A68NativeLoad(*h, GetHandleSize(h), &handle)`) or, with
`--c`, be compiled into it as a byte array, as the demo does.

## The Mac half

```c
#include "a68native.h"
#include "invert_armc.h"

A68NHandle h;
unsigned long r;
if (A68NativeAvailable() && A68NativeLoad(invert_armc, sizeof invert_armc, &h) == a68nOK) {
    A68NativeCall(h, 1, (unsigned long)buffer, length, 0, 0, &r);
    A68NativeFree(h);
} else {
    /* the 68k code */
}
```

`A68NativeLoad` copies the image to the Pi: the Mac's copy can be released at once. Loading the same image
again (from another program, or after a restart of the program) gives a handle to the copy already there, so
pair every Load with a Free. `A68NativeCallv` takes six arguments and returns the full 64-bit result and the
time the ARM code ran, measured by the kernel. Images stay on the Pi until freed or until the Pi restarts: a
program that quits without `A68NativeFree` leaves its image behind (up to 64 images, 4 MB in all).

## One source for both: ARM when it is there, 68k when it is not

Most programs do not want two versions of their code. With `a68dual.h` and `mkdual.py` a routine is written
once, in plain C, and the program calls it as any C function: on Aurora68 with the Native extension it runs on
the ARM core, anywhere else (another Mac, Classic Mode, no extension) the same routine compiled for the 68k
runs instead. The program does not change.

```c
/* filters.c */
#include "a68dual.h"

A68_DUAL void invert(uint8_t *p A68_LEN(n), uint32_t n)
{
    uint32_t i;
    for (i = 0; i < n; i++)
        p[i] = (uint8_t)~p[i];
}
```

```bash
python3 sdk/native/mkdual.py filters.c -o build/
```

That writes `build/filters_dual.h` (the program includes it), `build/filters_dual.c` (compile it into the
program instead of `filters.c`; it needs `-I` for `sdk/native`, `build/` and the folder of `filters.c`) and the
ARM half, already compiled and packed (`build/filters_armc.h`, which `filters_dual.c` includes). Then:

```c
#include "filters_dual.h"

invert(buffer, length);              /* on the ARM core if it can, else on the 68k */
...
filters_dual_stop();                 /* before quitting: frees the ARM half on the Pi */
```

`filters_dual_mode()` says where the routines run (`a68DualArm` or `a68Dual68k`), `filters_dual_use(a68Dual68k)`
sends every call to the 68k (to compare or time the two), `filters_dual_error()` gives the last A68Native error.

**Dual or ARM only.** One question decides it: would the routine still be of use at the 68k's speed?

| | `mkdual.py filters.c -o build/` (the default) | `mkdual.py filters.c -o build/ --arm-only` |
|---|---|---|
| With Aurora68 Native | the ARM core | the ARM core |
| Without it | the same routines on the 68k | nothing: they return 0, and `filters_dual_mode()` is `a68DualNone` |
| For | filters, codecs, a game's inner loops: faster on Aurora68, still right everywhere | work a 68k could never do in time (a whole game engine, real-time decoding); the source need not build for the 68k |

With `--arm-only` the ARM half's globals also last from one call to the next (until `filters_dual_stop()`), so
a whole engine can keep its state there; in a dual build they cannot be relied on, as a call may run on either side.
Everything else is the same: the source, the rules below, the calls. An ARM-only program checks
`filters_dual_mode() == a68DualArm` once at startup and, if not, says it needs Aurora68 Native.

**The rules** (`a68dual.h` has them in full; `mkdual.py` checks the first two and says what is wrong):

- Parameters and results are `int8_t` to `uint64_t`, `float`, `double`, or pointers; at most six 32-bit words of
  parameters (a 64-bit value or a double takes two). Not `int`, `long`, `short` or `char`: their sizes differ.
- Each pointer says how much it points at, `A68_LEN(count)` or `A68_BYTES(bytes)`, from the other parameters. The
  ARM half checks the whole range is the Mac's RAM; if it is not (a ROM table, a NuBus screen), that one call runs
  on the 68k. A null pointer stays null.
- No Toolbox calls, and no library but `memcpy`, `memset`, `memmove` and `memcmp` unless you build with `--libc`
  (below). No state kept in statics between calls in a dual build (each half has its own).
- `char *` and `const char *` parameters are allowed for strings and bytes (a `char` is a byte on both sides, but
  signed on the 68k and unsigned on the ARM: compare bytes above 127 as `uint8_t`).
- Pointers are 64 bits on the ARM: `p[x - rowbytes]` with unsigned `x` and `rowbytes` wraps round to the right
  byte on the 68k but points 4 GB away on the ARM. Use `int32_t` indexes or a pointer to the row.
- A Mac address kept inside a structure (a linked list's `next`, a table of buffers) is not checked: keep it as
  `a68_addr` (32 bits on both sides), store it with `A68_ADDR(p)` and use it with `A68_PTR(type, a)`. On the ARM
  it is the same address; a wrong one faults and that call runs on the 68k. In 24-bit mode, pass addresses through
  `StripAddress` first.
- Doubles: the 68k computes in the 68881's 80 bits and rounds at the end, the ARM rounds every step, so results
  can differ in the last digits.

When the ARM half crashes or runs past the time limit, that call is done again on the 68k (so a routine that
changes its buffer in place may see work half done: write such routines to read one buffer and write another, or
check `_dual_error()`). A routine whose ARM half fails eight calls in a row stays on the 68k (the others still go
to the ARM). When native calls are refused altogether (Classic Mode turned on, native calls turned off in the
Aurora68 Accelerator panel, the image gone), the image is freed and every call goes to the 68k from then on.

`examples/dual/` has `filters.c` (invert, blur, CRC-32, a 64-bit sum, a signed result, doubles and floats) and
Aurora68 Dual Example (`dualdemo.c`, `make -C mac dual`), which runs each routine both ways and shows both times.
`make -C mac dual-test` (`test/dual_test.sh`) runs the 68k half under `qemu-m68k` and the ARM half under
`qemu-aarch64_be`, sharing a file as the Mac's RAM, and checks that every routine gives the same answer both ways,
with and without Aurora68 Native.

## The C library (`--libc`)

```bash
python3 sdk/native/mkdual.py engine.c -o build/ --arm-only --libc
```

With `--libc` the ARM half is compiled against `libc/include` and linked with the SDK's C library, so code
written for a normal C library mostly builds as it is: `<stdio.h>`, `<stdlib.h>`, `<string.h>`, `<math.h>`,
`<ctype.h>`, `<setjmp.h>`, `<assert.h>`, `<errno.h>`, `<time.h>`, `<unistd.h>`, `<fcntl.h>`; and from GCC itself
`<stdint.h>`, `<stddef.h>`, `<stdarg.h>`, `<stdbool.h>`, `<limits.h>`, `<float.h>`. It works in dual builds too
(the 68k half then uses the Mac compiler's own library), but it is meant for `--arm-only`, where the globals last.

| | What the library does |
|---|---|
| Files | `fopen`... `fclose`, `fread`, `fwrite`, `fseek`, `fgets`, `fprintf`, `fscanf`, `remove`, and `open`/`read`/`write` over them. Each read or write of the disk is an ask: the call stops, the Mac half (`a68serve.h`, which `mkdual.py --libc` puts in `NAME_dual.c`) does it with the File Manager, and the call goes on. Paths are from the program's folder: `"data/level1.txt"`, `"../x"`, or a Mac path `":Data:level1"`, `"Disk:Folder:file"`. Text mode (no `"b"`) turns the Mac's CR line ends into `'\n'` and back, as Mac compilers do; new text files are SimpleText documents. |
| Memory | `malloc`, `calloc`, `realloc`, `free`: a 64 KB pool in the image first, then 256 KB blocks asked of the Mac's Memory Manager, from the program's own heap. Give the program a partition that big. Everything is freed by `NAME_dual_stop()`. |
| Output | `printf`, `puts`, `stdout` and `stderr` go to the Pi's log a line at a time (Aurora68 Log shows it). `stdin` is always at its end. |
| Numbers, strings | `printf`/`scanf` with floating point, `strtod`, `strtol`, `qsort`, `bsearch`, `rand`, `strtok`, `strdup`, and the usual `str*`/`mem*`. |
| Maths | `sin`... `atan2`, `exp`, `log`, `pow`, `fmod`, `frexp`/`ldexp` and the rest, to double precision (`test/dual_test.sh` compares them with the 68k's own library), and the `float` versions (`sinf`...). |
| Time | `clock()`: microseconds since the Pi started (`CLOCKS_PER_SEC` is 1000000). There is no date. |
| Ends | `exit`, `abort` and a failed `assert` end the call as a crash would, with the reason in the Pi's log. |

Not there: threads, sockets, signals, locales, wide characters, `time()` and dates, `system()`. `a68_env()` gives
the kernel's `A68Env` during a call (the log, `micros`, `mac_ptr`), so the code can also ask the Mac things of its
own: `a68_ask(a68_env(), code, ...)` on the ARM, answered on the Mac by the function given to
`NAME_dual_on_ask()` (any code the library does not use, that is, not `'A6..'`).

Each part of a call between two asks has its own time limit (2 seconds), so a call that reads a big file is not
stopped. The asks need the kernel with calls that ask (the 1.1 kit's); with an older kernel the library still
works but files cannot be opened and memory stops at the 64 KB pool.

## A frame loop

For a game, an emulator or any program that redraws all the time, the Mac half is the event loop and the ARM
half does one frame per call. `examples/life/` is Aurora68 Life (`make -C mac life`), Conway's Game of Life:

- `life.h`: the frame both halves read, fixed-size fields only. In: the picture's address (an `a68_addr`), its
  size, the keys typed since the last frame, the mouse. Out: a status line and some numbers.
- `life.c` (`mkdual.py life.c -o build/ --arm-only --libc`): `life_frame()` keeps the world in its globals,
  reads the keys and the mouse, runs a generation, and draws into the Mac's 1-bit buffer. `s` and `l` save and
  load "Life Pattern" next to the program with `fopen` and `fprintf`, and `printf` goes to the Pi's log.
- `lifedemo.c`: the window, the menus, and on every pass of the event loop with no event, one `life_frame()`
  and a `CopyBits` of the buffer to the window. A 1-bit picture works on every screen; a game would draw in the
  screen's depth (Aurora68 Quake does, in the Mac Quake source).

## From a Lisa program

Since 14 December 2026 a program on Aurora68's Lisa (docs/28, section 28) can make the same calls with the same
images. What differs is the Lisa's side of it:

- **The way in** is the Lisa's information call, an instruction of the emulated 68000's own (`$71A6`): with D0.W
  16 it answers 1 while native calls are taken, and with D0.W `$8010` and A0 the address of the 64-byte block
  it makes the call and leaves the status in D0.W. `tools/lisa/a68info/a68call.asm` has both for Lisa Pascal
  (`A68Call`, `A68Nativ`), and `tools/lisa/a68mand/a68mand.pas` the block as a Pascal record, the load, the
  call and the letting go.
- **The image** is built as for the Mac (`a68arm.h`, `a68arm.ld`, `a68arm_rt.c`, `mkblob.py`);
  `tools/lisa/lisa-a68tools.sh` has the commands. `tools/lisa/lisaarm.py` then writes it as a source file for
  the Workshop's assembler, data behind two functions that give its address and its length, because a Lisa
  program has no resources and Lisa Pascal no constant for a block of bytes.
- **`a68_mac(env, addr, len)`** takes an address of the Lisa program's own (through the Lisa's memory unit, with
  the program's context) and gives a pointer the ARM code may read and write. It is 0 for anything that is not
  memory, or whose pages do not lie one after another.
- **Not there:** the asks and the C library's files and memory (`--libc`), `mkdual.py`'s 68k half, and the
  Gestalt selector. A Lisa program reads register 16 instead and keeps a 68000 routine of its own for when the
  answer is 0.
- **Options:** `lisa.native=off` and `lisa.native.limit=MS` in cmdline.txt, as `mac.native` and
  `mac.native.limit`. On a PC, `lisarun --native` answers with a stand-in for the one image of the Mandelbrot
  tool; without it every call answers "off".

## How it works

`psmac_native.h` in the kernel is the reference. The kernel leaves one page of the slot-9 window
(`PSMB_OFF_NATIVE`: $F905F000 in 32-bit mode, $0095F000 in 24-bit mode) out of the 68k's map, so a store to it
traps to core 0. The Mac stores the address of a 64-byte parameter block there; the kernel reads the block,
does the operation (load, call, free, info) and writes its answer back before the store completes. A load
copies the image into the native arena (4 MB the kernel maps for EL0 at a fixed address, with the stack and a
page of stubs) at a 4 KB boundary, adds the load address to the words `mkblob.py` listed, and cleans the caches
over it. A call saves every ARM register the kernel and the 68k's JIT keep values in (all of them, with the SIMD
registers, FPCR, FPSR, SP_EL0 and TPIDR_EL0) and enters `a68_main` at EL0 with an ERET. The `env` functions are
stubs that make an SVC; the kernel checks every pointer they pass with the MMU's own address translation before
reading it. The return address is a stub too, whose SVC brings the result back; any other exception ends the
call. Code may only run in the arena (every other part of the page tables is marked not executable for EL0), so
the watchdog on core 2 can stop any loop by marking the arena not executable as well. docs/08 items 192 and 193
have the details and what was tested.

Calls can also ask (`a68_ask`, `A68NativeStart`/`A68NativeResume` in `a68native.h`): the ARM code stops with a
code and five arguments, the call returns `a68nAsks` to the Mac, which does the work and resumes the ARM code
where it stopped, its registers and stack as they were. The C library's files and memory work that way.

Later stages, not done yet: calls that run on another core while the 68k goes on (core 1 or core 3, with a
completion the Mac can poll or wait on), memory of its own on the Pi for big images (the arena is 4 MB), and
sockets for the ARM side through the Mac's TCP/IP.
