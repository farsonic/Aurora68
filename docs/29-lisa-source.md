<!-- SPDX-License-Identifier: MPL-2.0 -->
# 29. Lisa OS from its source: building it, dates, memory, other CPUs and speed

*14 December 2026.* With Lisa OS 3.1 installing and starting on the Lisa mode (docs/28), the owner asked for four
things: a way for each user to build Lisa OS from Apple's released source on a Mac or a Linux machine with one
command, since Apple does not allow the source or anything built from it to be passed on; current dates; more memory
and the 68020/030; and a faster 68000. This note records what reading the source found, what was done that day,
and what is planned. Nothing here quotes Apple's source: file and routine names and line numbers are given so that
a reader with their own copy can check, and the changes are described in our words.

## 1. The licence, and what follows from it

The source release is under the Apple Academic License Agreement (its `README`). In short: study, compiling,
modifying and running on hardware one owns or controls are allowed, for non-commercial academic or personal
purposes. Passing on the source, a modified source, or binaries built from it is not, in any form. The licence
does not mention patches. It also forbids publishing benchmark or performance results about the Apple Software.

What follows for this project:

- Every tool for the build is our own code under MPL-2.0. The user downloads the source from the Computer History
  Museum and supplies their own Lisa Workshop 3.0 disk images; the build runs on their machine and its output stays
  there.
- Changes to Apple's files go out, if at all, as our own descriptions or edit rules (a file, a routine, a constant,
  and a replacement we wrote), never as diffs, which would carry Apple's lines as context. Whether even such rules
  are allowed should be settled before they are published.
- No speed figures about Lisa OS built from the source are published here. The figures in docs/28 are about this
  emulator running the 1984 release disks.
- Other sources read, for facts only: the community build of the source (no licence), LisaEm (GPL-3), LisaFPGA (no
  licence). MAME's Lisa driver (BSD-3-Clause) and Musashi (MIT) may be used with attribution.

## 2. How Lisa OS is built

There is no Lisa Pascal compiler for a modern machine, and writing one (Lisa Pascal with Clascal, the Lisa object
format, intrinsic units, segments) would be a project of its own. Apple built Lisa OS on Lisas, with the Workshop:
its Pascal compiler and code generator, assembler, linker, segment renamer, intrinsic unit manager, alert compiler
and tool installer, driven by exec files (scripts of the keystrokes typed into the Workshop's menus). The release
carries two generations of these, one for the OS (`LISA_OS/OS exec files/`) and one for the Office System
(`LISA_OS/BUILD/`), and the installer disks' (`LISA_OS/APIN/`).

The order is: the OS interface libraries; the low-level libraries, installed into `INTRINSIC.LIB`; the
applications (compiled, linked, their alert files compiled, packed, installed as tools); the OS itself
(`SYSTEM.OS`, the shell, the boot loaders for each device, the configurable drivers); and last the release or
installer disks. A disk becomes bootable when the OS writes the boot blocks from the device's boot file, tagged
so that the boot ROM and the loader find them; copying the file is not enough.

Some pieces are not in the release: the segment packer (PACKSEG), parts of the Pascal run-time library, the
debuggers, a few OS libraries, the fonts, the LisaCalc tables, LisaGuide's scripts and the spelling dictionary.
They have to come from the user's own original disks, or be written anew. A community project built the release in
2023-24 this way, with some 80 small fixes and a new PACKSEG; its work has no licence, so only the fact that it can
be done is used here.

Two things about the kernel's own build are also missing, and only showed when the Office System would not run on
a kernel built from the release as it stands (docs/28, section 22): the exec files that gave each assembled file
its code segment (the segment renamer's job), and the settings of two build switches, which the release has as
its developers used them and not as the kernels on the 3.0 disks were built. Both were recovered from the layout
of Apple's own kernel. The release is also two small versions behind those kernels (13.3.1 against 13.3.3).

## 3. The one-command build: design

`tools/lisa/build-lisa-os.sh --src DIR --workshop DIR --os DIR --out DIR`, on macOS or Linux, needing a C compiler
and Python 3:

1. Check the prerequisites: the compiler, Python, `lisarun` built; the source archive, checked against our own list
   of hashes; the nine Workshop 3.0 disks, recognised by their volume names; the Office System disks for the pieces
   with no source. Say exactly what is missing.
2. Prepare the source: the files needed, renamed as the Lisa names them, line ends and text format converted to the
   Lisa's own (`.TEXT` files: a header, 1 KB pages, compressed indentation).
3. Apply our edit rules, each checked against a hash of the file it is for and an expected count, failing loudly.
4. Build a large ProFile image holding the Workshop, installed from the user's disks, and the prepared source. This
   needs our own Lisa file system writer: the volume's MDDF, its allocation bitmap, the s-file list, the catalog
   B-tree, file maps and the tags on every block.
5. Start `lisarun` in a script mode at its best speed, have the Workshop run our exec files, and wait for a marker
   file.
6. Read the outputs out of the image and make bootable disks, either by the Lisa itself (the installer exec files
   writing to emulated floppies) or by our writer.
7. Boot the result and check that it reaches the desktop with the right date.

Pieces to write, all ours: the file system reader and writer (the largest, 5 to 8 days), the text converter, the
edit-rule engine, a script mode for `lisarun` (type text, wait for the screen or for the disks to go quiet, swap
disks, save, exit with a status), exec files of our own, and a DiskCopy 4.2 writer. Estimate: 15 to 25 days if the
missing pieces are taken from the user's disks, more if they must be written.

**As built, 14 December 2026** (docs/28, section 23): the command exists, `tools/lisa/build-lisa-os.sh --roms DIR
--src DIR --workshop DIR --office DIR --out DIR`. It differs from the design above in three ways. The source is not
checked against a list of hashes as a whole; each edit rule carries the hash of the lines it replaces, so a copy
that differs where we change it stops the build, and one that differs elsewhere is the owner's business. Six
Workshop disks are needed, not nine: the last three hold what the kernel's build does not use. And nothing is
written to floppies: the kernel, the low-level drivers and the Clock built from source go straight onto a copy of an
Office System ProFile installed from the owner's disks, replacing Apple's files of the same names, which is what
the Pi's card takes. The check at the start lists everything missing at once; a step whose results are already
there, made from the same files with the same options, is not repeated; the last step starts the Lisa from the
result and waits for the desktop.

## 4. Dates

The COPS keeps the year as four bits counted from 1980, and Lisa OS takes 1981 to 1995 only: its clock code treats
1980 or earlier as an unset clock (`OS/source-clock`, `GET_TIME`), `SET_TIME` refuses a year past 1995, the
conversion to time stamps works from 1901 to 2030 (`LIBHW` `TIMERS`), and the Clock desk accessory's editor and a
desktop check have their own limits.

**Done today, in the emulator, with no change to Lisa OS** (`emu68/src/lisa/lisa_date.c`): the Lisa is given a
stand-in year in 1981-1995 whose calendar is the same as today's, the same weekday on 1 January and the same leap
day, so the weekday, month and day it shows are right and only the year is not. 2026 is shown as 1987 and 2027 as
1993. A leap year with no twin in that range (2028, 2032, 2036 and every 28 years after) is split at 1 March: the
first two months come from a common year starting on the same weekday, the rest from one whose 1 March falls on the
same weekday, and 29 February is shown as the 28th. `datetest` checks every day from 1981 to 2199.

The kernel takes the date, in order, from `lisa.date=YYYY-MM-DD` (with `lisa.time=HH:MM`) in `cmdline.txt`; else
from the later of `lisa-clock.txt`, which it rewrites every five minutes while the Lisa runs, and the newest file in
the card's root (a PC dates a file it copies there); else nowhere, and Lisa OS says its clock is not set. When the
Lisa's own clock is set from Preferences, the kernel moves its real time by as much as the Lisa's changed, and saves
it. `lisarun --date YYYY-MM-DD[THH:MM]` (or `--date now`) does the same on the host.

**In the source, 14 December 2026** (docs/28, section 20): `lisa-osbuild.sh --years real` builds a kernel and
low-level drivers that read the four bits as 2021 to 2036, the sixteen years that hold today and end where the time
stamps do (32-bit seconds from 1901 run out in February 2037). The year is made in one place, the drivers'
`ClockToDate`, which both the kernel's clock calls and the file system's time stamps go through; the kernel's own
limits move from 1995 to 2036 for intervals and to 2021–2036 for setting the clock. A clock never set still reads
as 1980, which the kernel takes for a dead battery; the emulator gives it the pattern of a real COPS whose battery
was lost, as the bits 0 are now 2028. The changes are rules (`tools/lisa/edits/years.edits`) applied as the source
is copied in, which name the lines they replace only by a hash. The Lisa then runs with real years
(`lisa.years=real`, `lisarun --years real`). The Office System runs on that kernel (docs/28, section 22): its
desktop accepts the years, and its Clock shows them and sets the day and the time. The Clock's year field took
only 81 to 95, a rule in the Clock program; a year typed there was read back as the year in 2021 to 2036 with the
same four bits (94 for 2026). That night the Clock was built from source (docs/28, section 23): built unchanged
its code is Apple's, byte for byte, and with three rules (`tools/lisa/edits/clock-years.edits`) its year field
takes 21 to 36 and sets a year of this century.

**The stamps, and the years after 2036, later that day** (docs/28, section 37). The release's notes give 2030 as
the last year of the two routines that turn a date into a time stamp and back (`LIBHW` `TIMERS`). Read through
and then run on the Lisa for every day the stamps hold (`tools/lisa/lisa-datecheck.sh`), they are good to the
stamps' end in 2037, with one fault that is Apple's and is in the shipped 3.0 as well: the last day of a leap year
comes back from a stamp as a day more than three centuries on. One rule in `years.edits` mends it.
`lisa-osbuild.sh --years YYYY` (2022 to 2049) builds for the sixteen years from YYYY, with the stamps counted from
1929, whose calendar is 1901's, so that they last to 2065 (`years-from.edits`, `clock-from.edits`;
`lisa.years=YYYY`, `lisarun --years YYYY`). Dates written by a system that counts from 1901 read 28 years late on
one built so, which is why it is a choice and not the default.

## 5. More memory

Two megabytes is a limit of the hardware and of the OS together. Each MMU segment's origin register holds 12 bits of
512-byte pages, 2 MB of physical memory. Lisa OS reaches real memory through a fixed window of 16 segments of 128 KB
(`OS` `MMPRIM`; `STARTUP` sets it up around lines 386-396), and many constants and both Pascal and assembler units
are derived from that window. Going past it means widening the emulated MMU and rearranging the OS's segment map
throughout: 15 to 30 days, with a high risk, and the debugger and MacWorks would need changes too. The realistic way
to give the Lisa more usable memory is a RAM disk outside the 2 MB, through a new disk driver, which the OS then uses
for swapping; that needs the build to work first.

The build works now, and a look at where a block read's time goes (14 December 2026) says the gain would be small
here: the emulated ProFile already answers from memory, with no seek and no rotation to wait for, and what is left
of a read is the Lisa's own driver and the handshake it paces itself. A RAM disk would save the same parts a real
one would only on real hardware. It stays research.

**A closer look, later the same day**, for whoever takes this up. The kernel's segment map (`OS` `MMPRIM`, the
constants at its head) gives every one of the 128 segments of the OS's context a use: user code and the
debugger's at the bottom, the kernel's code from 17, resident data, the 16 segments of the real-memory window from
85, the supervisor's stack and globals, the data segments of the running program, its stack, the shared segment,
the screen, I/O and the ROM. So a wider window has nowhere to go without taking segments from something else.
Against that, the window is used in few places: about a dozen expressions in the memory manager, the code loader's
helpers and one assembly equate turn a page number into an address in the window. A second window for the pages
past 2 MB, reached through one function in the place of those expressions, would be a smaller change than
widening the first, if 16 segments can be found for it in the OS's context and no segment of memory is ever let
lie across the 2 MB line. The other parts are as before: the emulated MMU has to take origins past 12 bits, in a
mode the changed kernel switches on (the boot ROM and Apple's boot loader write 12-bit origins that wrap, and
must keep working); the boot ROM sizes memory itself and stops at 2 MB, so the kernel has to be told of the rest
another way; and the memory manager's start-up, which makes one free area between what the loader put low and
what it put high, has to make a second one. None of it was tried. With a kernel build now taking minutes, it is
days of work, not weeks, but still the riskiest item here and the one with the least to show: Lisa OS pages to
disk, and the emulated disk answers from memory.

**Built, that night.** It was tried after all, and it took hours, not days, because one part of the plan above
was wrong and dropping it removed most of the work. A second free area cannot be given to the memory manager as
it stands: its compactor slides whatever lies between two free areas, it joins freed neighbours without asking
whether they touch in memory, and it finds a moved segment's registers by page number (`OS` `MM2`, `MM0`,
`MMPRIM`; docs/28, section 24.3, has the three in full). The manager wants one free area between the loader's
two ends, so the emulated hardware was made to give it that: a mode the changed kernel switches on, in which
origins are 16 bits wide, 128 more segments are decoded above the 24-bit space for a window on all of memory, and
the added memory's page numbers come in at the page where the loader's top part begins. The kernel then needs
about thirty lines at start-up and six small changes elsewhere (`tools/lisa/edits/mem.edits`), and the memory
manager none. `lisa-osbuild.sh --ram N` and `build-lisa-os.sh --ram N` build it, for an emulated Lisa with N MB,
3 to 15 (`lisarun --ram N`, `lisa.ram=N` on the Pi; 8 was the most until later that day, docs/28, section 27; and 128 with a second file of rules, `mem128.edits`, later still, section 34). The Workshop, the Office System and the Clock's build run on
it, and a test program is given the added memory (docs/28, section 24.6). What it is not: a Lisa. A kernel built
this way stops with a system error on a machine without the mode, and Apple's own kernel on a machine with it
sees 2 MB.

What the added memory buys is what was said above: less paging, on a machine whose disk already answers from
memory. One program's data is still bounded by its address space, sixteen data segment numbers of 128 KB, so the
gain is in how many programs and how much of each stay in memory at once.

## 6. The 68020 and 68030

Lisa OS was written for the 68000 and leans on it in a few places, all in the source:

- The bus error handler (`OS` `EXCEPASM`, `BUS_ERR`) reads the 68000's bus error frame, backs the PC up by an amount
  that depends on the instruction, and returns; it is how Lisa OS grows stacks and loads code segments. A 68020
  stacks a different frame (formats $A and $B) and continues the instruction itself.
- About twenty places build or assume the 68000's six-byte exception frame for RTE (process start, the mover, the
  NMI handler, drivers); a 68010 or later needs a format word there.
- Five places in user-mode libraries read the status register with `MOVE from SR`, which is privileged from the
  68010 on (`LIBFP` `X80MC` and `fpSQRT`, `LIBPL` `PASINIT`, `LIBDB` `QASM`, and one in LisaList).
- A 68020's instruction cache would need flushing on context switches, segment remaps and code loads.

**Done today, for testing**: Musashi's 68010, 68020 and 68030 are switched on, `lisa.cpu=68020` (or `68010`,
`68030`) and `lisarun --cpu` put one in the 68000's place, and a bus error on a 68020 or 68030 stacks a proper format
$B frame with the fault address and status word, which RTE takes back by running the instruction again.

The runs (docs/28, section 15) bore the reading out. As the chips are, all three stop early: the first wrong turn is
an RTE two bytes off, from the format word. With a test switch that gives the later chip the 68000's exception
frames and lets MOVE from SR run in user mode (`lisaSetCpuCompat`: on by default with the kernel's `lisa.cpu=`,
`lisarun --cpu-compat` on the host), the 68010, 68020 and 68030 all reach the Office System desktop from the release
disks and take a click. Later runs opened the Calculator and the Clock on each of them and got the 68000's answer to
12*12 on the same screen (docs/28, section 17.5). No real chip behaves like that; the switch shows that the frame format and MOVE from SR are
the first things in the way, not that they are the only ones. A faster 68000 gives the speed without touching Lisa
OS.

**Done later the same day, from source** (docs/28, section 21): `lisa-osbuild.sh --cpu 68020` builds a kernel with
the rules in `tools/lisa/edits/cpu020.edits`. It boots the Workshop on a 68020 and on a 68030 as the chips are, apart
from Apple's boot loader, which still gets the 68000's frames from the emulator until the kernel takes the bus error
vector. The list above was right, with one more item: the A-line handler for intrinsic unit calls comes ready-made in
`INTRINSIC.LIB`, so the kernel puts a small front before it. The instruction cache is the part left for real
hardware.

## 7. A faster 68000

Almost every delay in Lisa OS is either paced by I/O or by the VIA timers, which keep the Lisa's time in this
emulator whatever the 68000's speed, so they hold at any speed once an access to I/O costs the Lisa's bus time (as
it does since 13 December). Three loops are pure CPU time:

- `COPSCMD` (`LIBHW` `DRIVERS`), which sends a command to the COPS, drives the byte onto the port for a short CPU
  loop after it sees the COPS ready. At a high speed that is well under a microsecond. The COPS model takes a command
  driven at any moment of its ready window (and 12 µs after), checked at each VIA access, so the short hold still
  reaches it; see docs/28, section 15 for the runs that confirm it.
- The SCC start-up wait (`OS` `rs232`) is a spin while the oscillator settles; our SCC has no settle time, so it
  stays harmless.
- The six-second pause before a restart (`fsinit`, `GiveUpGhost`) only gets shorter.

## 8. Order of work

1. Dates in the emulator: done (section 4).
2. A faster 68000: checked from 1× to 64× (docs/28, section 15).
3. The 68020/030 test switch: done (section 6).
4. The one-command build. Done:
   - the file system reader (`tools/lisa/lisafs.py`): lists a floppy's or a ProFile's catalog and copies files
     out, learning the ProFile's block interleave from the tags' links;
   - `lisarun`'s script mode (`tools/lisa/lisascript.c`);
   - its first use, `tools/lisa/lisa-install.sh`, which installs the Office System from the owner's disks onto a
     new ProFile unattended and checks it (docs/28, section 17);
   - the Workshop's installation from the owner's disks (`tools/lisa/lisa-workshop.sh`), the text converter
     (`tools/lisa/lisatext.py`) and the writer for ProFile volumes (`tools/lisa/lisaput.py`);
   - a program written on the PC, compiled, linked and run by the Workshop, its output read back on the PC
     (`tools/lisa/lisa-buildtest.sh`; docs/28, section 18);
   - a 10 MB ProFile (`lisarun --profile-size 10`, `lisa-workshop.sh --size 10`), which holds the Workshop and
     all the source the kernel needs, so the kernel did not have to go a library at a time;
   - the kernel itself: `tools/lisa/lisa-osbuild.sh` copies the source in under its Lisa names, compiles and
     assembles the units in the order their sources give (`tools/lisa/lisasrc.py`), links the kernel with the
     release's link list and the Linker options `-O` and `+F`, checks it (`tools/lisa/lisaobj.py`), installs it
     as `SYSTEM.OS` and boots it to the Workshop (docs/28, section 19).

   - the low-level drivers, `SYSTEM.LLD`, from the release's `LIBHW/BUILDLLD` inputs with `-O`; and changes to
     the source on the way in, as rules that keep none of Apple's text (`tools/lisa/lisaedit.py`, `--edits`).

   - the kernel laid out as Apple's 3.0 kernels, so that the Office System runs on it: the two build switches
     Apple shipped with (`tools/lisa/edits/release.edits`), and the segment Apple's build gave each assembled
     file, which the release does not record and which was read from Apple's kernel (docs/28, section 22).

   - the one command itself, `tools/lisa/build-lisa-os.sh`: the check of everything needed, the Workshop, the
     kernel, the Office System, the Clock, the result put together and started (docs/28, section 23).

   Next: the boot loaders, the libraries and the rest of the Office System's programs, and a writer for floppies.
5. Real years in the source: done for the kernel, the drivers and the Office System's Clock, the first of its
   programs built from source (section 4; docs/28, section 23).
6. More memory: done for the emulated machine, 3 to 15 MB and then, with page numbers of 32 bits, to 128 MB
   (docs/28, section 34), with a kernel built for it (section 5; docs/28,
   sections 24 and 27). A RAM disk stays research, and of little use in the emulator, whose ProFile already answers from
   memory. A system error provoked with the wide mode on found a fault, since mended: the boot ROM drew its
   error picture into the added memory. Still open: a run on a real Pi (QEMU's Pi 3 booted it).
7. A 68020 and 68030 kernel from source: done for the kernel (section 6; docs/28, section 21). The caches stay
   off from reset, as nothing writes CACR, so nothing needs clearing. Still open: a run on a real Pi (QEMU's Pi 3
   booted it).
8. The dates to the end: the stamps checked on the Lisa and Apple's leap-day fault mended; the years after 2036 as
   a build option (section 4; docs/28, section 37).
9. A version number of one's own for the kernel, `--osversion A.B.C` (docs/28, section 37.2).
10. The first system library, `SYS1LIB`, from source: done unchanged, its code Apple's byte for byte (section 9;
    docs/28, section 38). Next: the other libraries; a packer.
11. A larger screen: done for the kernel, the drivers and the first system library, for whatever size the
    emulated machine offers (docs/28, section 41; docs/30, section 9). Next: a run on a Pi; the Workshop's
    console; the applications' own numbers, where they turn out to matter.

## 9. The first system library

*14 December 2026.* `SYS1LIB` is what every program of the Office System draws with: LisaGraf, the fonts, the
windows, the menus, the alerts, the scrap and the standard units. Programs are linked against it by number (library
file, segment, entry), so a build from source is of use only if it has Apple's layout exactly. It has: built
unchanged, each of its 23 segments is the size in Apple's own listing of the link, and the code of every one is,
byte for byte, that of the library the Office System 3.0 disks install (docs/28, section 38).

The release has the sources (34 Pascal units, 36 assembly files) and has lost the exec files that built them.
`tools/lisa/lisalib.py` works the build out from three files the release still has, read from the owner's copy and
not kept here: Apple's listing of the link (the inputs in order, the segments and their sizes), the exec file that
assembled the assembly files (each file's segment), and the exec file that linked the installer's cut-down library
(the Linker's map from the sources' segment names to the library's 23).

    tools/lisa/lisa-syslib.sh --roms DIR --src DIR --profile WORKSHOP.dc42 --pm WORKSHOP-pm.bin --out DIR \
        [--office OFFICE.dc42 --office-pm OFFICE-pm.bin] [--years real|YYYY] [--edits RULES]...

It wants a 10 MB Workshop disk (`lisa-workshop.sh --size 10`, or the one `build-lisa-os.sh` leaves in
`OUT/workshop`). It leaves `sys1lib.obj` and the Linker's listing, and says whether the segments are Apple's sizes.
With `--office` it compares the code with that disk's library, has the Workshop's IUManager make a library
directory (`INTRINSIC.LIB`) that knows the new file, puts both on a copy of the disk and starts the Office System
from it. `--edits` is for what this was built for, rules that change the library; the first came the same
night, for a larger screen (`--desktop`, docs/30, section 9).

Not done: the library is not packed as Apple's is on the Office System's disks (it takes about 290 pages more);
the one-command build uses it only with `--desktop`; the Pascal library it takes in and the other system
libraries are Apple's objects still.

## 10. The patches as a reference

Later on 14 December 2026 the rules of sections 4 to 6 were also put out as ed scripts that anyone with
the release can apply (`tools/lisa/patches`), and written up one by one, with how the 68020 kernel and the
two memory kernels work, what each asks of the machine, and whether the Workshop's compilers have source
(they do not): docs/30-lisa-patches.md.

The same night one more rule joined them, `bigdisk`, for ProFile drives of up to 128 MB, and with it the
build learnt to link a configurable driver, `SYSTEM.CD_PROFILE`, from source (docs/30, section 8). And two
more after it, `desktop` and `desktop-lib`, for a screen larger than the Lisa's (docs/30, section 9).

## 11. The cross compiler

*15 December 2026.* The owner asked for the build to use the Lisa Pascal cross compiler for the kernel's patching
and for making the disk, and to install it when it is missing. The compiler is TorZidan's LisaPascalCrossCompiler
(GPL-3.0, Python 3.10 or later, nothing to compile): a Pascal compiler and code generator, an assembler and a linker
for the Lisa's object files, written from the Workshop's behaviour. It is a separate program the build starts; none
of it is in this repository. `tools/lisa/lisa-lpcc-get.sh` fetches it when it is not there, into `build/lpcc`, as a
sparse checkout of its compiler, assembler and linker only (about 2 MB), at the commit the build was checked with.

What was checked, on the kernel exactly as `lisa-osbuild.sh` prepares it (the release's files under their Lisa names,
our rules made):

| | The Workshop in lisarun | The cross compiler |
|---|---|---|
| 62 units compiled, 34 files assembled | the longest step of the build | 16 seconds |
| the 92 objects, after the segment table | | the same, byte for byte |
| the four units that do not compile (LDLFS, LOADER, CDCONFIG, KEYBOARD, none part of the kernel) | fail | fail |
| `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.CD_PROFILE` | | the same, byte for byte; the jump table 502 3a5f6007ce3344d9 |
| the Clock (`APCL/CLOCK`), for 2037 and as the release has it | | the same; as the release has it, the same code as Apple's Clock |
| Aurora68's tools | | Aurora68, the Clock, Network and Lagoon the same (docs/28, section 57); the Mandelbrot and Colours not compared, since a Workshop build of their present sources was not at hand |

The whole build was then run as an owner would, `build-lisa-os.sh --home DIR --software off` with nothing but the
owner's ROMs, source zip and disks and no compiler on the computer: it fetched the compiler, took the libraries from the
disks, built the kernel, the Clock and the six tools here, installed the Office System, and the finished disk started
to the desktop with the six tools in its window.

The kernel check was made twice: once with the plain build's options, once with every option at once (128 MB, the
years from 2037, version 13.4.0, `--bigdisk`, `--desktop`), against the Workshop's results for the same options.

The compiler needs the Workshop's libraries as its "boot volume" (`Intrinsic.Lib`, `IOSPasLib`, `Sys1Lib`, `PRLib`,
`SysCall` and the others). They are plain files on the owner's Workshop disks 2, 4 and 6, and `tools/lisa/lisahost.py
boot` takes them from there; they are the files the Workshop's installation leaves on its ProFile, byte for byte.
The checkout carries copies of its own, which are not used: what the build is made from stays what the owner has.
The interface of the privileged system calls (`OBJECT/PSYSCALL`), which the Clock and the tools are compiled against,
comes from the kernel's own build.

`tools/lisa/lisahost.py` is the build's side of it: it lays the prepared files out under their Lisa names
(`SOURCE/FSINIT.TEXT` as a folder and a file), compiles and assembles a plan, and links, each with the compiler's
programs started under Python's `-I`. `lisa-osbuild.sh --lpcc DIR --libs DIR`, `lisa-clock.sh --lpcc` and
`lisa-lpcc.sh --libs` use it, and `build-lisa-os.sh` does so by default (`--compiler workshop` builds as before).

What still runs on the emulated Lisa, and why:

- The Office System's installation (step 3): Apple's own installer, from the owner's disks, which also lays out the
  disk as the Office System expects. A disk written by our own tools in its place is possible (`lisaput.py` writes
  files, labels and the catalog) but would need the installer's work on the desktop's files done by hand.
- The applications (step 7): the Office System copies them itself, so that Apple's protection treats them as any
  Lisa's owner's copies; nothing here touches that protection.
- With `--desktop`, the first system library: its compilation and link could move too, but its last step is Apple's
  IUManager, which puts the library into the library directory, and the cross compiler has no such program. The
  Workshop is installed only for this, and only with `--desktop`.
- The start of the finished disk at the end, which is the build's test. The Workshop's own boot test of the new
  kernel (`lisa-osbuild.sh`, step 5) is made only when that script is given the Workshop's ProFile.

Later the same day the Desktop Manager joined them: `lisa-filer.sh --lpcc` builds it here, the Workshop's program
byte for byte (as the release has it and with `--desktop`), once its merged segments are renamed in the objects and
six empty modules give its segments the Workshop's numbers. `build-lisa-os.sh` builds it so by default, with the
colour icons (docs/28-lisa.md, section 62).
