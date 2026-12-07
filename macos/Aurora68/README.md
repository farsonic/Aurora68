# Aurora68 for macOS (native)

Aurora68's Power Macintosh G3 as an ordinary Mac application: the same PowerPC core and chips the Pi
kernel runs with `mac.cpu=ppc` (`emu68/src/ppcsys`), in a window, with no QEMU and no Pi kernel. This is
phase 3 of `docs/native/01-plan.md`, begun 7 December 2026. The 68k solo board joins behind the same
engine interface once phase 2 runs it natively.

## What it does now

- A Beige G3 with 64 to 768 MB of memory, a CD-ROM drive and up to two ATA hard disks. Its display is the
  card of our own that the Pi uses (`docs/ppc/09-display-card.md`), with the usual Macintosh sizes from
  640×480 to 1440×900 (and 1600×1200 and 1920×1080 if you turn them on). You choose the size in the guest's
  Monitors control panel, and the window follows.
- An ADB keyboard and mouse:
  - The keyboard goes to the Macintosh while the window is in front.
  - Click in the window to give the mouse to the Macintosh. Control-Command gives it back.
  - While the mouse is held, Command-key combinations go to the Macintosh, so Command-Q there quits the
    guest's program. Release the mouse to use Aurora68's own menus by key.
  - The right button is a Control-click.
- NVRAM and parameter RAM are kept between runs in `~/Library/Application Support/Aurora68/`. The log
  goes to `~/Library/Logs/Aurora68.log` (Machine ▸ Log).
- Machine time is paced to real time, as on the Pi: a G3/233 (67 million instructions a second), or
  slower if this Mac cannot keep up. The title bar shows the screen size and the rate.
- The PowerPC translator (`docs/ppc/08-speed.md`) can be turned on in Settings. It is off by default, as
  on the Pi, until it has been tried on more than the CD start.

Not yet: sound, networking, the 68k machine, a signed and notarised build.

## Building

On a Mac with macOS 12 or later and the Command Line Tools (`xcode-select --install`), from the
repository's root:

```bash
macos/Aurora68/build-app.sh
```

```bash
open build/aurora-native/Aurora68.app
```

It needs no Homebrew and no Xcode project. The engine is C++ for Apple's clang; the window is Swift. The
application is signed ad hoc for your Mac, without the hardened runtime, so the translator can map its
code memory (MAP_JIT) without an entitlement.

## Using it

1. The application opens on its settings. Choose the ROM, the Beige G3's 4 MB ROM with checksum 79D68D63. It is yours, and it
   is not part of Aurora68.
2. For a first start, choose a Mac OS install CD image (.iso, .cdr or .toast: 2048-byte sectors; a raw
   2352-byte image is refused by name). Start it to the Finder, then make a hard disk with Machine ▸ New
   Blank Disk Image… (1 to 8 GB: a Beige G3 starts only from a volume within the first 8 GB; a sparse file,
   so it takes only the room the guest writes). The disk is attached to the running Macintosh and found when
   it restarts (the application offers to restart it). Start again from the CD, initialise the disk with
   Drive Setup (in the CD's Utilities folder), then run Mac OS Install onto it. `docs/ppc/media.md` and `docs/ppc/07-macos9.md` say which CDs have been tried,
   and `tools/ppc/mkdisk.py` makes a startup disk from an unpacked System Folder.
3. Start (the button in the settings window, or ⌘R). The settings window goes away and the Macintosh's
   window appears. It exists only while the Macintosh runs. Stop (⌘.), its close button, or Shut Down in
   Mac OS ends the run: the window closes, NVRAM is saved, and the settings come back. The other commands
   are Restart (⌥⌘R), Pause (⌥⌘P), Insert Disc… (⌘O) and Eject Disc (⌘E). Settings are also in Aurora68 ▸
   Settings… (⌘,) and Machine ▸ Settings…. The application stays open with no windows; its Dock icon brings
   the right window back.

### Without a window

`aurora-cli` runs the same engine from a shell. It prints the log and a status line each second, and can
write the last picture as a PPM. It is the thing to run for a bug report. It is built beside the app
(`build/aurora-native/engine/aurora-cli`, and inside the bundle). On Linux, build it with
`make -C macos/Aurora68/engine`.

```bash
build/aurora-native/engine/aurora-cli G3.rom --cd MacOS9.iso --seconds 90 --shot shot.ppm
```

Options:

- `--hd IMAGE`, `--hd2 IMAGE`
- `--ram MIB`, `--speed N`
- `--storage PATH` (NVRAM between runs)
- `--jit`, `--hd-read-only`, `--large-modes`
- `--click-at SECONDS` (a mouse click at that second)

## How it is put together

| Path | What |
|---|---|
| `engine/aurora_engine.h` | The engine's C interface: create, start, stop, the picture, keys and mouse, the disc, the status. One machine per process. |
| `engine/aurora_ppc.cpp` | The host around the machine, as `psmac_ppc.cpp` is on the Pi. It covers the ROM, disks and NVRAM as files, the clock and the display card, and the machine's thread: slices of 1 ms of machine time, sleeping when ahead of real time, input queued from the application's thread, and pictures at most 60 a second. |
| `engine/aurora-cli.cpp` | The engine without a window. |
| `engine/Makefile` | `libaurora.a` and `aurora-cli`, from the same `ppcsys` sources the kernel compiles. |
| `App/Aurora68App.swift` | The application: settings (SwiftUI), the window (a layer showing each picture as a CGImage), keys (macOS's key codes are ADB's but for the arrows and the right-hand modifiers), the mouse, menus. |
| `build-app.sh` | Builds both and makes the bundle. |

## What was tested where (7 December 2026)

- **The owner's Mac (Apple Silicon), the first afternoon:**
  - The application built with the Command Line Tools.
  - Mac OS 9.2.1 started from its install CD to the Finder.
  - Drive Setup initialised a blank disk image made with New Blank Disk Image, and Mac OS Install installed to it.
  - Mac OS 9.2.1 then started from the hard disk at 1280×960, on the interpreter at 200 MIPS.

- **Linux (x86-64, gcc and clang):** the engine and `aurora-cli` build with `-Werror`.
  - With a stand-in ROM, the thread runs and is paced at 67 MIPS, with the rest of each second asleep.
  - The status is right, and a wrong ROM or a missing disc image is refused with the reason.
  - Under ThreadSanitizer, input, pause, restart, a disc changed while running and stop show no data race.
- **aarch64 under qemu-user:** the translator attaches and runs.
- **Not tested yet:** the PowerPC translator in the application, the 9.2.2 update, long sessions, and the display
  card's own pointer (`docs/ppc/09-display-card.md` section 4): Mac OS should now hand the pointer to the card
  instead of drawing it into the picture. If it does not, it draws it itself, as before.
