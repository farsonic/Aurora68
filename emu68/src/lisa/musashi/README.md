<!-- SPDX-License-Identifier: MIT -->
# Musashi, the Lisa's 68000

Musashi 4.60 by Karl Stenerud (https://github.com/kstenerud/Musashi, commit 313ebf1, 8 March 2026), MIT
licence (`LICENSE`), copied on 13 December 2026 to be the Lisa mode's CPU (docs/28-lisa.md): an
interpreter, cycle-counted, with the 68000's bus-error frame, which the Lisa's MMU depends on and Emu68's
JIT does not give. `softfloat/` is John R. Hauser's SoftFloat 2b as Musashi ships it (its terms in
`softfloat/README.txt`); only the FPU code uses it, which a 68000 never runs, and it is not built.

Changed here, marked "Aurora68 (Lisa)" in the files:

- `m68kconf.h`: 68000 only (010, 020, 030, 040 and the PMMU off); function codes, address errors, the
  instruction hook, the RESET instruction and interrupt acknowledge call the Lisa board
  (`lisaCpuSetFc`, `lisaCpuInstructionHook`, `lisaCpuResetInstruction`, `lisaCpuInterruptAck`).
- `m68kcpu.h`: a bus error on a 68000 stacks the 68000's 14-byte group 0 frame (Musashi stacked the
  68010's). When the fault is the fetch of the next opcode (a jump, call or return into an
  absent code segment), the frame's PC is what a 68000 stacks inside that instruction (+ 2, + 4 for JSR d(An),
  + 6 for JSR abs.L) and a JSR's or BSR's return address is taken off the stack again, because the Lisa OS
  backs up from that PC to restart the instruction once the segment is in; TST (its stack probe) stacks + 2.
  `m68kcpu.c` records where each instruction began (`instr_start`) for this.
- `m68kconf.h`, `m68kcpu.c`: `M68K_EMULATE_FPU` (off: the FPU and PMMU entry points take the F-line
  exception, as on a 68000, and `m68kfpu.c` and SoftFloat are not compiled) and `M68K_BUILTIN_SETJMP` (on:
  `__builtin_setjmp`/`__builtin_longjmp` instead of `<setjmp.h>`, and `assert` compiled out), so the CPU
  links into the freestanding Aurora68 kernel with no C library. A hosted build with clang for arm64 (an
  Apple Silicon Mac's cc), which has no such builtins, takes `<setjmp.h>` instead (14 December 2026):
  `_setjmp`/`_longjmp` on a Mac or a BSD, so that no signal mask is saved, with the asserts still out; the
  `_BSD_SETJMP_H` branches that used `sigsetjmp` for the same end are switched off (`#if 0`).
- `m68kcpu.c`, `m68k.h`: `m68k_bus_error_68000()` raises a bus error from a memory handler with the
  access address, read/write and function code; `m68k_use_cycles()` adds wait states; `m68k_is_halted()`
  tells the board the CPU has halted (a double bus or address error), which on a Lisa resets the machine.

`m68kops.c` and `m68kops.h` are not here: `m68kmake` generates them from `m68k_in.c` at build time
(`tools/lisa/build.sh`).
