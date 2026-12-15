#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-lpcc.sh - builds Aurora68's Lisa tools on the PC with a Lisa Pascal cross compiler, in seconds,
# instead of the Lisa Workshop in lisarun (tools/lisa/lisa-a68tools.sh, minutes). The objects are the same,
# byte for byte (docs/28-lisa.md, section 57):
#
#   lisa-lpcc.sh --lpcc DIR --build os-profile.dc42 --out DIR [info] [clock] [net] [share] [colour]
#
#   --lpcc DIR     a checkout of TorZidan's LisaPascalCrossCompiler (github.com/TorZidan/LisaPascalCrossCompiler,
#                  GPL-3.0, Python 3 with its standard library only). It is a separate program we run; nothing of
#                  it is copied here or linked into anything of ours
#   --build FILE   the ProFile a kernel build left (os-profile.dc42), where the Workshop's libraries are taken
#                  from, as lisa-a68tools.sh takes them: Intrinsic.Lib, Sys1Lib.Obj, IOSPasLib.Obj, SysCall.Obj,
#                  PRLib.Obj and the built kernel's OBJECT/PSYSCALL.OBJ. The checkout carries copies of Apple's
#                  libraries of its own; they are not used
#   --out DIR      a68info.obj, a68clock.obj, a68net.obj, a68share.obj, a68color.obj, and lpcc/ with the work
#   the tools      all five when none is named (colour, Aurora68 Colours, tools/lisa/a68color, from 15 December
#                  2026). The Mandelbrot, with its ARM half, stays with lisa-a68tools.sh
#
# The objects go on a disk as before: lisaput.py '{T70}obj=OUT/a68clock.obj' ..., then lisadesk.py --tool.
#
# Backstory (15 December 2026). The owner found the cross compiler ("discovered this", then "see if that cross
# compiler can be used to speed up development also"). Tried on our sources as they are: the unit LisaTCP, the
# Clock, Network, Aurora68 (Info) and Lagoon compiled with no errors, and the Clock, Network and Lagoon linked to
# objects identical to the Workshop's (cmp: no byte differs), all four in about three seconds, where a
# Workshop run in lisarun takes about four and a half minutes of the Lisa's time. Its assembler takes our two
# assembly parts (a68call.asm, ltcpcall.asm) too. Its compiler is started on its own here and not through its
# --link, which starts the linker as a child process without Python's -I.
set -e
lpcc= build= out= tools=
while [ $# -gt 0 ]; do
    case "$1" in
    --lpcc) lpcc=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    info|clock|net|share|colour) tools="$tools $1"; shift ;;
    *) echo "usage: lisa-lpcc.sh --lpcc DIR --build os-profile.dc42 --out DIR [info] [clock] [net] [share] [colour]" >&2
       exit 2 ;;
    esac
done
if [ -z "$lpcc" ] || [ -z "$build" ] || [ -z "$out" ]; then
    echo "usage: lisa-lpcc.sh --lpcc DIR --build os-profile.dc42 --out DIR [info] [clock] [net] [share] [colour]" >&2
    exit 2
fi
[ -n "$tools" ] || tools="info clock net share colour"
for f in pascal/lpc.py assembler/assembler.py linker/lisalinker.py; do
    if [ ! -f "$lpcc/$f" ]; then
        echo "lisa-lpcc: $lpcc has no $f: --lpcc is a checkout of LisaPascalCrossCompiler" >&2
        exit 2
    fi
done
t=$(cd "$(dirname "$0")" && pwd)
lpcc=$(cd "$lpcc" && pwd)
build=$(cd "$(dirname "$build")" && pwd)/$(basename "$build")
mkdir -p "$out"
out=$(cd "$out" && pwd)
w=$out/lpcc
py="python3 -I"
mkdir -p "$w/boot" "$w/A68" "$w/OBJECT"

# the libraries, from our own build disk; the compiler and the linker look for them in $LISA_BOOT
get() {
    $py "$t/lisafs.py" "$build" get "$1" "$2" > /dev/null || {
        echo "lisa-lpcc: $build has no $1: --build is the ProFile a kernel build left (os-profile.dc42)" >&2
        exit 2
    }
}
get Intrinsic.Lib "$w/boot/Intrinsic.Lib"
get Sys1Lib.Obj "$w/boot/Sys1Lib.Obj"
get IOSPasLib.Obj "$w/boot/iospaslib.obj"
get SysCall.Obj "$w/boot/SysCall.Obj"
get PRLib.Obj "$w/boot/PRLib.Obj"
get OBJECT/PSYSCALL.OBJ "$w/OBJECT/PSYSCALL.OBJ"
LISA_BOOT=$w/boot
export LISA_BOOT

source_file() {         # our source, as the work's A68/NAME.TEXT
    cp "$1" "$w/A68/$2.TEXT"
}
assemble() {
    (cd "$w" && $py "$lpcc/assembler/assembler.py" "A68/$1" '' "A68/$1" > "$1.log" 2>&1) || {
        tail -20 "$w/$1.log" >&2
        echo "lisa-lpcc: A68/$1 was not assembled ($w/$1.log)" >&2
        exit 1
    }
}
compile() {
    (cd "$w" && $py "$lpcc/pascal/lpc.py" "A68/$1" '' "A68/$1" > "$1.log" 2>&1) || true
    if ! grep -q 'no errors found' "$w/$1.log"; then
        tail -20 "$w/$1.log" >&2
        echo "lisa-lpcc: A68/$1 was not compiled ($w/$1.log)" >&2
        exit 1
    fi
}
link() {                # the program's object, then its parts, then the Workshop's two libraries
    obj=$1; shift
    parts=
    for part in "$@"; do
        parts="$parts A68/$part"
    done
    rm -f "$out/$obj"
    (cd "$w" && $py "$lpcc/linker/lisalinker.py" -o "$out/$obj" $parts IOSPASLIB SYS1LIB > "$obj.log" 2>&1) || true
    if [ ! -s "$out/$obj" ]; then
        tail -20 "$w/$obj.log" >&2
        echo "lisa-lpcc: $obj was not linked ($w/$obj.log)" >&2
        exit 1
    fi
    echo "lisa-lpcc: $obj, $(wc -c < "$out/$obj") bytes"
}

source_file "$t/a68info/a68call.asm" CALL
assemble CALL
case " $tools " in *" clock "*|*" net "*)
    source_file "$t/lisatcp/ltcpcall.asm" LTCA
    source_file "$t/lisatcp/lisatcp.pas" LTCP
    assemble LTCA
    compile LTCP ;;
esac
for tool in $tools; do
    case $tool in
    info)  source_file "$t/a68info/a68info.pas" INFO; compile INFO; link a68info.obj INFO CALL ;;
    clock) source_file "$t/a68clock/a68clock.pas" CLOK; compile CLOK; link a68clock.obj CLOK CALL LTCP LTCA ;;
    net)   source_file "$t/a68net/a68net.pas" NET; compile NET; link a68net.obj NET CALL LTCP LTCA ;;
    share) source_file "$t/a68share/a68share.pas" SHAR; compile SHAR; link a68share.obj SHAR CALL ;;
    colour) source_file "$t/a68color/a68color.pas" COLR; compile COLR; link a68color.obj COLR CALL ;;
    esac
done
