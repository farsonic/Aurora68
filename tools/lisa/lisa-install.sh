#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-install.sh - installs the Lisa Office System from the user's five disk images onto a new
# ProFile image on a PC (macOS or Linux), unattended, and checks that it starts. The ProFile and parameter
# memory it makes are the files the Pi's card takes (lisa-profile.dc42, lisa-pm.bin), so the installation
# need not be done on the Pi.
#
# Backstory (14 December 2026): the first step of the one-command build (docs/29-lisa-source.md, section 3),
# and a test of the whole Lisa: the boot ROM, the floppy drive, the ProFile, the keyboard and the mouse.
#
#   tools/lisa/lisa-install.sh --roms DIR --out DIR DISK1 DISK2 DISK3 DISK4 DISK5 [--speed N] [--date YYYY-MM-DD] [--size 5|10|15]
#
# --size 10 (that evening, one of five changes the owner asked to be started) makes the new ProFile a
# 10 MB one, 19,456 blocks in place of 9,728: Apple's installer takes it as it finds it, and the Office System
# then has some 16,000 pages free in place of 6,300. --size 15 (the same night, for the owner's "What's the
# largest profile disk that could be supported?") makes it 30,000 blocks, 14.6 MB: the most the ProFile driver
# of Lisa OS 3.0 takes at the drive's word. A drive that says more is used as a 5 MB ProFile (40,000 blocks
# gave a volume of 9,720), so there is no bigger size here.
#
# DIR holds the user's ROMs, found by their part numbers as the kernel finds them on the card: 341-0175 and
# 341-0176 (the boot ROM, revision H or the latest there), 341-0290 (the floppy controller's) and 342-0172
# (the floppy state machine's PROM). The disks are Lisa Office System 3.0 or 3.1, DiskCopy 4.2 images, in
# order. Nothing of Apple's is in this repository: the ROMs and disks are the user's own.
# Needs a C compiler (lisarun is built if it is not there) and nothing else.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= out= speed=4 date=now size=5
set_disk=0
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --date) date=$2; shift 2 ;;
    --size) size=$2; shift 2 ;;
    -*) echo "lisa-install: unknown option $1" >&2; exit 2 ;;
    *) set_disk=$((set_disk + 1)); eval "LISA_DISK$set_disk=\$1"; shift ;;
    esac
done
if [ -z "$roms" ] || [ -z "$out" ] || [ "$set_disk" -ne 5 ]; then
    sed -n '12p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
case "$size" in
5|10|15) ;;
*) echo "lisa-install: --size is 5, 10 or 15 (MB; 15 is 30,000 blocks, the most Lisa OS 3.0 takes)" >&2; exit 2 ;;
esac

missing=0
need() {
    if ! command -v "$1" > /dev/null 2>&1; then
        echo "lisa-install: $1 is needed ($2)" >&2
        missing=1
    fi
}
need "${CC:-cc}" "a C compiler, to build lisarun"
[ "$missing" = 0 ] || exit 2

# the newest revision of a part: names with the part number, with or without its dash, case ignored
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
for part in "341-0175 $hi" "341-0176 $lo" "341-0290 $io" "342-0172 $prom"; do
    if [ "${part#* }" = "" ]; then
        echo "lisa-install: no ROM ${part% *} in $roms (a file name with its part number in it)" >&2
        missing=1
    fi
done
for n in 1 2 3 4 5; do
    eval "d=\$LISA_DISK$n"
    if [ ! -f "$d" ]; then
        echo "lisa-install: disk $n, $d, is not there" >&2
        missing=1
    fi
done
[ "$missing" = 0 ] || exit 2

lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ]; then
    echo "lisa-install: building lisarun"
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out"
for f in lisa-profile.dc42 lisa-pm.bin; do
    if [ -e "$out/$f" ]; then
        mv "$out/$f" "$out/$f.old"
        echo "lisa-install: the $f already in $out kept as $f.old"
    fi
done
export LISA_DISK1 LISA_DISK2 LISA_DISK3 LISA_DISK4 LISA_DISK5 OUT="$out"
run() {
    "$lisarun" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" --profile "$out/lisa-profile.dc42" \
        --pm "$out/lisa-pm.bin" --date "$date" --speed "$speed" --profile-size "$size" --script "$1" --screen "$out/$2.pbm" > "$out/$2.log" 2>&1
}
echo "lisa-install: installing (the log in $out/install.log; a few minutes)"
if ! run "$top/tools/lisa/scripts/install-office-system.lsc" install; then
    grep "^lisarun: script\|^lisarun: the script" "$out/install.log" >&2 || true
    echo "lisa-install: the installation did not finish; the screen is $out/install.pbm" >&2
    exit 1
fi
grep "^lisarun: [0-9.]* s: " "$out/install.log" | sed 's/^lisarun: /  /'
echo "lisa-install: starting from the new ProFile"
if ! run "$top/tools/lisa/scripts/boot-desktop.lsc" boot; then
    grep "^lisarun: script\|^lisarun: the script" "$out/boot.log" >&2 || true
    echo "lisa-install: the new ProFile did not start to the desktop; the screen is $out/boot.pbm" >&2
    exit 1
fi
grep "ProFile:" "$out/boot.log" | sed 's/^lisarun: /  /'
echo "lisa-install: done. For the Pi, copy $out/lisa-profile.dc42 and $out/lisa-pm.bin to the card's root"
echo "  (and add lisa.floppy=none to cmdline.txt). The pictures of each step are in $out."
