# Aurora68 on macOS: plan and record

Aurora68 for macOS is the same machine as the Pi's solo board (`mac.board=solo`: the kernel is the whole
Macintosh), run as a native program on an Apple Silicon Mac. It does not use QEMU. Both processors come
across:

- the 68k, through Emu68's own translator, which emits AArch64 and so runs directly on Apple's CPUs;
- the Power Macintosh, through `emu68/src/ppcsys`, which already builds and runs natively (`tools/ppchost`).

This document is the plan and the record of the port. Like the other Aurora68 documents, it says what was
decided, on what evidence, with dates.

## 1. Decisions (6 December 2026)

| Question | Decision | Why |
|---|---|---|
| Which 68k core | Emu68's translator, ported to a hosted target | The owner: "EMU68", and "trying to keep this consistent". A different core (Musashi was looked at briefly) would mean two 68k machines that behave differently, and two sets of bugs |
| One tree or a fork | One tree. A second build (planned as `TARGET=hosted`; made as `tools/emu68host/Makefile`, phase 1) compiles the same `emu68/src` files | Every fix to the translator, the FPU or a device model then reaches the Pi and the Mac together. Hosted-only code goes behind `EMU68_HOSTED`, the way the fork's own code sits behind `PSMAC` (`emu68/AGENTS.md`) |
| Which Macs | Apple Silicon only (arm64 macOS 11 or later) | The translator emits AArch64. An Intel Mac would need a second back end, which is a different project |
| Which machine | The solo board first (IIci ROM, the kernel's VIA, RTC, ADB, SCSI and the NuBus cards), then the Power Macintosh G3 (`run_gossamer`'s machine) behind the same interface | The solo board needs nothing from outside the kernel. It is the machine the QEMU testbed already boots to the Finder (`tools/run-solo.sh`) |
| Front end | The Swift app on the `macapp` branch (`tools/macapp/Aurora68Emulator.swift`, which drives QEMU today), changed to call a native engine library | It already has the window, full screen and the 68k/PPC switch. Only the back end changes |
| Rule for the Pi build | No change to the Pi kernel from any hosted commit. Checked by building `raspi64`/`psmac` before and after, and comparing `Emu68.elf`'s code sections | Consistency is only real if it costs the Pi nothing |

## 2. What the Pi build assumes that a Mac process cannot have

Found by reading `emu68/CMakeLists.txt`, `include/A64.h`, `include/M68k.h`, `include/RegisterMapping.h`,
`src/aarch64/RegisterAllocator64.c` and the translator on 6 December 2026.

1. **Big-endian.** The kernel is built with `-mbig-endian`. In big-endian mode, the 68k's big-endian memory
   is read with plain `ldr`/`str`. An Apple Silicon process is little-endian, so every 68k load and store of
   16 or 32 bits needs a `rev16`/`rev`. The PowerPC JIT already does this (`jit_translate.cpp`'s
   `reverse` accesses). Instruction words are not a problem: `I32()` in `A64.h` builds them byte by byte
   and is correct in either byte order.
2. **Guest memory at host address 0.** The kernel identity-maps the low 4 GB, so a 68k address is a host
   address. The JIT emits `ldr wT, [xAn, #off]` with the 68k address in the register. macOS reserves the
   first 4 GB of every arm64 process (`__PAGEZERO`). Apple's developer forum and Wine's port both report
   that the kernel refuses to run binaries with a smaller one. So guest memory sits at a base address `G`,
   and accesses become `ldr wT, [xG, wAddr, uxtw]` after the offset is added. About 530 load and store
   emit sites in `M68k_*.c` (86 in `M68k_EA.c`, 121 in `M68k_LINE4.c`, 105 in `M68k_LINE0.c`) have to be
   sorted into "68k memory" and "context memory" (the second kind keeps its form). They go through new
   helpers in one place (`EMIT_GuestLoad`/`EMIT_GuestStore`), so the Pi build emits exactly what it emits
   now.
3. **Register x18 for the 68k PC.** Darwin reserves x18 and may clear it at any context switch. The Pi
   map uses every register from x12 to x29 (x12 the running block, x13-x17 and x27-x29 A0-A7, x18 the PC,
   x19-x26 D0-D7), and x0-x11 are the allocator's temporaries (x4-x11 allocatable). The hosted map needs
   x18 freed and one more register for `G`. Candidates, to be measured in phase 1:
   - the PC in x12, with x12's job (the running unit's entry, used by the LRU and the diagnostics) moved
     to a NEON lane;
   - `G` taken from the temporary pool (x11), leaving seven.

   `REG_PC` and friends become per-target constants. The emitted code uses the names, never the numbers.
   This is checked by grepping for literal `18`, which `M68k_Translator.c` and `start.c` use today.
4. **Global register variables.** `RegisterMapping.h` declares `register uint32_t D0 asm("w19")` and the
   others. It is used by the interpreter (`M68k_INT_*.cpp`, `M68k_Interpreter.cpp`), `ExecutionLoop.c`,
   `support.h`, `libm.h` and three psmac files. Clang, Apple's only compiler, has no global register
   variables, and it cannot reserve NEON registers either. The Pi build fixes v19-v26 with `-ffixed-v19` to
   `-ffixed-v26`, because they hold SR, CACR, the stack pointers, FPSR/FPCR and the context pointer
   (`M68k.h` lines 530-598).
   - On the hosted target, the JIT's registers are stored to the `M68KState` at every call into C,
     through one trampoline, and reloaded on the way back.
   - `RegisterMapping.h` gets a hosted half whose `getD<n>()`, `getPC()`, `getSR()` and others read and
     write that structure. The accessors already hide the registers, which is what makes this a header
     change and not a rewrite.
   - The trampoline also covers what a system library may clobber: x13-x17 (x16/x17 are also the
     linker's veneer registers) and v16-v31.
   - Revised on 6 December 2026 (section 5, "The Mac's system layer"): the Mac is built with GCC (Homebrew's,
     which targets arm64 macOS), not Clang. GCC keeps the kernel's `-ffixed-v19`...`-ffixed-v26` and
     `-fcall-saved-x4`..., so the translator's files, the emitted code and the helpers they call are the Pi's
     unchanged, and no trampoline is needed between them. Only the calls out to libSystem keep v19-v26 around
     themselves, in the one file that makes them (`host_darwin.c`).
5. **Freestanding kernel code.** The Pi build uses `-ffreestanding -nostdlib`, its own `tlsf.c` allocator,
   `kprintf`, the EL1 vectors (`src/aarch64/vectors.c`) for data aborts, `CNTPCT_EL0`/`PMCCNTR_EL0` for
   timing, and its own cache maintenance.
   - On the Mac these become `malloc`, `stderr` or a log file, a `SIGBUS`/`SIGSEGV` handler reading
     `ucontext`, `mach_absolute_time` (and `CNTVCT_EL0`, which user space may read; `PMCCNTR_EL0` it may
     not, so the cycle-count path in `M68k_LINE4.c` lines 2503-2511 needs a hosted form), and
     `sys_icache_invalidate`.
   - The JIT arena is now at 0xffffffe000000000 with an executable alias at bit 36. On the Mac it is an
     `mmap(MAP_JIT)` region, switched between writable and executable with
     `pthread_jit_write_protect_np`, as `tools/ppchost/jit_host.hpp` already does for the PowerPC.
6. **Device memory.**
   - On the Pi, psmac's device ranges (VIA, SCSI, the NuBus cards' windows) fault into
     `psmac_mmufault.c`, which decodes the faulting instruction from the exception context.
   - On the Mac, the same ranges are `PROT_NONE` pages in the guest region. The signal handler hands
     `psmac_mmufault`'s decoder the registers from `ucontext->uc_mcontext->__ss`. The decoder stays shared;
     only the context layout differs.
7. **The Pi's own hardware.** 21 of psmac's 68 source files touch the Pi directly: GPIO, mailboxes, the
   VideoCore, USB, power, the card and recovery. The hosted build leaves them out and puts host versions in
   their place:
   - the screen becomes a pixel buffer the app draws;
   - the SD card becomes files;
   - USB and Bluetooth input become the app's key and mouse events;
   - audio goes to Core Audio;
   - the network goes through a user-mode NAT first (the role `tools/pinet.py` plays in the testbed),
     because `vmnet` needs an entitlement.

   The other 47 files are the machine (VIA, SCSI, ADB, the cards, the FPU, the codecs) and are meant to
   compile unchanged.

About 350 casts of the form `(uint32_t *)addr` in psmac and the interpreter (57 in `psmac_bus.c`, 28 in
`M68k_Interpreter.cpp`, 23 each in `psmac_display.c` and `psmac_mmu.c`) have to be looked at in phase 2.
Some address 68k memory, and those need `G` and a byte swap.

## 3. Phases

Each phase ends with something that runs. Each one is tested here, in the development container (an
LE AArch64 Linux build under `qemu-aarch64`'s user mode, aarch64-linux-gnu-gcc 13.3 or clang), and then
on the owner's Apple Silicon Mac.

**Phase 1: the translator alone, hosted.**
- A hosted build of the base files and the 68k translator: a user-space program, no machine. It was first
  planned as `TARGET=hosted` in `emu68/CMakeLists.txt`; it became a Makefile of its own,
  `tools/emu68host/Makefile`, that compiles the same `emu68/src` files with the kernel's options less byte
  order and tuning (CMakeLists.txt is the Pi's build and stays untouched, which makes the gate easy to keep).
  It builds the program twice, big-endian and little-endian (`build/emu68host/be`, `le`).
- Step 1a, translation: every 68k block translates to the same AArch64 code in both byte orders, with the
  68k's memory at an arbitrary address instead of 0. Done (section 5).
- Step 1b, execution:
  - A driver `emu68-hosted` (`emu68/src/hosted/`) loads a flat 68k binary at a guest address, runs it and
    prints the registers at the end. In step 1a it translates only: `emu68-hosted FILE LOAD PC...` prints a
    block's code, `START-END/STEP` a line per block.
  - Work in this step:
    - the `rev` on every 68k access the emitted code makes;
    - the guest base register;
    - the per-target register map (no x18);
    - the hosted `RegisterMapping.h`;
    - the C-call trampoline;
    - the JIT arena via `mmap` (`MAP_JIT` on the Mac);
    - icache invalidation;
    - the list of findings from step 1a in section 5.
- Test of 1a: `make -C tools/emu68host test`, and `tools/emu68host/compare.sh build/emu68host ROM LOAD` for
  a ROM (never committed). Test of 1b: the same 68k programs on the Pi kernel under QEMU's `raspi3b` (the solo board, as `tools/jitrom.sh`
  runs its stand-in ROM) and on the hosted build, with the register dumps compared, instruction class by
  class.
- Gate: the Pi kernel's code sections unchanged. `tools/emu68host/pigate.py BEFORE.elf AFTER.elf` compares two
  builds of `Emu68.elf` byte for byte and allows only the build time and the build ID, which differ between any
  two builds of the same tree (hashing the sections, as first planned, cannot be repeated for that reason).

**Phase 2: the solo board, hosted, headless.**
- psmac's machine files are compiled into the hosted build too, with a host layer (`src/hosted/`):
  options from the command line in the `mac.x=y` form the Pi reads from `cmdline.txt`; disk images and the
  ROM as files; timers; the log; the device-page signal handler.
- The screen is written to a buffer and saved as PNG on request.
- Test: System 7.1 to the Finder from the testbed's images, with screenshots compared against the QEMU
  solo run's (`docs/img/`). Then Speedometer, the FPU tests (`tools/fpu_test.sh`) and Quake's timedemo
  as a regression set.

**Phase 3: the engine as a library, and the Mac app.**
- `libaurora68` with a small C interface:
  - create a machine (68k or PPC), give it a ROM, disks and options;
  - run it on its own thread;
  - read the frame buffer;
  - send keys and mouse moves;
  - pull audio;
  - stop it.
- The Swift app from `macapp` links it in place of starting QEMU. The PowerPC side is `run_gossamer`'s
  machine behind the same interface.
- Input goes to the solo board's ADB devices (on the Pi they come from USB and Bluetooth), audio to Core
  Audio, and the screen into a Metal or Core Graphics view.

**Phase 4: networking, the card's services, packaging.**
- The Alice68 network board backed by a user-mode NAT, so MacTCP and Riptide see the same card they see on
  the Pi.
- Remote control (`docs/13`) on a local port.
- A signed app with the `com.apple.security.cs.allow-jit` entitlement. Notarisation is the owner's step,
  as releases are.

## 4. Risks known now

- **Speed of the base register.** It costs an `add` for any access with an offset, and a `rev` for any
  16- or 32-bit access. The PowerPC JIT pays the same and is fast enough. Phase 1 measures it with
  SysSpeed-like loops against the Pi build.
- **x29 as A7.** Darwin expects x29 to be a frame pointer. Inside JIT code nothing walks frames except a
  crash reporter, so a crash inside a block gives a poor backtrace. The signal handler logs the 68k
  state instead, as `psmac_dump_unit` does on the Pi.
- **Self-modifying code and the instruction cache.** On the Pi, the kernel's cache model for addresses
  below 16 MB (docs/08) relies on the identity map. On the Mac the same checksums work on `G + addr`.
  Write protection by `mprotect` is an option if the checksums prove slow.
- **`mac.mmu=full`** (A/UX, Linux) changes how addresses are formed. It comes after System 7 runs and is
  not part of the first three phases.

## 5. Record

- 6 December 2026: decisions above. Branch `native` made from `main` at bea9400.
  - Read the Pi assumptions (section 2) from the sources.
  - Checked the toolchains available here: qemu-aarch64 (user mode), aarch64-linux-gnu-gcc 13.3, clang.
  - Confirmed that the PowerPC JIT already runs on Apple Silicon (MAP_JIT, little-endian, `tools/ppchost`).
- 6 December 2026, step 1a: translation in both byte orders, the same code.
  - Built: `tools/emu68host/Makefile`, the driver `emu68/src/hosted/host_main.c` (raw Linux system calls,
    no C library, as the kernel has none) and `host_stubs.c` (what the translator calls in psmac that a
    program without a machine does not have: flags at their defaults, the rest stops the program with exit
    code 70). Linked above 4 GB (`-Ttext-segment=0x200000000`), as a Mac program must be. The 68k's 4 GB
    are reserved without backing at an address the system chooses; the translator reads through it.
  - Found and fixed, each a macro in `emu68/include/hosted.h` or `support.h` that is the old expression on
    the Pi:
    - the translator's reads of 68k code (`cache.c`'s five bypass reads, the `dbf` displacement in
      `M68k_SR.c`, the `smc_stop` guard and the checksums in `M68k_Translator.c`, a debug dump in
      `M68k_EA.c`) read the host's pointer in the host's order: now `GUEST_RD16` and friends, and
      `GUEST_PTR`;
    - 64-bit host addresses are split for mov/movk through a `uint16_t[4]` laid over a `uint64_t`, whose
      index depends on byte order (188 places): now `u16[U64_PART16(k)]`;
    - four calls into C (`M68K_Exception` twice, `Load96bit`, `Store96bit`) built the address from 32 bits
      and the kernel's top half (`orr ... 0xffffff80...`): the hosted build loads all 64 bits
      (`EMIT_HostAddress`).
  - Result: the Macintosh IIci ROM (512 KB) and the SE ROM (256 KB), one block from every even address
    (262,144 and 131,072 blocks), translate to identical code in the big-endian and little-endian builds,
    with the exact FPU and with `mac.fpu=double`. Calls into C are compared without their addresses (the
    two programs put functions in different places), the two data words after `svc #0x102/#0x103` as
    numbers, the strings of `EMIT_InjectDebugString` up to their zero. About 6 seconds per pass under qemu
    for the exact FPU, minutes for `mac.fpu=double`.
  - Gate: `pigate.py` on the psmac kernel built before and after: unchanged apart from the build time and ID.
  - Found for step 1b (the code the translator emits, not yet run):
    - it addresses 68k memory without the base and without byte swaps;
    - `svc #0x100`-`#0x103` debug traps are emitted unconditionally (`M68k_MOVE.c` and others); in a
      process `svc` is a system call, so the hosted build needs `brk` and a SIGTRAP handler (A64.h's `svc()`);
    - `state->D[dn].u16[1]` in `M68k_LINE4.c` indexes a register union in host order;
    - `M68K_GetTranslationUnit` ORs `0x0000001000000000` (the Pi's executable alias) into the entry point;
    - `M68k_ExceptionEntry.c` reads the vector table with a plain pointer;
    - the instruction cache model's non-bypass reads are plain pointers too (not used with psmac).
- 6 December 2026, step 1b, first part: translated code runs, in both byte orders.
  - Register map of the hosted build (`M68k.h`): the PC in x11, taken from the allocator's temporaries
    (`RA_RESERVED_MASK`), x18 left to the system; x12 holds the guest base (`REG_GUEST_BASE`, `-ffixed-x12`).
  - Accesses to 68k memory (`emu68/include/hosted_emit.h`, `src/hosted/host_emit.c`): every load and store the
    translator emits against 68k memory is marked, `EMIT_G(ctx, op, ...)` alone or `GA(op, ...)` inside an
    `EMIT_S(...)` list. On the Pi these are the same tokens as `EMIT(ctx, op(...))`, so the kernel does not
    change. Hosted, each becomes the address in 32 bits, `[x12, wA, uxtw]` (or the base added into a scratch
    register for pairs, 64-bit, FP and exclusive forms) and the byte swaps on a little-endian host. A list's
    branches with fixed offsets are re-aimed over the longer sequences. Accesses to host memory (stack,
    context, tables) stay `EMIT`. Fourteen translator files converted; `host.rawcheck=1` finds no access left
    through a 68k address register (the hits it still prints are debug strings in the code).
  - Found and fixed on the way: the instruction words `host_emit_seq` decodes are in memory order (LE32 before
    decoding, I32 when writing back); `M68K_GetTranslationUnit`'s executable alias is `JIT_EXEC_ALIAS` (0
    hosted); memory-indirect reads use `ldr_regoffset` (a REG access kind); host-memory accesses (MOVEC's
    globals, the FPU constants, `PPC_EE_FLAG`) must stay raw. The Makefile had no header dependencies: an
    allocator object older than the new register map handed out x11, the PC, as a scratch register, and the
    first run test jumped into the exception vectors. Now `-MMD`.
  - Running: `host.run=PC FILE LOAD` calls `host_run_block` (`src/hosted/host_run.S`: the 68k registers and
    the context in v19-v26 loaded, the block called with x12 the base, all stored back) block after block until
    the return address `host.sentinel`; `host.trace=1`, `host.depth=N` for debugging.
  - Test: `tools/emu68host/tests/run.sh` (part of `make test`) assembles each `tests/run_*.s`, runs it on
    qemu-m68k's 68040 under Linux (`wrap_linux.s` calls it the same way and prints the registers) and on both
    hosted builds, and compares D0-D7, A0-A7 and the CCR. `run_mem.s` (every addressing mode and size, odd
    addresses, memory indirect, read-modify-write, bit and bitfield operations in memory): the three agree.
  - `compare.sh` with `host.swap=0` on the little-endian build: the IIci ROM's 262,144 blocks the same in both
    byte orders. Gate: `pigate.py`, the Pi kernel unchanged.
  - `run_ops.s`: integer arithmetic and the condition codes, shifts and rotates (counts 0, 32 and more), multiply and
    divide (64-bit forms, overflow), BCD, bit operations and bitfields on registers, Scc/DBcc/Bcc, subroutines
    through registers and tables, link/unlk, movem, movep, cas, cas2, tas. Each result and the CCR are folded
    into d7. `tests/tracecmp.py BUILD TEST` finds the first instruction after which the hosted build and qemu-m68k
    differ (qemu one instruction per block with its CPU log; the hosted build with `host.depth=1 host.trace=1`;
    pairs the translator joins even at depth 1, such as move then ext, are stepped over).
  - It found a bug in the translator itself, on the Pi as well (commit 77a0402): `move.b #-128,d1` followed by
    `extb.l d1` is fused, and N was taken from the 8-bit immediate read as a 32-bit number, so it stayed clear.
    The only change in the Pi kernel this step makes, 2 bytes in `EMIT_move`; the gate's baseline moved with it.
  - Not compared, and why: flags the 68040 leaves undefined (N and Z after a divide overflow, N and V after
    abcd/sbcd/nbcd: the translator sets Z where qemu clears it) are cleared in the test before they are folded;
    `cmp2`/`chk2` (qemu-m68k's 68040 does not decode them) and `pack`/`unpk` (qemu-m68k takes the register form as
    one word and runs its adjustment word as the next instruction) are left out.
  - `run_fpu.s`: loads and stores in every format, extended included, arithmetic, rounding modes and precisions,
    conversions to integers, fcmp/fbcc/fscc/ftst, NaN and infinities, fmovem. The exact FPU (`psmac_fpu.c`, C code
    the translator calls) read the instruction and its operands at 68k addresses with plain pointers and took
    the PC from x18 in the saved frame: now its accessors add `emu68_guest_base` and swap, and `PSMAC_FPU_X_PC` is
    11 hosted. `mac.fpu=double` stores extended values through `Load96bit`/`Store96bit` (`math/96bit.c`), likewise
    plain pointers: accessor macros now, the same expressions on the Pi. `run.sh` runs every test with
    `mac.fpu=double` too, where the two builds must agree with each other (double precision differs from a 68040 by
    design).
  - Left out of `run_fpu.s`: `fdbcc` (qemu-m68k takes it as 4 bytes, not 6) and `fmovem` of more than one control
    register (qemu-m68k stores FPSR before FPCR; the manual and the exact FPU store FPCR first). qemu-m68k does not
    set the FPSR's exception bytes where the exact FPU sets INEX2 and inexact, so only its condition codes are
    compared (`tracecmp.py ... -D6` leaves out the register the test loads the raw FPSR into).
  - The translator sizes a unit at 64 words for each instruction of the configured depth. One exact-FPU
    instruction needs more, so `host.depth=1` overran its unit and corrupted the heap. Hosted, the room is at least
    16 instructions'; on the Pi only a depth below about 4 could meet this, and nothing sets one.
  - One temporary register fewer than on the Pi (x11 is the PC): `run_fpu.s` with `mac.fpu=double` makes the
    allocator flush four times ("flushing regs"), which costs speed, not correctness.
  - Exceptions. `M68K_Exception` (`M68k_ExceptionEntry.c`, the C function the translator calls to push a frame and
    fetch the vector) names x18 and x29 as register variables; hosted it has its own version that moves the PC
    (w11) and A7 (w29) in and out with explicit instructions and writes the frame through the guest base, swapped.
    The file is built with x11 fixed, as the Pi builds it with x18. The translator's debug traps (`svc #0x100` and
    the like, which `vectors.c` answers on the Pi) are `brk` hosted, since `svc` is a system call in a process; the
    host answers them in a SIGTRAP handler (`host_trap` in `host_main.c`) with the same dumps. `host.unimpl=1` sets
    `debug_not_implemented` (the Pi's diagnostic overlay): an opcode without code then dumps the AArch64 and 68k
    registers and the code around it through these traps, which is how the handler was tried, on both builds.
  - What a process may not run, found by the first supervisor test: a write to SR emits `msr daifset/daifclr` (the
    Pi's interrupts follow the 68k's IPL), which is SIGILL at EL0; hosted `msr_imm` gives a `nop` for DAIF, the
    same length, as the branches around it count words. The host's own interrupt delivery is phase 2's. A write to
    CACR or JITCTRL cleared x12 (on the Pi the JIT loop's last entry, so the loop looks the next block up); hosted
    x12 is the guest base, and `JIT_LOOP_BREAK()` (`hosted_emit.h`) is a `nop` there, `mov x12, xzr` on the Pi.
    `psmac_mmufault.c` read the running block from x12 too: Pi only now. Still to look at: `mrs` of
    `PMCCNTR_EL0` (movec of Emu68's own cycle counter register) traps in a process, and `CNTPCT_EL0` may (macOS
    gives user code `CNTVCT_EL0`).
  - `tests/sv_exc.s`, the first supervisor test. qemu-m68k's user mode cannot take an exception into the program's
    own vector table, so the test checks itself against the MC68040 User's Manual: it sets the VBR to its own
    table and takes trap #0/#5/#15 with different condition codes (the V/C swap of the stacked SR), illegal, an
    A-line word, divu.w and divu.l by zero, chk, trapv and trapt (format $2: the next PC and the instruction's own
    address), and a privilege violation from user mode (the frame on the interrupt stack, the user stack pointer
    kept, rte back into supervisor mode); a CACR write before them. D0 is the number of checks that failed.
    `run.sh` runs every `sv_*.s` on both builds and wants D0 = 0 and the same registers. All pass, both orders.
  - The Pi gate, made exact: GCC takes `__DATE__` and `__TIME__` from `SOURCE_DATE_EPOCH`. Without it, files
    compiled in different seconds give `__TIME__` strings the linker may or may not merge, and everything after
    them moves (6,412 bytes of `.text` "changed" once for that reason alone). `pigate.py` now also allows the
    version stamp (date and git hash of the commit the build directory was configured at). Both kernels are built
    from clean with the same epoch; the docstring says how (and how to make `--clean-first` regenerate
    `ppc_rom.h`). This step: Pi kernel unchanged.
  - Still open for 1b: the C-call thunk (v19-v26 hold the context, and the system's libraries, unlike the kernel's
    code, do not keep them: AAPCS64 preserves none of v16-v31); `MAP_JIT`; the timer and cycle-counter `mrs`
    above; more supervisor tests (MOVEC, MOVES, the stack pointers through MOVE USP and SR changes, interrupts once
    the host delivers them); the comparison with the Pi kernel under QEMU.
- 6 December 2026, the Mac's system layer (step 1b).
  - The driver's system calls moved behind `src/hosted/host_os.h`: writing, exiting, mapping memory (heap, JIT,
    the 68k's 4 GB), reading a file, the JIT memory's write/execute switch, the program's own address range (for
    `code_normalise`), the SIGTRAP handler and the entry point. `host_linux.c` is the development builds' (the raw
    system calls that were in `host_main.c`); `host_darwin.c` the Mac's. `host_main.c` is the same on both.
  - Compiler. Clang cannot fix v19-v26 or make x4-x10 callee-saved, which the kernel's options do and the
    translator relies on; GCC can, and Homebrew's GCC targets arm64 macOS. So the Mac build is
    `make -C tools/emu68host mac` with Homebrew's newest `gcc-N` (`MAC_CC=` to choose): the same sources and
    options less `-fno-pic`/`-fno-pie` (Mach-O executables are position-independent), plus `-funsigned-char`
    (Apple's ABI makes a plain `char` signed, the kernel's unsigned). Section 2 item 4's trampoline is not needed.
  - What the Mac does differently, all in `host_darwin.c`: libSystem calls (declared there with macOS's own
    constants, since the system headers clash with the freestanding `support.h`), each wrapped so v19-v26 survive
    it (libSystem is compiled for the platform ABI, which keeps none of v16-v31); `MAP_JIT` memory, kept writable
    and made executable only while a block runs (`pthread_jit_write_protect_np`, per thread; the run loop in
    `host_main.c` switches it); cache maintenance through `sys_icache_invalidate` (`support.c`'s three
    `arm_flush_*`/`arm_icache_invalidate` call `host_cache_sync` on Apple; on Linux and the Pi they are as before);
    the image range from the Mach-O header's segments; the trap handler reading the machine context through
    `uc_mcontext` (the thread state is in the same order as Linux's, the SR from the saved `__v[19]`, since
    `_sigtramp` may have used the live register by then).
  - Mach-O has no symbol aliases, which the translator uses for 45 opcode handlers (`EMIT_CMPA` for
    `EMIT_CMPA_reg` and the like). They are written `EMIT_ALIAS(...)` now (`M68k.h`): the same alias on the Pi
    and on Linux, a small function calling the target on the Mac. `host_run.S` names its symbol with Mach-O's
    leading underscore there.
  - Testing on the Mac without qemu or m68k binutils: `tests/mac-kit.sh` writes the test programs and the Linux
    builds' results into `tools/emu68host/tests/mac/` (committed, 17 files, 330 KB): for each translation test the
    hash of every block the little-endian build makes (exact FPU and `mac.fpu=double`), for each run test the
    registers it must end with (qemu-m68k's for `run_*`, the test's own for `sv_*`). The emitted code is the same
    length wherever the program is loaded (`EMIT_HostAddress` is always `movz` and three `movk`, and
    `code_normalise` zeroes addresses inside the image), so the Mac's hashes must equal Linux's.
    `make -C tools/emu68host mac-test` runs `tests/mac-test.sh` there and prints `ALL OK`. `make test` here checks
    that the kit is current.
  - Checked here: both Linux builds pass `make test`; every Mac source compiles with the cross GCC and `__APPLE__`
    (only libSystem's symbols are missing at the link, as expected); the Pi kernel unchanged (`pigate.py`). Not
    checked here (no macOS SDK in the container): Homebrew GCC's acceptance of the options, the link, `MAP_JIT`
    and the trap handler at run time. That is the owner's first run.
- 7 December 2026, the owner's first build on the Mac. Homebrew's GCC took every option and compiled every file; the
  link stopped at `clear_entire_dcache`, `invalidate_entire_dcache` and `trampoline_icache_invalidate`, routines
  `M68k_LINEF.c` defines as ELF-style assembly labels (Mach-O wants a leading underscore). Behind the link was a
  crash nothing had run into: what the translator emits for the 68040's CINV and CPUSH (which Mac OS uses for every
  cache flush) is EL1 work, `dc ivac` and set/way maintenance, given the 68k address itself, and the instruction cache
  form runs the rest of the block from a copy in `.bss`. None of that works in a process. Hosted now: the data cache
  forms emit nothing (a process's memory is coherent and has no DMA masters; the same for Emu68's DMA-range
  instruction), and the instruction cache forms set `host_icache_flush`, end the block as before, and the run loop
  does what the Pi's `invalidate_instruction_cache` does (the 68k cache model, the entry cache and the epoch) between
  blocks. The Pi's routines are `#ifndef EMU68_HOSTED`, so nothing is left to rename. `tests/sv_cache.s` runs every
  form (line, page, all; data, instruction, both) and code changed in memory and then flushed; it found the first
  `dc ivac` at once. Pi kernel unchanged.
- 7 December 2026, the owner's second and third runs on the Mac. Everything built and linked; every test then stopped
  with "could not read" its program. macOS's `read()` refuses a length above INT_MAX (EINVAL) where Linux shortens it,
  and the loader asked for the rest of the 4 GB guest in one call; `host_darwin.c` reads 1 GiB at a time. With that,
  18 of 19 agreed with the Linux builds (every translation hash, the FPU in both precisions, memory, the cache
  instructions), and `sv_exc` died with a bus error. The cause: for a format 0 exception the translator pushes the
  return address alone, `str x30, [sp, #-8]!`, before calling `M68K_Exception`, so the C function runs with SP 8 bytes
  off (format 4 pushes 24). Apple's cores fault on a misaligned SP base (SIGBUS); the Pi's EL1 has the check off and
  qemu-aarch64 does not make it, which is why no test had shown it. Hosted, both push 16 and 32 bytes, and the hosted
  `M68K_Exception` takes its two stack arguments as 64-bit values (Apple's ABI packs 32-bit stack arguments 4 bytes
  apart, which would have read `fault` from the upper half of `ea`'s slot). The hosted function now checks SP itself
  and stops with "not 16-byte aligned" (exit 72), so the Linux runs catch the next one: it caught the old code at once.
  Also tried, and ruled out: writes to the code memory while a block runs. `host.wx=1` makes the Linux build keep the
  Mac's rule (`mprotect` between writable and executable around every block, a report on SIGSEGV/SIGBUS); every run
  test passes with it. The translation hashes of blocks that take an exception changed (the kit is regenerated). Pi
  kernel unchanged.
- 7 December 2026, the owner's fourth run: `make mac-test` on the Mac (Apple Silicon, Homebrew GCC) printed ALL OK. The
  native build translates every block of every test program exactly as the Linux builds do, and every run test, the
  supervisor tests included, ends with the registers qemu-m68k's 68040 (or the test itself) gives. Step 1b's
  driver runs natively.

- 7 December 2026, phase 3 begun, the Power Macintosh first: its machine (`ppcsys`) has run natively since
  `run_gossamer`, needs no GCC and no hosted translator for the 68k, and so can be an application on the Mac before
  phase 2 is finished. `macos/Aurora68/` holds the engine and the application (its README is the record of what
  each part does). `engine/aurora_engine.h` is the C interface the plan names: create, run on a thread, the frame,
  keys and mouse, the disc, stop. Audio is not in it yet. `aurora_ppc.cpp` is the host `psmac_ppc.cpp` is on the Pi,
  and it is paced the same way: machine time at a G3/233's 67 instructions a microsecond, or 85 % of what this computer
  manages if that is less. The translator is optional, set up as `run_gossamer -jit` sets it up. The application is
  Swift with AppKit and one SwiftUI form, built by `build-app.sh` with the Command Line Tools alone. Checked on Linux:
  the engine with gcc and clang; pacing, status and refusals with a stand-in ROM; no data race under ThreadSanitizer
  across input, pause, restart, a disc change and stop; the translator attaching under qemu-aarch64. Two things were
  found that way. The flags between the two threads had been plain `volatile` (now atomic). A disc change had only
  waited 50 ms for the machine to be between slices; it now waits for the machine's thread to say so. Not yet tried:
  the Swift compile and the picture, both waiting for the owner's Mac and the real ROM.
- 7 December 2026, the owner's first runs of the application. It built with the Command Line Tools on the first try.
  The settings window could not be found again once closed, and Stop left an empty window. Now the settings are the
  application's home window, and the Macintosh's window exists only while it runs. Then Mac OS 9.2.1 started from the
  owner's install CD to the Finder in the application's window, at 640×480 with the speed set to 200 MIPS: the first
  Power Macintosh start on the Mac without QEMU. Next: a hard disk. A new blank image is attached to the running
  machine (`aurora_set_disk`), and the guest finds it at its next restart, because the machine asks every drive's
  size at reset. Drive Setup is to initialise it.
- 7 December 2026, the same afternoon: Mac OS 9.2.1 installed and running from a hard disk in the application. The
  owner made a blank image with New Blank Disk Image and started from the CD. Drive Setup initialised the emulated ATA
  disk ("AuroraPPC ATA disk") as Mac OS Extended, and Mac OS Install wrote the system to it: the first real use of the
  disk model's write commands, which until then had served only reads. The Macintosh then started from the disk to the
  Finder at 1280×960, chosen in the Monitors control panel of the display card. The interpreter alone was running it,
  translator off, at the speed set to 200 MIPS. Not yet: sound, networking, the translator in the application.
