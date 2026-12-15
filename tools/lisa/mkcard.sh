#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/mkcard.sh - lay out the files for a Raspberry Pi 3's SD card in the Lisa mode, from this source
# tree: the kernel, config.txt, cmdline.txt, the read-me, get-firmware.sh, an empty container, an empty
# ProFile and the licences. Nothing of Apple's goes in; the ROMs, the disks and the ProFile built by
# build-lisa-os.sh are the owner's to add (docs/31-lisa-build.md).
#
# Backstory (15 December 2026): until then the card's files reached the owner as zips made by hand
# (Aurora68-Lisa-Pi3-*.zip, docs/28-lisa.md section 23.5). The owner was about to point a forum at the
# lisa branch, and a reader who builds from the source needs the same folder without a zip from us. This
# makes it the way those zips were made; the empty container is the 512-byte cpio trailer they carried.
#
#   tools/lisa/mkcard.sh OUTDIR [--kernel FILE]
#
#   OUTDIR      a folder that does not exist yet, or an empty one; copy what is in it to the card's root
#   --kernel    the kernel image to use (default: psmac-build/Emu68.img.gz, unpacked, after
#               cmake -S emu68 -B psmac-build ... and make -C psmac-build; see docs/31-lisa-build.md)
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
out= kernel=
while [ $# -gt 0 ]; do
    case "$1" in
    --kernel) kernel=$2; shift 2 ;;
    -h|--help) sed -n '/^#   tools\/lisa\/mkcard.sh/,/^set -e/p' "$0" | sed '$d' | sed 's/^# *//' >&2; exit 2 ;;
    -*) echo "mkcard.sh: unknown option $1" >&2; exit 2 ;;
    *) [ -z "$out" ] || { echo "mkcard.sh: one folder only" >&2; exit 2; }; out=$1; shift ;;
    esac
done
[ -n "$out" ] || { echo "usage: tools/lisa/mkcard.sh OUTDIR [--kernel FILE]" >&2; exit 2; }
if [ -e "$out" ] && [ -n "$(ls -A "$out" 2>/dev/null)" ]; then
    echo "mkcard.sh: $out is not empty; give a new folder" >&2; exit 1
fi
if [ -z "$kernel" ]; then
    kernel="$top/psmac-build/Emu68.img.gz"
    [ -f "$kernel" ] || { echo "mkcard.sh: no $kernel; build the kernel first (docs/31-lisa-build.md) or give --kernel" >&2; exit 1; }
fi
[ -f "$kernel" ] || { echo "mkcard.sh: no such kernel: $kernel" >&2; exit 1; }
mkdir -p "$out/LICENSES"
case "$kernel" in
*.gz) gunzip -c "$kernel" > "$out/kernel8.img" ;;
*) cp "$kernel" "$out/kernel8.img" ;;
esac
for f in READ-ME-FIRST.txt READ-MORE-MEMORY-FIRST.txt cmdline.txt config.txt; do
    cp "$top/release/lisa/$f" "$out/$f"
done
cp "$top/tools/get-firmware.sh" "$out/get-firmware.sh"
# The empty container config.txt names: a cpio "newc" archive holding only its trailer, padded to 512 bytes.
python3 -I -c '
import sys
name = b"TRAILER!!!\0"
hdr = b"070701" + b"%08X" * 13 % (0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, len(name), 0)
data = hdr + name
data += b"\0" * (-len(data) % 4)
data += b"\0" * (-len(data) % 512)
open(sys.argv[1], "wb").write(data)
' "$out/aurora68.cpio"
python3 -I "$top/tools/lisa/mkprofile.py" "$out/lisa-profile.dc42" >/dev/null
cp "$top/emu68/LICENSE" "$out/LICENSES/Emu68-and-Aurora68-MPL-2.0.txt"
cp "$top/emu68/src/lisa/musashi/LICENSE" "$out/LICENSES/Musashi-MIT.txt"
cp "$top/emu68/external/libdeflate/COPYING" "$out/LICENSES/libdeflate-MIT.txt"
cp "$top/emu68/src/psmac/third_party/softfloat/COPYING.txt" "$out/LICENSES/Berkeley-SoftFloat-BSD-3.txt"
(cd "$out" && find . -type f ! -name SHA256SUMS | sed 's|^\./||' | LC_ALL=C sort | while read -r f; do
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$f"; else shasum -a 256 "$f"; fi
done > SHA256SUMS)
echo "mkcard.sh: the card's files are in $out:"
(cd "$out" && ls)
echo "Next: copy them to a FAT32 card, run sh get-firmware.sh in the card's root, add your Lisa's ROMs"
echo "and either the Office System's disk images or the lisa-profile.dc42 and lisa-pm.bin from build-lisa-os.sh."
