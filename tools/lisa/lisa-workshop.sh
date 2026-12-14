#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-workshop.sh - installs the Lisa Workshop 3.0 from the user's disk images onto a new ProFile
# image on a PC (macOS or Linux), unattended: the second step of the one-command build (docs/29-lisa-source.md,
# section 3; docs/28-lisa.md, section 18).
#
# Backstory (14 December 2026): written after the Workshop was first installed by hand in lisarun; the clicks
# are in tools/lisa/scripts/install-workshop.lsc.
#
#   tools/lisa/lisa-workshop.sh --roms DIR --out DIR (--disks DIR | WS1 ... WS6) [--speed N] [--date YYYY-MM-DD]
#                               [--size 5|10|15]
#
# The ROMs are found by part number as lisa-install.sh finds them. The Workshop's disks are DiskCopy 4.2 images;
# with --disks, every image in DIR is read and disks 1 to 6 are known by their volume names ("Workshop Pascal 1
# 3.0" ...), whatever the files are called. --size 10 makes the ProFile a 10 MB one (5 MB by default; 15: 30,000 blocks, the most Lisa OS takes). The result
# is DIR/workshop-profile.dc42 and DIR/workshop-pm.bin.
# Needs a C compiler and Python 3. Nothing of Apple's is in this repository.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= out= speed=8 date=now disks= size=5
count=0
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --disks) disks=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --date) date=$2; shift 2 ;;
    --size) size=$2; shift 2 ;;
    -*) echo "lisa-workshop: unknown option $1" >&2; exit 2 ;;
    *) count=$((count + 1)); eval "WS$count=\$1"; shift ;;
    esac
done
if [ -z "$roms" ] || [ -z "$out" ] || { [ -z "$disks" ] && [ "$count" -ne 6 ]; }; then
    sed -n '11p' "$0" | sed 's/^# *//' >&2
    exit 2
fi

missing=0
need() {
    if ! command -v "$1" > /dev/null 2>&1; then
        echo "lisa-workshop: $1 is needed ($2)" >&2
        missing=1
    fi
}
need "${CC:-cc}" "a C compiler, to build lisarun"
need python3 "to read the disks' volume names"
[ "$missing" = 0 ] || exit 2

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
        echo "lisa-workshop: no ROM ${part% *} in $roms (a file name with its part number in it)" >&2
        missing=1
    fi
done
if [ -n "$disks" ]; then
    for f in "$disks"/*; do
        [ -f "$f" ] || continue
        name=$(python3 -I "$top/tools/lisa/lisafs.py" "$f" 2> /dev/null | sed -n '1s/^volume "\(.*\)".*/\1/p')
        case "$name" in
        "Workshop Pascal "[1-6]" 3.0") n=${name#Workshop Pascal }; n=${n%% *}; eval "WS$n=\$f" ;;
        esac
    done
fi
for n in 1 2 3 4 5 6; do
    eval "d=\${WS$n:-}"
    if [ -z "$d" ] || [ ! -f "$d" ]; then
        echo "lisa-workshop: Workshop 3.0 disk $n (volume \"Workshop Pascal $n 3.0\") is not there" >&2
        missing=1
    fi
done
[ "$missing" = 0 ] || exit 2

lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
        [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
    echo "lisa-workshop: building lisarun"
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out"
for f in workshop-profile.dc42 workshop-pm.bin; do
    if [ -e "$out/$f" ]; then
        mv "$out/$f" "$out/$f.old"
        echo "lisa-workshop: the $f already in $out kept as $f.old"
    fi
done
export WS1 WS2 WS3 WS4 WS5 WS6 OUT="$out"
echo "lisa-workshop: installing (the log in $out/workshop.log; a few minutes)"
if ! "$lisarun" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" --profile "$out/workshop-profile.dc42" \
        --pm "$out/workshop-pm.bin" --date "$date" --speed "$speed" --profile-size "$size" \
        --script "$top/tools/lisa/scripts/install-workshop.lsc" --screen "$out/workshop.pbm" \
        > "$out/workshop.log" 2>&1; then
    tail -n 3 "$out/workshop.log" >&2
    echo "lisa-workshop: the installation did not finish; the screen is $out/workshop.pbm" >&2
    exit 1
fi
grep "^lisarun: [0-9.]* s: " "$out/workshop.log" | sed 's/^lisarun: /  /'
python3 -I "$top/tools/lisa/lisafs.py" "$out/workshop-profile.dc42" | sed -n '2p' | sed 's/^/  /'
echo "lisa-workshop: done: $out/workshop-profile.dc42 and $out/workshop-pm.bin"
