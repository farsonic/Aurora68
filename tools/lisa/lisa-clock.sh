#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-clock.sh - builds the Lisa Office System's Clock from the owner's copy of Apple's source
# release on the Lisa Workshop in lisarun, with a year field that takes this century's years: the first of the
# Office System's programs built from source (docs/28-lisa.md, section 23).
#
# Backstory (14 December 2026): the kernel built from source read the clock's year as 2021 to 2036 and the
# Office System ran on it, but the Clock would only let 81 to 95 be typed, so 2026 had to be set as 94. The
# Clock's source is in the release (APPS/APCL); what it needs of the libraries is their interfaces, and the
# Workshop's own copies of the libraries carry those, so nothing but the Clock itself has to be compiled.
#
#   tools/lisa/lisa-clock.sh --roms DIR --src DIR --build FILE --pm FILE --office FILE --out DIR [--years stand-in|YYYY] [--cpu 68020|68030] [--ram N] [--speed N]
#
# --src is the top of the release (the folder holding APPS and LISA_OS). --build is the ProFile a kernel build
# left (os-profile.dc42 from tools/lisa/lisa-osbuild.sh: the Workshop, the release's exec files and the
# interface of the privileged system calls, compiled with the kernel) and --pm the parameter memory beside it
# (os-pm.bin); both are copied, never written. --office is an Office System ProFile (lisa-profile.dc42 from
# tools/lisa/lisa-install.sh), read for the Clock's alert texts and never written. --cpu is the chip the kernel
# on the build's ProFile was built for, when that is not the 68000: the Workshop is then run on that chip (the
# Clock itself is the same program on all of them). --ram N is the memory that kernel was built for, when that is
# not the Lisa's 2 MB (lisa-osbuild.sh --ram): the Workshop is then run on the machine with N MB.
#
# The results, in DIR: clock.obj, the Clock, and clock.phrase, its alert texts with the years in the one
# message that names them changed. They go over the two files of the Clock on an Office System ProFile:
#
#   python3 -I tools/lisa/lisaput.py lisa-profile.dc42 new-profile.dc42 \
#       --replace '{T13}obj=DIR/clock.obj' '{T13}PHRASE=DIR/clock.phrase'
#
# With --years stand-in the Clock is built as the release has it (years 81 to 95), a check of the build itself.
# With --years YYYY (that evening; 2022 to 2049) its year field takes the sixteen years from YYYY, for a kernel
# built for them (lisa-osbuild.sh --years YYYY, tools/lisa/edits/clock-from.edits).
# The Clock built for real years is for a kernel built for them (lisa-osbuild.sh --years real): Apple's kernel
# takes no year after 1995. Like everything built from Apple's source, the results stay on the owner's computer.
#
#   tools/lisa/lisa-clock.sh --lpcc DIR --libs DIR --psyscall FILE --src DIR --office FILE --out DIR [--years ...]
#
# (15 December 2026, the owner's request) compiles and links the Clock on this computer with the Lisa Pascal
# cross compiler instead of the Workshop in lisarun: DIR a checkout from tools/lisa/lisa-lpcc-get.sh, the
# libraries' folder from tools/lisa/lisahost.py boot, and FILE the interface of the privileged calls that
# lisa-osbuild.sh --lpcc leaves (psyscall.obj). The Clock comes out the same, byte for byte, as the Workshop's
# (docs/29-lisa-source.md, section 11); no ROM, ProFile or run of the Lisa is needed. The work is in DIR/host.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= src= build= pm= lpcc= libs= psyscall= office= out= years=real speed=16 cpu=68000 ram=2
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --src) src=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --office) office=$2; shift 2 ;;
    --lpcc) lpcc=$2; shift 2 ;;
    --libs) libs=$2; shift 2 ;;
    --psyscall) psyscall=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --years) years=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    *) echo "lisa-clock: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -n "$lpcc" ]; then
    # the cross compiler: no ROMs, no build ProFile
    if [ -z "$libs" ] || [ -z "$psyscall" ] || [ -z "$src" ] || [ -z "$office" ] || [ -z "$out" ]; then
        sed -n '/^#   tools\/lisa\/lisa-clock.sh/p' "$0" | sed 's/^# *//' >&2
        exit 2
    fi
elif [ -z "$roms" ] || [ -z "$src" ] || [ -z "$build" ] || [ -z "$pm" ] || [ -z "$office" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-clock.sh/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
edits="--edits $top/tools/lisa/edits/clock.edits"
# the two digits the year field takes, first and last (with --years YYYY the rules are filled in for them below,
# once OUT is there)
first2= last2=
case "$years" in
real) edits="$edits --edits $top/tools/lisa/edits/clock-years.edits" first2=21 last2=36 ;;
stand-in) ;;
20[2-4][0-9])
    if [ "$years" -lt 2022 ]; then
        echo "lisa-clock: --years $years: the sixteen years from 2021 are --years real; a year is 2022 to 2049" >&2
        exit 2
    fi
    first2=$((years % 100)) last2=$(((years + 15) % 100))
    edits="$edits --edits $out/clock-from.edits" ;;
*) echo "lisa-clock: --years is real, stand-in or the first of sixteen years, 2022 to 2049" >&2; exit 2 ;;
esac
case "$cpu" in
68000) runcpu= ;;
68020|68030) runcpu="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-clock: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) ;;
*) if [ "$ram" -ge 3 ] 2> /dev/null && [ "$ram" -le 128 ]; then
       runcpu="$runcpu --ram $ram"
   else
       echo "lisa-clock: --ram is 2 to 128 (MB)" >&2; exit 2
   fi ;;
esac
if [ ! -f "$src/APPS/APCL/APCL-CLOCK.TEXT.unix.txt" ]; then
    echo "lisa-clock: the Clock's source is missing: --src is the folder that holds APPS (APPS/APCL)" >&2
    exit 2
fi
if [ ! -f "$office" ]; then
    echo "lisa-clock: $office is not there" >&2
    exit 2
fi
if [ -z "$lpcc" ]; then
    for f in "$build" "$pm"; do
        if [ ! -f "$f" ]; then
            echo "lisa-clock: $f is not there" >&2
            exit 2
        fi
    done
    rom() {
        found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
        [ -n "$found" ] && echo "$roms/$found"
    }
    hi=$(rom '341-?0175') || true
    lo=$(rom '341-?0176') || true
    io=$(rom '341-?0290') || true
    prom=$(rom '342-?0172') || true
    if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
        echo "lisa-clock: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
        exit 2
    fi
    lisarun=$top/build/lisa/lisarun
    if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
            [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
        sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
    fi
else
    for f in pascal/lpc.py assembler/assembler.py linker/lisalinker.py; do
        if [ ! -f "$lpcc/$f" ]; then
            echo "lisa-clock: $lpcc has no $f: --lpcc is a checkout of the cross compiler (tools/lisa/lisa-lpcc-get.sh)" >&2
            exit 2
        fi
    done
    for f in "$libs/Intrinsic.Lib" "$psyscall"; do
        if [ ! -f "$f" ]; then
            echo "lisa-clock: $f is not there (--libs from lisahost.py boot, --psyscall from lisa-osbuild.sh --lpcc)" >&2
            exit 2
        fi
    done
fi
py="python3 -I"
mkdir -p "$out/shots"
case "$years" in
20*)
    sed -e "s/@FIRST@/$years/g" -e "s/@F2@/$first2/g" -e "s/@L2@/$last2/g" \
        -e "s/@T1@/$((first2 / 10))/g" -e "s/@T2@/$((last2 / 10))/g" \
        "$top/tools/lisa/edits/clock-from.edits" > "$out/clock-from.edits" ;;
esac
rm -f "$out/clock.obj" "$out/clock.phrase"

# 1. the Clock's source under its Lisa name, with our rules, on a copy of the build's ProFile
# shellcheck disable=SC2086 # $edits holds --edits FILE pairs (file names without spaces)
$py "$top/tools/lisa/lisasrc.py" prepare "$out/src" $edits "$src/APPS/APCL"
grep "^APCL/CLOCK.TEXT" "$out/src/list.txt" > "$out/src/clock.txt"
if [ -n "$lpcc" ]; then
    # 1 and 2 on this computer: the Clock's files under their Lisa names in OUT/host, compiled and linked with
    # the cross compiler against the same libraries the Workshop links it with
    echo "lisa-clock: compiling and linking the Clock with the cross compiler (the logs in $out/host/logs)"
    $py "$top/tools/lisa/lisahost.py" tree "$out/src/list.txt" "$out/host" > /dev/null
    cp "$psyscall" "$out/host/OBJECT/PSYSCALL.OBJ"
    $py "$top/tools/lisa/lisahost.py" compile "$lpcc" "$libs" "$out/host" APCL/CLOCK APCL/CLOCK > /dev/null
    $py "$top/tools/lisa/lisahost.py" link "$lpcc" "$libs" "$out/host" APCL/CLOCKL APCL/CLOCK IOSPASLIB SYS1LIB PRLIB \
        > /dev/null
    cp "$out/host/APCL/CLOCKL.OBJ" "$out/clock.obj"
else
    $py "$top/tools/lisa/lisafs.py" "$build" > "$out/build-files.txt"
    for name in OBJECT/PSYSCALL.OBJ SysCall.Obj BUILD/COMP.TEXT Sys1Lib.Obj PRLib.Obj; do
        if ! grep -q -i " $name\$" "$out/build-files.txt"; then
            echo "lisa-clock: $build has no $name: --build is the ProFile a kernel build left (os-profile.dc42)" >&2
            exit 2
        fi
    done
    $py "$top/tools/lisa/lisaput.py" "$build" "$out/clock-profile.dc42" --list "$out/src/clock.txt" | tail -1
    cp "$pm" "$out/clock-pm.bin"

    # 2. compile and link: the Clock, the Pascal library and the two libraries whose units it uses, as the
    #    release's link map for the Clock lists them
    echo "lisa-clock: compiling and linking the Clock (the log in $out/clock.log)"
    # shellcheck disable=SC2086 # $runcpu holds lisarun options (the chip, the memory)
    if ! OUT="$out/shots" "$lisarun" $runcpu --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
            --profile "$out/clock-profile.dc42" --pm "$out/clock-pm.bin" --date now --years "$years" --speed "$speed" \
            --script "$top/tools/lisa/scripts/clock-build.lsc" --screen "$out/clock.pbm" > "$out/clock.log" 2>&1; then
        tail -n 3 "$out/clock.log" >&2
        echo "lisa-clock: the run did not finish; the screens are in $out/shots and $out/clock.pbm" >&2
        exit 1
    fi
    $py "$top/tools/lisa/lisafs.py" "$out/clock-profile.dc42" > "$out/clock-files.txt"
    if ! grep -q -i " APCL/CLOCKL.OBJ\$" "$out/clock-files.txt"; then
        echo "lisa-clock: the Clock was not compiled or not linked; what the Workshop said is on the screens" >&2
        echo "  $out/shots/clock-1-compiled.pbm and $out/shots/clock-2-linked.pbm" >&2
        exit 1
    fi
    $py "$top/tools/lisa/lisafs.py" "$out/clock-profile.dc42" get APCL/CLOCKL.OBJ "$out/clock.obj"
fi

# 3. the alert texts: the one message that names the years the field takes. The file is Apple's, read from the
#    owner's Office System ProFile, and holds each word with its length before it; the two numbers are found
#    by their place, one word apart, and only they are changed
$py "$top/tools/lisa/lisafs.py" "$office" get '{T13}PHRASE' "$out/clock.phrase.apple"
if [ -n "$first2" ]; then
    $py - "$out/clock.phrase.apple" "$out/clock.phrase" "$first2" "$last2" << 'EOF'
import re
import sys
data = open(sys.argv[1], 'rb').read()
found = re.findall(rb'81 [\x01-\x1f][a-z]+ [\x01-\x1f]95', data)
if len(found) != 1:
    sys.exit('lisa-clock: the message that names the years was found %d times in the alert texts' % len(found))
new = sys.argv[3].encode() + found[0][2:-2] + sys.argv[4].encode()
open(sys.argv[2], 'wb').write(data.replace(found[0], new))
EOF
else
    cp "$out/clock.phrase.apple" "$out/clock.phrase"
    # built as the release has it, the Clock should be the one on Apple's disks: the code of each segment is
    # compared (Apple's is packed, so through the system's unpacking table)
    $py "$top/tools/lisa/lisafs.py" "$office" get '{T13}obj' "$out/clock.apple"
    $py "$top/tools/lisa/lisafs.py" "$office" get system.unpack "$out/unpack.apple"
    if [ "$($py "$top/tools/lisa/lisaobj.py" code "$out/clock.obj")" = \
            "$($py "$top/tools/lisa/lisaobj.py" code "$out/clock.apple" "$out/unpack.apple")" ]; then
        echo "lisa-clock: every segment's code is the same, byte for byte, as in the Clock on the Office System's disks"
    else
        echo "lisa-clock: the code is not the same as in the Clock on the Office System's disks"
    fi
    rm -f "$out/clock.apple" "$out/unpack.apple"
fi
rm -f "$out/clock.phrase.apple"
echo "lisa-clock: done: $out/clock.obj ($(wc -c < "$out/clock.obj" | tr -d ' ') bytes) and $out/clock.phrase"
