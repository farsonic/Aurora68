<!-- SPDX-License-Identifier: MPL-2.0 -->
# 31. Building the Lisa from source: a guide

*15 December 2026.* The owner was about to point a forum of Lisa owners at the `lisa` branch and promised a
write-up of the build. The pieces were all there (the card's read-me in `release/lisa/READ-ME-FIRST.txt`,
the build's own help, docs/28 to docs/30), but spread across several thousand lines written as a record,
not as a recipe. This is the recipe, start to finish, for someone with the source and nothing else of
ours. `tools/lisa/mkcard.sh` was written the same day so that the SD card's folder could be made from the
tree instead of coming from a zip of ours.

Nothing of Apple's is in this repository. Since 23 December 2026 it does hold a list of where those files can
be fetched from (`tools/lisa/lisa-sources.txt`, the Internet Archive's copies), and the build fetches what is
missing into your own folders; or you bring the Lisa's ROMs, Apple's source release and the disks yourself. What the build makes from them is for your own use: the source
release's licence lets you build it, not pass it on, and the same goes for disks made from Apple's.

## 1. What you need

**For the Lisa:** a Raspberry Pi 3B, 3B+ or 3A+, a microSD card (FAT32, any size from 64 MB; more for big
ProFiles), an HDMI monitor, a USB keyboard and mouse. The Pi 4 does not work yet (the kernel does not drive
its card reader).

**For building:**

- the kernel: a Linux computer. Ubuntu 24.04 is what it is built on; `dev/setup-linux.sh` installs
  everything (a cross compiler for 64-bit ARM, CMake, the device-tree compiler and a header Emu68 needs).
  On a Linux without apt (Bluefin and the other Fedora Atomic desktops, Fedora, Arch) the same script makes
  an Ubuntu 24.04 distrobox and installs into that (section 3);
- Lisa OS: Linux or macOS with a C compiler, Python 3.10 or later (the Lisa Pascal cross compiler, the
  default since 16 December 2026; 3.6 with `--compiler workshop`), git to fetch that compiler, and curl if
  the build is to fetch your files. A GCC for 64-bit ARM (`gcc-aarch64-linux-gnu` on Debian or Ubuntu, `brew install aarch64-elf-gcc`
  on a Mac) is optional: only the Mandelbrot tool's ARM half wants it;
- about 100 MB of disk for a Lisa OS build, more for big ProFiles (five times the ProFile's size).

**Your own copies of** (names as `build-lisa-os.sh --help` gives them):

| What | Files |
|---|---|
| The Lisa's ROMs | 341-0175 and 341-0176 (the boot ROM, revision H), 341-0290 (the floppy controller), 342-0172 (the floppy state machine's PROM), found by the part number in the file name |
| Apple's Lisa OS source | the Computer History Museum's 2023 release, as its zip or unpacked |
| Lisa Workshop 3.0 | disks 1 to 6, DiskCopy 4.2 images |
| Lisa Office System 3.0 | disks 1 to 5, DiskCopy 4.2 images |
| Applications (optional) | LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaList, LisaProject, LisaTerminal, others for Office System 3: disk images, loose or in zips |

## 2. The source

```bash
git clone -b lisa --recurse-submodules https://github.com/farsonic/Aurora68.git
```

The kernel needs the three submodules under `emu68/external`; in a clone made without the option, run
`git submodule update --init` in it.

## 3. The kernel

On Debian or Ubuntu, in the clone:

```bash
sudo dev/setup-linux.sh
```

**On Bluefin** (23 December 2026, the owner's "instructions need to also include Bluefin linux"). Bluefin
keeps its own system read-only, so apt and dnf are not there to install into; its developer guide puts a
project's tools in a container instead, distrobox for the terminal. Run the script as yourself, without
sudo:

```bash
dev/setup-linux.sh
```

It makes an Ubuntu 24.04 distrobox named `aurora68` (once; `AURORA68_BOX` names another), installs the
same packages inside it, and says so. Everything from here on, the kernel and Lisa OS alike, is run inside
the box, where your home folder, the clone and `~/lisa` are the same files as outside:

```bash
distrobox enter aurora68
```

The box is Ubuntu because the kernel wants Ubuntu 24.04's GCC 13 for 64-bit ARM with its headers, which
Fedora does not package (a kernel built with a newer GCC failed on real hardware). Copy the results to the
card from Bluefin itself. Any other Linux without apt but with distrobox works the same way.

```bash
cmake -S emu68 -B psmac-build -DCMAKE_TOOLCHAIN_FILE="$PWD/emu68/toolchains/aarch64-linux-gnu-13.cmake" -DTARGET=raspi64 -DVARIANT=psmac -DCMAKE_BUILD_TYPE=Release
```

```bash
cmake --build psmac-build -j4
```

The toolchain file is named by its full path (`$PWD`): CMake 3.28 looks for a relative one in the build
folder and then in `emu68`, finds neither, and stops with "Could not find toolchain file" and, after it,
"CMAKE_MAKE_PROGRAM is not set" (the owner's first build on Bluefin, 23 December 2026; this guide had the
relative path until then). The result is `psmac-build/Emu68.img.gz`. One kernel serves the Macintosh and the Lisa; `mac.cpu=lisa` in
`cmdline.txt` picks the Lisa. It reports the commit it was built from (`git:` and seven hex digits), which
the Aurora68 tool on the Lisa shows; run the `cmake -S` line again after a pull so that it is the new one.

## 4. The SD card

```bash
tools/lisa/mkcard.sh ~/lisa-card
```

That folder gets the kernel (as `kernel8.img`), `config.txt`, `cmdline.txt`, the read-me, `get-firmware.sh`,
an empty container (`aurora68.cpio`, which `config.txt` names), an empty 5 MB ProFile and the licences.
Then:

1. Format the card as one FAT32 partition and copy everything inside `~/lisa-card` to its root.
2. In the card's root, run `sh get-firmware.sh`. It fetches the Pi's boot files and the WiFi and Bluetooth
   firmware from the Raspberry Pi's own repositories and checks each against its SHA-256.
3. Copy your four ROM files into the card's root.

From here there are two ways on.

## 5a. Apple's own Lisa OS, installed on the Pi

Copy the five Office System disk images to the card's root, named so that they sort in disk order, start
the Pi, hold Apple-3 then Apple-2 during the self-test to start from the floppy, and install as on a Lisa.
`READ-ME-FIRST.txt` on the card goes through it click by click. This gives Apple's Lisa OS as it was: 2 MB,
720 by 364, the years 1981 to 1995.

## 5b. Lisa OS built from source

Everything Aurora68 adds to Lisa OS (real years, more memory, big ProFiles, the larger desktop, a 68020 or
68030 kernel, Aurora68's tools) comes from this. One folder for all of it is simplest:

```bash
tools/lisa/build-lisa-os.sh --home ~/lisa --check
```

That makes `~/lisa/roms`, `src`, `workshop`, `office`, `software` and `out`, fetches what is missing from
`tools/lisa/lisa-sources.txt` (the ROMs, the source release, the Workshop and Office System disks, and
LisaWrite, LisaCalc, LisaDraw, LisaGraph and LisaList; about 15 MB, curl needed), compares each file with
the checksums of the files the build was tested with, and runs nothing else. A list of your own in
`~/lisa/sources.txt` is used in its place (`tools/lisa/lisafetch.py` describes the format), and
`--fetch off` fetches nothing: then put your files in those folders yourself (any names: disks are known by
their volume names, ROMs by their part numbers) and run the check again until it passes.

Then build. The configuration of the picture in `docs/img/lisa-pi3-desktop.png`:

```bash
tools/lisa/build-lisa-os.sh --home ~/lisa --ram 128 --disk 100 --desktop 1440x720,tall --years 2037 --osversion 13.4.0
```

What happens, in order, all on the computer and with no Lisa needed:

1. **The Workshop.** `lisarun` (Aurora68's Lisa, the same code as the Pi's, built for the PC) installs Lisa
   Workshop 3.0 from your six disks onto an emulated ProFile.
2. **The kernel.** Apple's source files for the Lisa OS kernel and drivers are copied onto that ProFile with
   Aurora68's patches applied, and Apple's own Pascal compiler, assembler and linker, running on the emulated
   Lisa, compile and link them, driven by `lisarun`'s script mode (docs/28, section 17.2).
3. **The Office System** is installed from your five disks onto a new ProFile of the size asked for, and the
   new kernel and drivers replace Apple's on it.
4. **The Clock** is built from source (for the real years), then **Aurora68's tools** (the Aurora68 tool,
   Mandelbrot, Aurora68 Clock, Aurora68 Network, Aurora68 Terminal, Lagoon, Aurora68 Colour, Christmas
   Tree, LisaDig with its questions, Aurora68 Pictures, Aurora68 Sound, Aurora68 Radio), in Lisa Pascal on
   the same Workshop.
   Your pictures (`--pictures`, or a `pictures` folder in `--home`) are made into Lisa pictures, and your sounds
   (`--sounds`, or a `sounds` folder in `--home`) into sounds for the Lisa's sound card, and put on last.
5. **The applications** in `software` are copied onto the new ProFile by the Office System itself, as their
   owner would have done, and each is opened once. Apple's copy protection is left as it is.
6. **With `--desktop`:** the first system library (QuickDraw, windows, menus) and the Desktop Manager are
   built from source too, without their fixed 720 by 364.
7. **A test start:** the finished ProFile is started once to the desktop, and a picture of it is kept in
   `out`.

At the end are `~/lisa/out/lisa-profile.dc42` and `lisa-pm.bin`, and a line of words for `cmdline.txt`
(here `lisa.floppy=none lisa.years=2037 lisa.ram=128 lisa.screen=1440x720,tall`). Copy the two files over
the ones on the card, take any Office System disk images off it, and add the words to `cmdline.txt`, which
stays one line.

The main options (`build-lisa-os.sh --help` has them all):

| Option | What it gives | The word for `cmdline.txt` |
|---|---|---|
| `--ram N` | Lisa OS for N MB, 3 to 128 | `lisa.ram=N` |
| `--disk N` | a ProFile of 10, 15, or 16 to 127 MB (above 15, the ProFile driver is rebuilt) | none |
| `--desktop WxH[,tall]` | a system that takes a larger screen | `lisa.screen=WxH[,tall]` |
| `--years YYYY` | the sixteen years from YYYY (2022 to 2049); without it, 2021 to 2036 | `lisa.years=YYYY` or `real` |
| `--cpu 68020` or `68030` | a kernel for that processor (not the 68000) | `lisa.cpu=68020-loader` |
| `--osversion A.B.C` | the version the kernel reports | none |
| `--software DIR` | the applications' disks | none |
| `--tool off` or a list | leave out some or all of Aurora68's tools | none |
| `--pictures DIR` | pictures for Aurora68 Pictures: JPEG (not progressive), PNG, PPM; `~/lisa/pictures` by default | none |
| `--sounds DIR` | sounds for Aurora68 Sound: MP3, FLAC, Ogg Vorbis, WAV, AIFF (not .m4a); `~/lisa/sounds` by default | `lisa.sound=3` (the card's slot; it is there without the word), `mac.audio=hdmi` or `jack` |
| `--stations FILE` | stations for Aurora68 Radio, `[Group]` and `Name = http://...` lines (`tools/lisa/mkstations.py check FILE` shows them); `~/lisa/stations.txt` by default, else Aurora68 Play's 40 | as `--sounds` (the radio needs the network too, section 6) |
| `--vsrom FILE` | build as your own Lisa (its serial number), for a disk for a real Lisa | none |

**Building again** after `git pull`: the same command with the same `--out` (or `--home`) does only the
steps whose files or options changed. A new ProFile is a new disk: the old pair is kept beside it as
`.old` until the run after, so copy off anything you wrote on it first.

**The patches** are in `tools/lisa/patches/` as ed scripts (line numbers and new lines only, so none of
Apple's text), with each source file's SHA-256; `tools/lisa/patches/README.md` says how to apply them
outside this build. docs/30 explains each one.

## 6. The network and the time (optional)

The Lisa's network card is a program for the Pi's ARM from Riptide (github.com/farsonic/riptide, branch
`lisa-port`): `make -f Makefile.lisa arm AURORA68=/path/to/Aurora68` makes `build/lisa/lisa-net.a68`; put it
in the card's root. Add `wifi.ssid=NAME wifi.psk=PASSWORD wifi.country=XX` (your country's two letters) to
`cmdline.txt` and take `wifi=off` out; a Pi with a wired port uses the cable when it is in. "Aurora68
Network" on the Lisa's desktop shows the network's state and keeps its settings: the card or a serial line
(SLIP), and the address by DHCP or by hand. "Aurora68 Terminal" has `ping`, `ping6`, `telnet` (with a
BBS's colours) and `lookup`. Both need Riptide's `lisa-port` of 16 December 2026 or later for the address
by hand (`make -f Makefile.lisa native` makes the Lisa's own `LisaTCP.n68` from the same tree).

For **Lagoon** (network shares: SMB, AFP, NFS) the card program is built with Lagoon's source as well:
clone github.com/farsonic/Lagoon (branch `lisa-port`) and add `LAGOON=/path/to/Lagoon` to the same `make`.
The Lagoon tool on the desktop then lists servers, connects to `smb://host/share` and copies files both ways
(docs/28, section 51). Since 28 December 2026 it shares the card with the other network tools (docs/28, section
97): build the card program again from Riptide's `lisa-port` after that date, or the new tool says the network
has no file service.

With a network the kernel also sets the Lisa's clock from a time server: `lisa.tz=+10` (or a rule with
summer time) gives the time zone. Aurora68 Clock's Time Zone... chooses one on the Lisa by region and place, as
Linux does; the kernel keeps that choice in `lisa-tz.txt` on the card and uses it before `lisa.tz=` (docs/28,
section 72). With `remote=on remote.token=WORD` (eight characters or more),
`tools/aurora68.py` on another computer can take screenshots, click and type, and move files and disk
images to and from the Lisa (docs/13).

## 7. What has been tried where

The whole build has run on Linux many times, and on the owner's own computer. On an Apple Silicon Mac
its first run stopped compiling `lisarun` (clang lacks two GCC built-ins); that was fixed and checked with
clang on Linux (docs/28, section 29.4). The kernel with these disks has
run in QEMU's Raspberry Pi 3 and on the owner's Pi 3 Model A+ (the picture). Not yet: the Pi 3B and 3B+
with the built disks, the 68020 and 68030 kernels with the big disk and the larger screen together, any
disk on a real Lisa, and Riptide's network card on wired Ethernet. docs/28 has the record of each step,
docs/29 the plan of the source build and docs/30 every patch.
