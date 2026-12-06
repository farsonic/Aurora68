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
| One tree or a fork | One tree. A new build target, `TARGET=hosted`, beside `raspi64`, compiles the same `emu68/src` files | Every fix to the translator, the FPU or a device model then reaches the Pi and the Mac together. Hosted-only code goes behind `EMU68_HOSTED`, the way the fork's own code sits behind `PSMAC` (`emu68/AGENTS.md`) |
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
- `TARGET=hosted` in `emu68/CMakeLists.txt`: little-endian, a user-space program, no psmac. It builds the
  base files and the 68k translator.
- A driver `emu68-hosted` loads a flat 68k binary at a guest address, runs it and prints the registers at
  the end.
- Work in this phase:
  - the endianness helpers and the `rev` on every 68k access;
  - the guest base register;
  - the per-target register map (no x18);
  - the hosted `RegisterMapping.h`;
  - the C-call trampoline;
  - the JIT arena via `mmap`;
  - icache invalidation.
- Test: the same 68k programs on the Pi kernel under QEMU's `raspi3b` (the solo board, as `tools/jitrom.sh`
  runs its stand-in ROM) and on the hosted build, with the register dumps compared, instruction class by
  class.
- Gate: the Pi kernel's code sections unchanged.

**Phase 2: the solo board, hosted, headless.**
- psmac's machine files are compiled into `TARGET=hosted VARIANT=psmac`, with a host layer (`src/hosted/`):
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
