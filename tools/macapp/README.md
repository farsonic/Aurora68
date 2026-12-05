# Aurora68 Emulator: the Pi kernel on the development Mac

Written 5 December 2026. The owner wanted to try a change on the Mac before the card goes into a Pi: one
application for both machines, the 68k Macintosh and the Power Macintosh, with settings for memory, the screen
size, the ROM, the disk images and file sharing.

It runs the same `kernel8.img` the Pi starts, unchanged, in QEMU's Raspberry Pi 3 model (`-M raspi3b`), on the solo
board (`mac.board=solo`: no Macintosh around the Pi, as `tools/run-solo.sh` runs it). A native port was considered
and left for later (the owner, 5 December 2026): the kernel is big-endian bare-metal AArch64, and Emu68's 68k
translator has no little-endian form, so on the Mac it runs inside an emulated Pi. What this tests is therefore
the kernel itself, its options and the Macintosh software; not the timing of a real Pi, the SE's own hardware
(screen, SCSI, sound, floppy), WiFi or Bluetooth. QEMU's Pi has no sound.

## The parts

| File | What |
|---|---|
| `Aurora68Emulator.swift` | The application (SwiftUI, macOS 12+): the 68k/PowerPC switch, the settings, Start and Stop (also in the Machine menu, Cmd-R and Cmd-.), the log. It writes the settings as JSON and starts the runner. |
| `aurora68-qemu.py` | The runner (Python 3, standard library only): prepares the files and starts QEMU and the network helper. It runs without the application too, and is what was tested on Linux. |
| `build-app.sh` | Makes `build/macapp/Aurora68 Emulator.app` with `swiftc`, no Xcode project. |

## Building and running it

On the Mac, once:

```
xcode-select --install          # swiftc and python3
brew install qemu               # qemu-system-aarch64
```

Then, from the repository (after building the kernel, see CLAUDE.md "The kernel on a Mac", and `make -C mac` for
the declaration ROM):

```
tools/macapp/build-app.sh
open "build/macapp/Aurora68 Emulator.app"
```

Without a kernel built in the tree, give it a release instead; its `kernel8.img` and `aurora68.declrom` go inside
(without arguments it looks for the newest `Aurora*-X.zip` or folder in `dist/` and `~/Downloads`):

```
tools/macapp/build-app.sh ~/Downloads/Aurora68-0.21.zip
```

`build-app.sh KERNEL DECLROM` puts another kernel (a release's `kernel8.img` will do: it is gzip, the runner
unpacks it) and declaration ROM into the application as its defaults; the Advanced tab can point at any other
kernel, so a fresh build is tried without rebuilding the application.

The first start fetches `bcm2710-rpi-3-b.dtb` (Raspberry Pi firmware, from the address and with the checksum in
`tools/get-firmware.sh`) into `~/.aurora68-emu`; it is not shipped.

## What each setting becomes

| Setting | Kernel option or QEMU argument |
|---|---|
| 68k: IIci ROM | the initrd (the raw 512 KB ROM, 368CADFE; the runner reads the checksum and refuses another ROM, naming it) |
| 68k: declaration ROM | `mac.declrom=` (empty: the one inside the application) |
| 68k: disks | `mac.scsi0=`, `mac.scsi1=` (System 6/7 images, read and written in place) |
| 68k: memory | `mac.ram=` (Automatic: the kernel's choice, up to 128 MB) |
| PowerPC: G3 ROM | the initrd (the 4 MB Beige G3 ROM, 79D68D63) |
| PowerPC: disk, CD | `mac.hd=`, `mac.cd=` |
| PowerPC: memory | `mac.ram=` (a sum of at most three of 8/16/32/64/128/256 MB; Automatic: the kernel's choice) |
| PowerPC: translator | `mac.jit=on` |
| PowerPC: NVRAM | `mac.nvram=~/.aurora68-emu/aurorappc-nvram.bin` (kept between runs, made empty the first time) |
| Screen | `-global bcm2835-fb.xres=W -global bcm2835-fb.yres=H`: the Pi's HDMI mode, which both machines take |
| Window | `-display cocoa,zoom-to-fit=on[,zoom-interpolation=on][,full-screen=on]`: the Mac's window can be resized and its picture is scaled to it (the Mac's own resolution stays the Screen setting), smoothly with QEMU 9.0 or later, and started full screen if asked. In the QEMU window's own menus, View has Enter Fullscreen (Cmd-F) and Zoom To Fit at any time |
| Network | `mac.net=` and `tools/pinet.py ... peer`: an Ethernet to a peer at 192.168.68.1 that hands out 192.168.68.2 by DHCP (no route to the internet) |
| File sharing | `PINET_FORWARD=445=127.0.0.1:445,548=127.0.0.1:548`: Lagoon on the emulated Mac reaches this Mac's own File Sharing (System Settings, General, Sharing) at smb://192.168.68.1 or afp://192.168.68.1 |
| Remote control | `remote=on remote.token=T` and `PINET_KERNEL=PORT`: the kernel's page at http://127.0.0.1:PORT/, and `tools/aurora68.py --url http://127.0.0.1:PORT --token T ...` (docs/13) |
| Extra options | appended to the kernel's command line as they are |

Always on: `enable_cache debug mac.board=solo bt=off wifi=off mac.semihost=1`, a USB keyboard and mouse on a hub,
four cores and 1 GB as on a Pi 3. The kernel's command line is split at spaces, so every chosen file is given
through a link in `~/.aurora68-emu/links/` (a home folder with a space in its name moves the work folder to
`/tmp/aurora68-emu-UID`).

The log in the window is the kernel's serial console; it is also kept in `~/.aurora68-emu/emu68.log`, with
`pinet.log` (every frame) and `miniuart.log` beside it.

## The runner alone

```
python3 tools/macapp/aurora68-qemu.py --settings settings.json [--display none] [--seconds N]
```

`settings.json` has the keys listed at the top of the script (the application writes the same file to
`~/Library/Application Support/Aurora68 Emulator/settings.json`). Tested on Linux (QEMU 8.2.2, 5 December 2026):
the 68k machine with System 7.1 reached the Finder in 28 seconds at 800x600 with 32 MB, its MacTCP pinged the
peer through pinet; the PowerPC path with a blank 4 MB file for the ROM (no G3 ROM on that machine): the kernel took
`mac.cpu=ppc`, the disk, a new NVRAM file and the translator, gave the Macintosh 640 MB and started the core.
The application itself was written without a Mac to compile it on: the first build on the owner's Mac is its
first test.
