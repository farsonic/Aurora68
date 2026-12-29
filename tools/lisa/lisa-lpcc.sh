#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-lpcc.sh - builds Aurora68's Lisa tools on the PC with a Lisa Pascal cross compiler, in seconds,
# instead of the Lisa Workshop in lisarun (tools/lisa/lisa-a68tools.sh, minutes). The objects are the same,
# byte for byte (docs/28-lisa.md, section 57):
#
#   lisa-lpcc.sh --lpcc DIR (--build os-profile.dc42 | --libs DIR --psyscall FILE) --out DIR [info] [mand] [clock]
#                [net] [term] [share] [colour]
#
#   --lpcc DIR     a checkout of TorZidan's LisaPascalCrossCompiler (github.com/TorZidan/LisaPascalCrossCompiler,
#                  GPL-3.0, Python 3 with its standard library only). It is a separate program we run; nothing of
#                  it is copied here or linked into anything of ours
#   --build FILE   the ProFile a kernel build left (os-profile.dc42), where the Workshop's libraries are taken
#                  from, as lisa-a68tools.sh takes them: Intrinsic.Lib, Sys1Lib.Obj, IOSPasLib.Obj, SysCall.Obj,
#                  PRLib.Obj and the built kernel's OBJECT/PSYSCALL.OBJ. The checkout carries copies of Apple's
#                  libraries of its own; they are not used
#   --libs DIR --psyscall FILE   (15 December 2026, when the whole build moved to the cross compiler) the same
#                  libraries from the folder tools/lisa/lisahost.py boot made of the owner's Workshop disks, and the
#                  interface lisa-osbuild.sh --lpcc left (psyscall.obj), in place of --build
#   --out DIR      a68info.obj, a68mand.obj, a68clock.obj, a68net.obj, a68term.obj, a68share.obj, a68color.obj,
#                  a68tree.obj, a68dig.obj (and a68dig.bank, its questions), a68pic.obj (and a68pic.pic1, a picture
#                  of every colour made by mkpic.py sample), a68snd.obj (and a68snd.snd1, a chime made by mksnd.py
#                  sample), a68radio.obj (and a68radio.stations, the station list made by mkstations.py), and lpcc/ with
#                  the work; tools.txt, a line for each as lisa-a68tools.sh writes it (number, object, name)
#   the tools      all twelve when none is named (radio, Aurora68 Radio, tools/lisa/a68radio, also from 28 December
#                  2026; snd, Aurora68 Sound, tools/lisa/a68snd, and pic, Aurora68
#                  Pictures, tools/lisa/a68pic, both from 28 December 2026;
#                  dig, LisaDig, tools/lisa/a68dig, from 24 December 2026; tree, Christmas Tree, tools/lisa/a68tree, from 23 December 2026;
#                  term, Aurora68 Terminal, tools/lisa/a68term, from 16 December 2026;
#                  colour, Aurora68 Colours, tools/lisa/a68color, from 15 December
#                  2026). The Mandelbrot's ARM half (a68mand/mandarm.c) is compiled with the AArch64 cross
#                  compiler lisa-a68tools.sh finds (ARMCC and ARMLD as there); without one it is built without
#                  it and the 68000 draws
#
# The objects go on a disk as before: lisaput.py '{T70}obj=OUT/a68clock.obj' '{T70}ICON=OUT/a68clock.icon' ...,
# then lisadesk.py --tool. The icons (tools/lisa/icons, by lisaicon.py) are made beside the objects.
#
# Backstory (15 December 2026). The owner found the cross compiler ("discovered this", then "see if that cross
# compiler can be used to speed up development also"). Tried on our sources as they are: the unit LisaTCP, the
# Clock, Network, Aurora68 (Info) and Lagoon compiled with no errors, and the Clock, Network and Lagoon linked to
# objects identical to the Workshop's (cmp: no byte differs), all four in about three seconds, where a
# Workshop run in lisarun takes about four and a half minutes of the Lisa's time. Its assembler takes our two
# assembly parts (a68call.asm, ltcpcall.asm) too. Its compiler is started on its own here and not through its
# --link, which starts the linker as a child process without Python's -I.
set -e
lpcc= build= libs= psyscall= out= tools=
while [ $# -gt 0 ]; do
    case "$1" in
    --lpcc) lpcc=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --libs) libs=$2; shift 2 ;;
    --psyscall) psyscall=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    info|mand|clock|net|term|share|colour|tree|dig|pic|snd|radio) tools="$tools $1"; shift ;;
    *) sed -n '/^#   lisa-lpcc.sh/,/^#  *\[net\]/p' "$0" | sed 's/^# *//' >&2
       exit 2 ;;
    esac
done
if [ -z "$lpcc" ] || [ -z "$out" ] || { [ -z "$build" ] && { [ -z "$libs" ] || [ -z "$psyscall" ]; }; }; then
    sed -n '/^#   lisa-lpcc.sh/,/^#  *\[net\]/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
[ -n "$tools" ] || tools="info mand clock net term share colour tree dig pic snd radio"
for f in pascal/lpc.py assembler/assembler.py linker/lisalinker.py; do
    if [ ! -f "$lpcc/$f" ]; then
        echo "lisa-lpcc: $lpcc has no $f: --lpcc is a checkout of LisaPascalCrossCompiler" >&2
        exit 2
    fi
done
t=$(cd "$(dirname "$0")" && pwd)
lpcc=$(cd "$lpcc" && pwd)
[ -z "$build" ] || build=$(cd "$(dirname "$build")" && pwd)/$(basename "$build")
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
if [ -n "$build" ]; then
    get Intrinsic.Lib "$w/boot/Intrinsic.Lib"
    get Sys1Lib.Obj "$w/boot/Sys1Lib.Obj"
    get IOSPasLib.Obj "$w/boot/iospaslib.obj"
    get SysCall.Obj "$w/boot/SysCall.Obj"
    get PRLib.Obj "$w/boot/PRLib.Obj"
    get OBJECT/PSYSCALL.OBJ "$w/OBJECT/PSYSCALL.OBJ"
else
    for f in Intrinsic.Lib Sys1Lib.Obj IOSPasLib.Obj SysCall.Obj PRLib.Obj; do
        if [ ! -f "$libs/$f" ]; then
            echo "lisa-lpcc: $libs has no $f: --libs is the folder tools/lisa/lisahost.py boot made" >&2
            exit 2
        fi
    done
    cp "$libs/Intrinsic.Lib" "$libs/Sys1Lib.Obj" "$libs/SysCall.Obj" "$libs/PRLib.Obj" "$w/boot/"
    cp "$libs/IOSPasLib.Obj" "$w/boot/iospaslib.obj"
    cp "$psyscall" "$w/OBJECT/PSYSCALL.OBJ"
fi
LISA_BOOT=$w/boot
export LISA_BOOT

# 16 December 2026: a Pascal source read for the mistakes found otherwise only after the compiler's ten minutes or
# more, or when the program ends on the Lisa (pascheck.py: names declared twice, routines hidden by locals,
# comments; its warnings are printed and the build goes on)
pascheck() {
    case $1 in
    *.pas)
        unit=
        [ "${1##*/}" = lisatcp.pas ] || unit="--unit $t/lisatcp/lisatcp.pas"
        # shellcheck disable=SC2086 # $unit is an option and its file
        if ! $py "$t/pascheck.py" $unit "$1" > "${TMPDIR:-/tmp}/pascheck.$$" 2>&1; then
            cat "${TMPDIR:-/tmp}/pascheck.$$" >&2
            rm -f "${TMPDIR:-/tmp}/pascheck.$$"
            echo "${0##*/}: $1 has the mistakes above; nothing was compiled" >&2
            exit 1
        fi
        grep warning "${TMPDIR:-/tmp}/pascheck.$$" >&2 || true
        rm -f "${TMPDIR:-/tmp}/pascheck.$$"
        ;;
    esac
}
source_file() {         # our source, as the work's A68/NAME.TEXT
    pascheck "$1"
    cp "$1" "$w/A68/$2.TEXT"
}
# 16 December 2026: none of the three reads the terminal. At an error the compiler asks "Type SPACE to
# continue" and waits for a key; with its words going to the log the build only seemed to stop (an error in the
# unit LisaTCP waited about eight minutes). Given no input it ends at the first error instead, as
# tools/lisa/lisahost.py has it for the kernel's build
assemble() {
    (cd "$w" && $py "$lpcc/assembler/assembler.py" "A68/$1" '' "A68/$1" < /dev/null > "$1.log" 2>&1) || {
        tail -20 "$w/$1.log" >&2
        echo "lisa-lpcc: A68/$1 was not assembled ($w/$1.log)" >&2
        exit 1
    }
}
compile() {
    (cd "$w" && $py "$lpcc/pascal/lpc.py" "A68/$1" '' "A68/$1" < /dev/null > "$1.log" 2>&1) || true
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
    (cd "$w" && $py "$lpcc/linker/lisalinker.py" -o "$out/$obj" $parts IOSPASLIB SYS1LIB < /dev/null > "$obj.log" 2>&1) || true
    if [ ! -s "$out/$obj" ]; then
        tail -20 "$w/$obj.log" >&2
        echo "lisa-lpcc: $obj was not linked ($w/$obj.log)" >&2
        exit 1
    fi
    # 16 December 2026: globals are reached from A5 with 16-bit offsets, and past 32 KB the linker wraps them round
    # without a word. The Terminal reached 32,820 with LisaTCP's and never opened (docs/28-lisa.md section 81)
    g=$(sed -n 's/.*main globals \([0-9]*\), unit globals \([0-9]*\).*/\1 \2/p' "$w/$obj.log")
    set -- $g
    if [ $# -eq 2 ] && [ $(($1 + $2)) -gt 32768 ]; then
        rm -f "$out/$obj"
        echo "lisa-lpcc: $obj has $1 bytes of globals and its units $2, $(($1 + $2)) in all: A5 reaches 32,768" >&2
        exit 1
    fi
    # The same day, with the owner's disks in lisarun: Lisa OS's loader keeps a code segment's size in a signed
    # 16-bit field, and the Terminal, one segment of 38,710 bytes, never ran a line. A program splits its code
    # into segments with {$S NAME} (docs/28-lisa.md section 81)
    big=$(awk '$1 == "segment" { n = 0; for (i = 2; i < NF; i++) if ($(i + 1) == "bytes,") n = $i
                                 if (n > 32767) print $2, n }' "$w/$obj.log")
    if [ -n "$big" ]; then
        rm -f "$out/$obj"
        echo "lisa-lpcc: $obj has a code segment past the 32,767 bytes Lisa OS loads, segment and size: $big" >&2
        exit 1
    fi
    if [ $# -eq 2 ]; then
        echo "lisa-lpcc: $obj, $(wc -c < "$out/$obj") bytes, globals $(($1 + $2)) of 32,768"
    else
        echo "lisa-lpcc: $obj, $(wc -c < "$out/$obj") bytes"
    fi
}

# 16 December 2026: a tool is made again only when something it is made from has changed (its folder, the
# shared call, the unit LisaTCP for the three that use it, the libraries, the compiler, this script). Each object
# keeps a note of what it was made from beside it (NAME.made); with every tool made again a build took ten minutes
toolkey() {             # the tool's word: a checksum of all it is made from
    dir=$1
    [ "$1" != colour ] || dir=color
    files="$t/a68$dir/* $t/a68info/a68call.asm $0 $t/pascheck.py $t/lisaicon.py $t/icons/* $t/mkzones.py"
    case $1 in
    clock|net|term|share) files="$files $t/lisatcp/*" ;;
    radio) files="$files $t/lisatcp/* $t/mkstations.py $t/../../play/core/stations.c" ;;
    dig) files="$files $t/a68dig/questions/* $t/mkdig.py" ;;
    pic) files="$files $t/mkpic.py" ;;
    snd) files="$files $t/mksnd.py" ;;
    mand) n68=$(cd "$t/../.." && pwd)/sdk/native
          files="$files $n68/*.c $n68/*.h $n68/*.ld $n68/*.py $t/lisaarm.py" ;;
    esac
    # shellcheck disable=SC2086 # $files holds paths without spaces
    { cat $files "$w"/boot/* "$w/OBJECT/PSYSCALL.OBJ" 2> /dev/null     # (a folder such as __pycache__ is passed over)
      (cd "$lpcc" && find . -name '*.py' | LC_ALL=C sort | xargs cat); } | cksum | awk '{print $1}'
}
objof() {
    case $1 in
    colour) echo a68color ;;
    *) echo "a68$1" ;;
    esac
}
stale=
for tool in $tools; do
    n=$(objof "$tool")
    if [ -s "$out/$n.obj" ] && [ -f "$out/$n.made" ] && [ "$(cat "$out/$n.made")" = "$(toolkey "$tool")" ]; then
        echo "lisa-lpcc: $n.obj is as it was made, from the same sources"
    else
        stale="$stale $tool"
        rm -f "$out/$n.made"
    fi
done

source_file "$t/a68info/a68call.asm" CALL
assemble CALL
case " $stale " in *" clock "*|*" net "*|*" term "*|*" share "*|*" radio "*)
    source_file "$t/lisatcp/ltcpcall.asm" LTCA
    source_file "$t/lisatcp/lisatcp.pas" LTCP
    assemble LTCA
    compile LTCP ;;
esac
# the Mandelbrot's ARM half, made as lisa-a68tools.sh makes it (15 December 2026, for the picture in colour)
mandarm() {
    top=$(cd "$t/../.." && pwd)
    armcc=${ARMCC:-} armld=${ARMLD:-}
    if [ -z "$armcc" ]; then
        armcc=aarch64-linux-gnu-gcc
        for prefix in aarch64-linux-gnu aarch64-elf aarch64-none-elf aarch64-unknown-linux-gnu; do
            if command -v "$prefix-gcc" > /dev/null 2>&1 && command -v "$prefix-ld" > /dev/null 2>&1; then
                armcc=$prefix-gcc
                [ -n "$armld" ] || armld=$prefix-ld
                break
            fi
        done
    fi
    [ -n "$armld" ] || armld=${armcc%gcc}ld
    mkdir -p "$w/arm"
    if command -v "$armcc" > /dev/null 2>&1 && command -v "$armld" > /dev/null 2>&1; then
        flags="-mbig-endian -march=armv8-a -O2 -std=gnu99 -ffreestanding -fno-pic -fno-pie -mcmodel=small"
        flags="$flags -mno-outline-atomics -fno-stack-protector -fno-asynchronous-unwind-tables -fno-unwind-tables"
        flags="$flags -fno-math-errno -Wall -Werror"
        quiet=
        if "$armld" --help 2> /dev/null | grep -e --no-warn-rwx-segments > /dev/null; then
            quiet=--no-warn-rwx-segments
        fi
        # shellcheck disable=SC2086 # $flags and $quiet hold options
        {
            "$armcc" $flags -I"$top/sdk/native" -I"$t/a68mand" -c "$t/a68mand/mandarm.c" -o "$w/arm/mandarm.o"
            "$armcc" $flags -fno-builtin -fno-tree-loop-distribute-patterns -I"$top/sdk/native" \
                -c "$top/sdk/native/a68arm_rt.c" -o "$w/arm/rt.o"
            "$armld" -EB -T "$top/sdk/native/a68arm.ld" --emit-relocs $quiet -o "$w/arm/mand.elf" \
                "$w/arm/mandarm.o" "$w/arm/rt.o"
        }
        $py "$top/sdk/native/mkblob.py" "$w/arm/mand.elf" -o "$w/arm/mand.armc" > "$w/arm/mkblob.txt"
        echo "lisa-lpcc: the Mandelbrot's ARM half, $(wc -c < "$w/arm/mand.armc" | tr -d ' ') bytes"
    else
        printf '\0\0\0\0' > "$w/arm/mand.armc"
        echo "lisa-lpcc: no ARM cross compiler ($armcc): the Mandelbrot is built without its ARM half"
    fi
    $py "$t/lisaarm.py" "$w/arm/mand.armc" "$w/A68/MARM.TEXT"
}

for tool in $stale; do
    case $tool in
    mand)  mandarm; source_file "$t/a68mand/mandrow.asm" MROW; source_file "$t/a68mand/a68mand.pas" MAND
           assemble MROW; assemble MARM; compile MAND; link a68mand.obj MAND CALL MROW MARM ;;
    info)  source_file "$t/a68info/a68info.pas" INFO; compile INFO; link a68info.obj INFO CALL ;;
    clock) source_file "$t/a68clock/a68clock.pas" CLOK; compile CLOK; link a68clock.obj CLOK CALL LTCP LTCA ;;
    net)   source_file "$t/a68net/a68net.pas" NET; compile NET; link a68net.obj NET CALL LTCP LTCA ;;
    term)  source_file "$t/a68term/zcrc.asm" ZCRC; source_file "$t/a68term/a68term.pas" TERM
           assemble ZCRC; compile TERM; link a68term.obj TERM CALL ZCRC LTCP LTCA ;;
    share) source_file "$t/a68share/a68share.pas" SHAR; compile SHAR; link a68share.obj SHAR CALL LTCP LTCA ;;
    colour) source_file "$t/a68color/a68color.pas" COLR; compile COLR; link a68color.obj COLR CALL ;;
    tree)  source_file "$t/a68tree/a68tree.pas" TREE; compile TREE; link a68tree.obj TREE CALL ;;
    dig)   source_file "$t/a68dig/a68dig.pas" DIG; compile DIG; link a68dig.obj DIG CALL ;;
    pic)   source_file "$t/a68pic/a68pic.pas" PIC; compile PIC; link a68pic.obj PIC CALL ;;
    snd)   source_file "$t/a68snd/a68snd.pas" SND; compile SND; link a68snd.obj SND CALL ;;
    radio) source_file "$t/a68radio/a68radio.pas" RAD; compile RAD; link a68radio.obj RAD CALL LTCP LTCA ;;
    esac
done
# each tool's icon beside its object (15 December 2026), and its line in tools.txt: the tool's number and its name
# on the desktop, as lisa-a68tools.sh gives them
: > "$out/tools.txt"
for tool in $tools; do
    case $tool in
    info) n=a68info number=68 name='Aurora68' ;;
    mand) n=a68mand number=69 name='Mandelbrot' ;;
    clock) n=a68clock number=70 name='Aurora68 Clock' ;;
    net) n=a68net number=71 name='Aurora68 Network' ;;
    term) n=a68term number=74 name='Aurora68 Terminal' ;;
    share) n=a68share number=72 name='Lagoon' ;;
    colour) n=a68color number=73 name='Aurora68 Colours' ;;
    tree) n=a68tree number=75 name='Christmas Tree' ;;
    dig) n=a68dig number=76 name='LisaDig' ;;
    pic) n=a68pic number=77 name='Aurora68 Pictures' ;;
    snd) n=a68snd number=78 name='Aurora68 Sound' ;;
    radio) n=a68radio number=79 name='Aurora68 Radio' ;;
    *) continue ;;
    esac
    [ ! -e "$out/$n.obj" ] || $py "$t/lisaicon.py" "$t/icons/$n.txt" "$out/$n.icon"
    # 16 December 2026: the clock's time zones (tools/lisa/mkzones.py), put on the disk beside it as {T70}zones
    if [ "$n" = a68clock ] && [ -e "$out/$n.obj" ]; then
        $py "$t/mkzones.py" build "$t/a68clock/zones.txt" "$out/$n.zones" > /dev/null
    fi
    # 24 December 2026: LisaDig's questions (tools/lisa/mkdig.py), put on the disk beside it as {T76}bank
    if [ "$n" = a68dig ] && [ -e "$out/$n.obj" ]; then
        $py "$t/mkdig.py" build "$out/$n.bank" "$t"/a68dig/questions/*.txt > "$out/$n.bank.log" 2>&1 ||
            { cat "$out/$n.bank.log" >&2; echo "lisa-lpcc: LisaDig's questions were not packed" >&2; exit 1; }
    fi
    # 28 December 2026: a picture of every colour (tools/lisa/mkpic.py sample), put on the disk as {T77}pic1 when
    # no pictures of the owner's are given (build-lisa-os.sh --pictures)
    if [ "$n" = a68pic ] && [ -e "$out/$n.obj" ] && { [ ! -s "$out/$n.pic1" ] || [ "$out/$n.obj" -nt "$out/$n.pic1" ]; }; then
        $py "$t/mkpic.py" sample "$out/$n.pic1" > /dev/null || { echo "lisa-lpcc: the sample picture was not made" >&2; exit 1; }
    fi
    # the same day: a chime of our own (tools/lisa/mksnd.py sample), put on the disk as {T78}snd1 when no sounds of
    # the owner's are given (build-lisa-os.sh --sounds)
    if [ "$n" = a68snd ] && [ -e "$out/$n.obj" ] && { [ ! -s "$out/$n.snd1" ] || [ "$out/$n.obj" -nt "$out/$n.snd1" ]; }; then
        $py "$t/mksnd.py" sample "$out/$n.snd1" > /dev/null || { echo "lisa-lpcc: the sample sound was not made" >&2; exit 1; }
    fi
    # the same day: the radio's stations, Aurora68 Play's built-in list (tools/lisa/mkstations.py), put on the disk
    # as {T79}stations unless build-lisa-os.sh --stations gives a list of the owner's
    if [ "$n" = a68radio ] && [ -e "$out/$n.obj" ]; then
        $py "$t/mkstations.py" make "$out/$n.stations" > /dev/null || { echo "lisa-lpcc: the station list was not made" >&2; exit 1; }
    fi
    printf '%s\t%s\t%s\n' "$number" "$out/$n.obj" "$name" >> "$out/tools.txt"
done
for tool in $stale; do
    n=$(objof "$tool")
    [ ! -s "$out/$n.obj" ] || toolkey "$tool" > "$out/$n.made"
done
