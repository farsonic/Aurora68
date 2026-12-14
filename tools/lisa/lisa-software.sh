#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-software.sh - copies applications for the Lisa Office System from their disks onto an Office
# System ProFile, the way a Lisa's owner did it: each disk into the drive of a Lisa running the Office System
# (lisarun, in script mode), its window opened, each icon duplicated and the duplicate carried to the hard
# disk's icon, the disk ejected, the Lisa switched off.
#
# Backstory (14 December 2026): the owner pointed at the Internet Archive's collection of Lisa software ("just
# about every piece of software created for the Lisa", one zip of some 780 files, most of them recordings of
# the disks' magnetic flux) and asked for what makes sense of it to be in the image the one-command build
# makes: the Lisa's own applications, not the other operating systems. For the Office System 3.0 the build
# installs, that is the seven tools Apple sold with it, a disk each (LisaWrite, LisaCalc, LisaDraw, LisaGraph,
# LisaList, LisaProject, LisaTerminal; LisaWrite's dictionary goes on on a second disk), and the three
# applications other people wrote for it that the collection has (a calendar, a telephone dialler, a label
# printer). Any other application's disk for Office System 3 in the folder is taken the same way: nothing here
# knows the ten by name.
#
#   tools/lisa/lisa-software.sh --roms DIR --profile FILE --pm FILE --desktop FILE --software DIR --out DIR
#                               [--cpu 68020|68030] [--ram N] [--years stand-in] [--speed N]
#   tools/lisa/lisa-software.sh --list DIR
#
# --profile and --pm are the Office System's ProFile and its parameter memory (the one-command build's
# lisa-profile.dc42 and lisa-pm.bin); both are copied, never written. --desktop is the picture of the desktop's
# menu bar the installation of that ProFile ended on (OUT/office/installed-desktop.pbm), by which the script
# knows the desktop is up. --software is the folder of disk images (DiskCopy 4.2, as tools/lisa/lisafetch.py
# leaves them under the kind "software"); what each is is read from the disk itself, whatever the file is
# called, and --list prints just that. --cpu, --ram and --years are what the kernel on the ProFile was built
# for.
#
# The results, in OUT: software-profile.dc42 and software-pm.bin, the ProFile with the applications on it and
# its parameter memory; software.txt, a line for each disk (copied, there already, or left out and why);
# disks/, each disk as the Lisa left it; and a folder for each tool with its script, its log and the screen
# before the disk was ejected.
#
# Apple's tools are protected. The first time one is copied from its disk, the Office System says that this
# copy and all later ones can be used only on this Lisa, and marks the disk with the Lisa's serial number; a
# disk already marked by another Lisa is refused. This script does not touch any of that: it presses the
# button a person would press, and Apple's software does the rest. So the tools copied here are tied to the
# serial number of Aurora68's Lisa, which is the same in lisarun and on the Pi as long as the card gives the
# Lisa no video state ROM of its own (the number then comes from that ROM, and the tools would say they
# belong to another Lisa). A disk the Office System refuses is left out and named, in the output and in
# software.txt, and the rest go on: what to do about it is the owner's decision. The files in the software
# folder are never written; the disks as the Lisa marked them are the copies in OUT/disks.
#
# Each disk is one run of the Lisa from a copy of the ProFile, kept only if the tool is on it afterwards.
# Nothing of Apple's or anyone else's is in this repository, and nothing made here may be passed on.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= profile= pm= desktop= software= out= speed=16 cpu=68000 ram=2 years=real list=
while [ $# -gt 0 ]; do
    case "$1" in
    --list) list=$2; shift 2 ;;
    --roms) roms=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --desktop) desktop=$2; shift 2 ;;
    --software) software=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    --years) years=$2; shift 2 ;;
    *) echo "lisa-software: unknown argument $1" >&2; exit 2 ;;
    esac
done
py="python3 -I"
t=$top/tools/lisa
look() {    # look DIR: what the disks in it are
    found=
    for f in "$1"/*; do
        [ -f "$f" ] || continue
        case "$f" in *" "*) echo "lisa-software: $f has a space in its name and is passed over" >&2; continue ;; esac
        found="$found $f"
    done
    [ -z "$found" ] || $py "$t/lisasoft.py" look $found
}
if [ -n "$list" ]; then
    look "$list"
    exit 0
fi
if [ -z "$roms" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$desktop" ] || [ -z "$software" ] ||
        [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-software.sh/,/^#   tools\/lisa\/lisa-software.sh --list/p' "$0" |
        sed 's/^# *//' >&2
    exit 2
fi
for f in "$profile" "$pm" "$desktop"; do
    if [ ! -f "$f" ]; then
        echo "lisa-software: $f is not there" >&2
        exit 2
    fi
done
if [ ! -d "$software" ]; then
    echo "lisa-software: --software $software is not a folder" >&2
    exit 2
fi
runopts="--years $years"
case "$cpu" in
68000) ;;
68020|68030) runopts="$runopts --cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-software: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) ;;
3|4|5|6|7|8|9|10|11|12|13|14|15) runopts="$runopts --ram $ram" ;;
*) echo "lisa-software: --ram is 2 to 15 (MB)" >&2; exit 2 ;;
esac
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
    echo "lisa-software: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$t/lisascript.c" ] || [ "$lisarun" -ot "$t/lisarun.c" ]; then
    sh "$t/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out/disks"
out=$(cd "$out" && pwd)
case "$out" in
*" "*) echo "lisa-software: --out $out has a space in its path, which the scripts cannot take" >&2; exit 2 ;;
esac
for f in software-profile.dc42 software-pm.bin software.txt plan.txt; do
    rm -f "$out/$f"
done
look "$software" > "$out/plan.txt"
if ! grep -q '^tool' "$out/plan.txt"; then
    echo "lisa-software: no application's disk for the Office System in $software" >&2
    exit 3
fi
cp "$profile" "$out/work.dc42"
cp "$pm" "$out/work-pm.bin"
cp "$desktop" "$out/installed-desktop.pbm"
tab=$(printf '\t')
copied=0 left=0
while IFS="$tab" read -r kind a b c d e; do
    if [ "$kind" = left ]; then
        echo "lisa-software: $(basename "$b") is left out: $a"
        printf 'left\t%s\t%s\n' "$(basename "$b")" "$a" >> "$out/software.txt"
        continue
    fi
    number=$a pages=$b name=$c disk=$d more=$e
    if $py "$t/lisasoft.py" has "$out/work.dc42" "$number"; then
        echo "lisa-software: $name is on the ProFile already"
        printf 'there\t%s\t%s\n' "$number" "$name" >> "$out/software.txt"
        continue
    fi
    free=$($py "$t/lisasoft.py" free "$out/work.dc42")
    if [ $((pages + 300)) -gt "$free" ]; then
        echo "lisa-software: $name is left out: it needs about $pages pages and the ProFile has $free free"
        printf 'left\t%s\t%s\n' "$(basename "$disk")" "no room for $name ($pages pages; $free free)" \
            >> "$out/software.txt"
        left=$((left + 1))
        continue
    fi
    dir=$out/t$number
    mkdir -p "$dir"
    for f in try.dc42 try-pm.bin install.lsc run.log last.pbm copied.pbm; do
        rm -f "$dir/$f"
    done
    cp "$out/work.dc42" "$dir/try.dc42"
    cp "$out/work-pm.bin" "$dir/try-pm.bin"
    if [ "$more" = - ]; then
        more=
        echo "lisa-software: $name, from $(basename "$disk")"
    else
        echo "lisa-software: $name, from $(basename "$disk") and $(basename "$more")"
    fi
    ok=1
    # shellcheck disable=SC2086 # $more is one file name without spaces, or nothing
    $py "$t/lisasoft.py" script "$dir/try.dc42" "$disk" $more > "$dir/install.lsc" 2> "$dir/run.log" || ok=0
    # shellcheck disable=SC2086 # $runopts holds options
    [ "$ok" = 0 ] || OUT="$dir" DESKTOP="$out/installed-desktop.pbm" DISK="$disk" MORE="$more" \
        KEPT="$out/disks/$(basename "$disk")" "$lisarun" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$dir/try.dc42" --pm "$dir/try-pm.bin" --date now --speed "$speed" $runopts \
        --script "$dir/install.lsc" --screen "$dir/last.pbm" > "$dir/run.log" 2>&1 || ok=0
    if [ "$ok" = 1 ] && $py "$t/lisasoft.py" has "$dir/try.dc42" "$number"; then
        mv "$dir/try.dc42" "$out/work.dc42"
        mv "$dir/try-pm.bin" "$out/work-pm.bin"
        printf 'copied\t%s\t%s\n' "$number" "$name" >> "$out/software.txt"
        copied=$((copied + 1))
    else
        why=$(grep -e '^lisarun: script' -e '^lisasoft:' "$dir/run.log" | tail -1 | sed 's/^lisa[a-z]*: //')
        [ -n "$why" ] || why="the tool was not on the ProFile afterwards"
        if grep -q '^lisasoft:' "$dir/run.log"; then
            echo "lisa-software: $name WAS NOT COPIED and is left out: no way to copy it was found for"
            echo "  $(basename "$disk") ($why). The rest goes on."
        else
            echo "lisa-software: $name WAS NOT COPIED and is left out: the Office System did not take it from"
            echo "  $(basename "$disk") ($why)."
            echo "  The screen it stopped on is $dir/last.pbm, the log $dir/run.log. A protected disk that"
            echo "  another Lisa has copied from is tied to that Lisa and is refused on this one; nothing here"
            echo "  changes that, and what to do about it is yours to decide. The rest goes on."
        fi
        printf 'left\t%s\t%s\n' "$(basename "$disk")" "$name was not copied: $why" >> "$out/software.txt"
        rm -f "$dir/try.dc42" "$dir/try-pm.bin"
        left=$((left + 1))
    fi
done < "$out/plan.txt"
mv "$out/work.dc42" "$out/software-profile.dc42"
mv "$out/work-pm.bin" "$out/software-pm.bin"
names=$(grep -e '^copied' -e '^there' "$out/software.txt" | cut -f 3 | tr '\n' ',' | sed 's/,$//; s/,/, /g')
echo "lisa-software: $copied copied, $left left out; on the ProFile now: ${names:-none}"
echo "  ($($py "$t/lisasoft.py" free "$out/software-profile.dc42") pages of 512 bytes are free on it)"
