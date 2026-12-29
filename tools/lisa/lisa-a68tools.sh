#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-a68tools.sh - builds Aurora68's own tools for the Lisa Office System on the Lisa Workshop in
# lisarun, and puts them on an Office System ProFile (docs/28-lisa.md, sections 26 and 28):
#
#   info    Aurora68        the processor, its speed, the memory, the computer underneath and the ProFile's
#                           traffic, and the processor's, the memory's and the ProFile's speed set; since
#                           15 December 2026 a first page with the memory, the programs Lisa OS is running
#                           and the disk's size and use (tools/lisa/a68info; docs/28-lisa.md, sections 36, 46)
#   mand    Mandelbrot      the Mandelbrot set drawn by the 68000 at the speed it is set to, or by the Pi's ARM,
#                           with the time each took (tools/lisa/a68mand)
#   clock   Aurora68 Clock  a clock face, the date with its real year, a calendar, the moon (tools/lisa/a68clock)
#   net     Aurora68 Network  the network's settings and state: the card or the serial line, the address by DHCP
#                           or by hand, on the LisaTCP unit (tools/lisa/lisatcp, Riptide's docs/LISATCP.md) that any
#                           Lisa program may use (tools/lisa/a68net; until 16 December 2026 it was the terminal)
#   term    Aurora68 Terminal  telnet with a BBS's colours, ping, ping6 and lookup in a window of 80 by 24, on the same
#                           unit (tools/lisa/a68term; 16 December 2026)
#   share   Lagoon          network shares (SMB, AFP, NFS) through the same card, built with Lagoon: servers,
#                           shares and folders in a window, files copied to and from the Lisa (tools/lisa/a68share)
#   colour  Aurora68 Colours  LisaGraf's eight colours shown through Aurora68's colour plane (tools/lisa/a68color;
#                           docs/28-lisa.md, section 58; 15 December 2026); black and white on any other Lisa
#   tree    Christmas Tree  a tree with its lights twinkling and snow falling, in all 256 colours of the plane, the
#                           lights by the palette (tools/lisa/a68tree; 23 December 2026); black and white elsewhere
#   dig     LisaDig         name one thing of a kind; rarer answers dig deeper into Apple's past, with its questions
#                           (tools/lisa/a68dig, tools/lisa/mkdig.py; 24 December 2026)
#   pic     Aurora68 Pictures  pictures in 256 colours, made on the PC by tools/lisa/mkpic.py; a picture of every
#                           colour comes with it as {T77}pic1 (tools/lisa/a68pic; 28 December 2026)
#   snd     Aurora68 Sound  sounds through Aurora68's sound card, made on the PC by tools/lisa/mksnd.py; a chime of
#                           our own comes with it as {T78}snd1 (tools/lisa/a68snd; 28 December 2026)
#   radio   Aurora68 Radio  internet radio through LisaTCP and the sound card, with Aurora68 Play's stations as
#                           {T79}stations (tools/lisa/a68radio, tools/lisa/mkstations.py; 28 December 2026)
#
# Backstory (14 December 2026): the owner, with the Office System starting on a Pi 3 from the ProFile the
# one-command build makes, asked for a Lisa application showing the CPU and the memory and setting the CPU's
# speed (lisa-a68info.sh built that one, earlier the same day), then for something to show the speed off, for
# the Pi's ARM to be reachable from the Lisa as it is from the Macintosh, and for a nicer clock. With three
# tools, one Workshop run builds them all, from a script written here for the tools asked for, and this
# command took the earlier one's place. The sources are ours; the Workshop compiles them against the
# interfaces of Apple's libraries, which the Workshop's own disks carry, and links each with two of them, as
# it would any program written on a Lisa.
#
#   tools/lisa/lisa-a68tools.sh --roms DIR --build FILE --pm FILE --out DIR [--office FILE --installed FILE]
#                               [--tools info,mand,clock,net,term,share,colour,tree,dig,pic,snd,radio] [--cpu 68020|68030] [--ram N] [--speed N]
#
# --build is the ProFile a kernel build left (os-profile.dc42 from tools/lisa/lisa-osbuild.sh: the Workshop,
# the release's exec files and the interface of the privileged system calls) and --pm the parameter memory
# beside it (os-pm.bin); both are copied, never written. --cpu and --ram are what the kernel on that ProFile
# was built for, when that is not the 68000 with 2 MB: the Workshop is then run on that machine (the tools
# themselves are the same programs on all of them).
#
# The Mandelbrot's ARM half (a68mand/mandarm.c) is compiled here for a big-endian AArch64, as the native
# calls' images are (sdk/native), by aarch64-linux-gnu-gcc and -ld, or ARMCC and ARMLD from the environment;
# lisaarm.py turns the image into data the Lisa program carries. Without that compiler the tool is built with
# an image the Pi refuses, and draws with the 68000 alone.
#
# The result, in DIR, is a68info.obj, a68mand.obj, a68clock.obj, a68net.obj, a68term.obj, a68share.obj and a68color.obj, and tools.txt, a line for each: the
# tool's number, its object and its name on the desktop. Beside each object is its icon (a68mand.icon and so
# on, since 15 December 2026: the drawings in tools/lisa/icons made into icon files by lisaicon.py), which goes
# on the disk as {TN}ICON with the program. With --office FILE --installed FILE they are also
# put on a copy of the Office System ProFile FILE, written as the second FILE: each program as {TN}obj with
# the desktop's label on it, and an entry in the desktop's list, so that its icon is in the disk's window at
# the next start. By hand that is, for each:
#
#   python3 -I tools/lisa/lisaput.py lisa-profile.dc42 step.dc42 '{T69}obj=DIR/a68mand.obj' \
#       '{T69}ICON=DIR/a68mand.icon'
#   python3 -I tools/lisa/lisadesk.py step.dc42 new-profile.dc42 --tool 69 Mandelbrot
#
# The tools ask the emulated machine through an instruction only Aurora68's 68000 has ($71A6), which on a
# real Lisa is an illegal one, for which Lisa OS ends the program. Since the owner's "Would be good if people
# could use our build on a real Lisa" (14 December 2026) each of the three that use it asks first, with an
# instruction that is safe on any Lisa (a68info/a68call.asm, A68There), and on a Lisa that is not Aurora68's
# does what it can without: the information tool shows what Lisa OS itself tells, the Mandelbrot draws with
# the 68000 and times itself by Lisa OS's clock, the network terminal says that there is no card. The clock
# asks only Lisa OS. That was tried in lisarun --stock, which is a Lisa without the instruction; not on a
# real Lisa. The objects are linked with Apple's libraries, so like everything built with the Workshop they
# stay on the owner's computer.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= build= pm= out= office= installed= speed=16 cpu=68000 ram=2 tools=info,mand,clock,net,term,share,colour armcheck=
while [ $# -gt 0 ]; do
    case "$1" in
    --arm-check) armcheck=1; shift ;;
    --roms) roms=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --office) office=$2; shift 2 ;;
    --installed) installed=$2; shift 2 ;;
    --tools) tools=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    *) echo "lisa-a68tools: unknown argument $1" >&2; exit 2 ;;
    esac
done
# The ARM cross compiler: ARMCC and ARMLD from the environment, or the first one found: Debian's and Ubuntu's
# name, then the names Homebrew's packages have on a Mac (aarch64-elf-gcc, aarch64-unknown-linux-gnu). Any GCC
# for the 64-bit ARM will do: the image is freestanding, and big-endian is an option of every one of them.
# --arm-check prints its name, or "none", and ends: the one-command build keeps the answer with this step's
# results, so that the step is done again when a compiler has come (14 December 2026: the owner's Mac had none).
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
havearm=
if command -v "$armcc" > /dev/null 2>&1 && command -v "$armld" > /dev/null 2>&1; then
    havearm=1
fi
if [ -n "$armcheck" ]; then
    if [ -n "$havearm" ]; then echo "$armcc"; else echo none; fi
    exit 0
fi
if [ -z "$roms" ] || [ -z "$build" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-a68tools.sh/,/^#  *\[--tools/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
if { [ -n "$office" ] && [ -z "$installed" ]; } || { [ -z "$office" ] && [ -n "$installed" ]; }; then
    echo "lisa-a68tools: --office FILE and --installed FILE go together" >&2
    exit 2
fi
want_info= want_mand= want_clock= want_net= want_term= want_share= want_colour= want_tree= want_dig= want_pic= want_snd= want_radio=
for word in $(echo "$tools" | tr ',' ' '); do
    case "$word" in
    info) want_info=1 ;;
    mand) want_mand=1 ;;
    clock) want_clock=1 ;;
    net) want_net=1 ;;
    term) want_term=1 ;;
    share) want_share=1 ;;
    colour) want_colour=1 ;;
    tree) want_tree=1 ;;
    dig) want_dig=1 ;;
    pic) want_pic=1 ;;
    snd) want_snd=1 ;;
    radio) want_radio=1 ;;
    *) echo "lisa-a68tools: --tools is a list of info, mand, clock, net, term, share, colour, tree, dig, pic, snd and radio" >&2; exit 2 ;;
    esac
done
if [ -z "$want_info$want_mand$want_clock$want_net$want_term$want_share$want_colour$want_tree$want_dig$want_pic$want_snd$want_radio" ]; then
    echo "lisa-a68tools: --tools names no tool" >&2
    exit 2
fi
runcpu=
case "$cpu" in
68000) ;;
68020|68030) runcpu="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-a68tools: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) ;;
*) if [ "$ram" -ge 3 ] 2> /dev/null && [ "$ram" -le 128 ]; then
       runcpu="$runcpu --ram $ram"
   else
       echo "lisa-a68tools: --ram is 2 to 128 (MB)" >&2; exit 2
   fi ;;
esac
for f in "$build" "$pm" ${office:+"$office"}; do
    if [ ! -f "$f" ]; then
        echo "lisa-a68tools: $f is not there" >&2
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
    echo "lisa-a68tools: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
sh "$top/tools/lisa/build.sh" --if-old "$top/build/lisa" > /dev/null
py="python3 -I"
t=$top/tools/lisa
mkdir -p "$out/shots" "$out/arm" "$out/text"
for f in a68info.obj a68mand.obj a68clock.obj a68net.obj a68term.obj a68share.obj a68color.obj a68tree.obj a68dig.obj a68pic.obj a68snd.obj a68radio.obj tools.txt list.txt; do
    rm -f "$out/$f"
done

$py "$t/lisafs.py" "$build" > "$out/build-files.txt"
for name in OBJECT/PSYSCALL.OBJ SysCall.Obj BUILD/COMP.TEXT BUILD/ASSEMB.TEXT Sys1Lib.Obj IOSPasLib.Obj; do
    if ! grep -q -i " $name\$" "$out/build-files.txt"; then
        echo "lisa-a68tools: $build has no $name: --build is the ProFile a kernel build left (os-profile.dc42)" >&2
        exit 2
    fi
done

# 1. the Mandelbrot's ARM half, as data for the Workshop's assembler
if [ -n "$want_mand" ]; then
    rm -f "$out/arm/mand.armc"
    if [ -n "$havearm" ]; then
        flags="-mbig-endian -march=armv8-a -O2 -std=gnu99 -ffreestanding -fno-pic -fno-pie -mcmodel=small"
        flags="$flags -mno-outline-atomics -fno-stack-protector -fno-asynchronous-unwind-tables -fno-unwind-tables"
        flags="$flags -fno-math-errno -Wall -Werror"
        quiet=
        if "$armld" --help 2> /dev/null | grep -e --no-warn-rwx-segments > /dev/null; then
            quiet=--no-warn-rwx-segments
        fi
        # shellcheck disable=SC2086 # $flags and $quiet hold options
        {
            "$armcc" $flags -I"$top/sdk/native" -I"$t/a68mand" -c "$t/a68mand/mandarm.c" -o "$out/arm/mandarm.o"
            "$armcc" $flags -fno-builtin -fno-tree-loop-distribute-patterns -I"$top/sdk/native" \
                -c "$top/sdk/native/a68arm_rt.c" -o "$out/arm/rt.o"
            "$armld" -EB -T "$top/sdk/native/a68arm.ld" --emit-relocs $quiet -o "$out/arm/mand.elf" \
                "$out/arm/mandarm.o" "$out/arm/rt.o"
        }
        python3 -I "$top/sdk/native/mkblob.py" "$out/arm/mand.elf" -o "$out/arm/mand.armc" > "$out/arm/mkblob.txt"
        echo "lisa-a68tools: the Mandelbrot's ARM half: $(wc -c < "$out/arm/mand.armc" | tr -d ' ') bytes"
    else
        printf '\0\0\0\0' > "$out/arm/mand.armc"
        echo "lisa-a68tools: no ARM cross compiler here ($armcc): the Mandelbrot is built without its ARM half and the"
        echo "  68000 draws. With one (on a Mac: brew install aarch64-elf-gcc), the build run again makes the ARM half."
    fi
    $py "$t/lisaarm.py" "$out/arm/mand.armc" "$out/arm/marm.asm"
fi

# 2. the sources as Lisa text files on a copy of the build's ProFile, and the Workshop's orders
script=$out/a68tools.lsc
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
source_file() {         # the host's file, the Lisa's name
    pascheck "$1"
    $py "$t/lisatext.py" to-lisa "$1" "$out/text/$2.TEXT"
    printf 'A68/%s.TEXT\t%s\n' "$2" "$out/text/$2.TEXT" >> "$out/list.txt"
}
step=0
assemble() {
    step=$((step + 1))
    {
        echo "log assemb A68/$1"
        echo "type R"
        echo "idle 3 300"
        printf '%s\n' "type <BUILD/ASSEMB(A68/$1,A68/$1)\\n"
        echo "idle 6 3600"
        echo "shot \${OUT}/a68-$step-assembled-$1.pbm"
        echo "key 20"
        echo "idle 3 300"
    } >> "$script"
}
compile() {
    step=$((step + 1))
    {
        echo "log comp A68/$1"
        echo "type R"
        echo "idle 3 300"
        printf '%s\n' "type <BUILD/COMP(A68/$1,A68/$1,INTRINSIC.LIB)\\n"
        echo "idle 6 3600"
        echo "shot \${OUT}/a68-$step-compiled-$1.pbm"
        echo "key 20"
        echo "idle 3 300"
    } >> "$script"
}
link() {                # the program, then what it is linked with; the result is the program's name and an L
    step=$((step + 1))
    {
        echo "log Linker $* IOSPASLIB SYS1LIB"
        echo "type L"
        echo "idle 3 300"
        for part in "$@" IOSPASLIB SYS1LIB; do
            case "$part" in
            IOSPASLIB|SYS1LIB) printf '%s\n' "type $part\\n" ;;
            *) printf '%s\n' "type A68/$part\\n" ;;
            esac
            echo "idle 3 300"
        done
        printf '%s\n' "type \\n"
        echo "idle 3 300"
        printf '%s\n' "type \\n"
        echo "idle 3 300"
        printf '%s\n' "type A68/${1}L\\n"
        echo "idle 8 3600"
        echo "shot \${OUT}/a68-$step-linked-$1.pbm"
        echo "key 20"
        echo "idle 3 300"
    } >> "$script"
}
{
    echo "# written by tools/lisa/lisa-a68tools.sh: the Workshop assembles, compiles and links Aurora68's tools"
    echo "busy 300"
    echo "idle 5 900"
} > "$script"
if [ -n "$want_info$want_mand$want_clock$want_net$want_term$want_share$want_colour$want_tree$want_dig$want_pic$want_snd$want_radio" ]; then
    source_file "$t/a68info/a68call.asm" CALL
    assemble CALL
fi
if [ -n "$want_info" ]; then
    source_file "$t/a68info/a68info.pas" INFO
    compile INFO
    link INFO CALL
fi
if [ -n "$want_mand" ]; then
    source_file "$t/a68mand/mandrow.asm" MROW
    source_file "$out/arm/marm.asm" MARM
    source_file "$t/a68mand/a68mand.pas" MAND
    assemble MROW
    assemble MARM
    compile MAND
    link MAND CALL MROW MARM
fi
if [ -n "$want_clock$want_net$want_term$want_share$want_radio" ]; then
    # the LisaTCP unit (tools/lisa/lisatcp, Riptide's docs/LISATCP.md) and its exchange call; the network tool
    # uses it, and the clock for its time from the network (15 December 2026)
    source_file "$t/lisatcp/ltcpcall.asm" LTCA
    source_file "$t/lisatcp/lisatcp.pas" LTCP
    assemble LTCA
    compile LTCP
fi
if [ -n "$want_clock" ]; then
    source_file "$t/a68clock/a68clock.pas" CLOK
    compile CLOK
    link CLOK CALL LTCP LTCA
fi
if [ -n "$want_net" ]; then
    source_file "$t/a68net/a68net.pas" NET
    compile NET
    link NET CALL LTCP LTCA
fi
if [ -n "$want_term" ]; then
    # ZMODEM's two CRCs (16 December 2026): Lisa Pascal has no exclusive or
    source_file "$t/a68term/zcrc.asm" ZCRC
    source_file "$t/a68term/a68term.pas" TERM
    assemble ZCRC
    compile TERM
    link TERM CALL ZCRC LTCP LTCA
fi
if [ -n "$want_share" ]; then
    source_file "$t/a68share/a68share.pas" SHAR
    compile SHAR
    link SHAR CALL LTCP LTCA
fi
if [ -n "$want_colour" ]; then
    source_file "$t/a68color/a68color.pas" COLR
    compile COLR
    link COLR CALL
fi
if [ -n "$want_tree" ]; then
    source_file "$t/a68tree/a68tree.pas" TREE
    compile TREE
    link TREE CALL
fi
if [ -n "$want_dig" ]; then
    source_file "$t/a68dig/a68dig.pas" DIG
    compile DIG
    link DIG CALL
fi
if [ -n "$want_pic" ]; then
    source_file "$t/a68pic/a68pic.pas" PIC
    compile PIC
    link PIC CALL
fi
if [ -n "$want_snd" ]; then
    source_file "$t/a68snd/a68snd.pas" SND
    compile SND
    link SND CALL
fi
if [ -n "$want_radio" ]; then
    source_file "$t/a68radio/a68radio.pas" RAD
    compile RAD
    link RAD CALL LTCP LTCA
fi
{
    echo "log Quit, Yes, Power_off"
    echo "type Q"
    echo "idle 3 300"
    echo "type Y"
    echo "idle 3 300"
    echo "type P"
    echo "off 300"
    echo "end"
} >> "$script"
$py "$t/lisaput.py" "$build" "$out/a68tools-profile.dc42" --list "$out/list.txt" | tail -1
cp "$pm" "$out/a68tools-pm.bin"

# 3. the Workshop's run
echo "lisa-a68tools: assembling, compiling and linking (the log in $out/a68tools.log)"
for f in "$out/shots"/a68-*.pbm; do
    [ ! -f "$f" ] || rm -f "$f"
done
# shellcheck disable=SC2086 # $runcpu holds lisarun options (the chip, the memory)
if ! OUT="$out/shots" "$lisarun" $runcpu --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/a68tools-profile.dc42" --pm "$out/a68tools-pm.bin" --date now --speed "$speed" \
        --script "$script" --screen "$out/a68tools.pbm" > "$out/a68tools.log" 2>&1; then
    tail -n 3 "$out/a68tools.log" >&2
    echo "lisa-a68tools: the run did not finish; the screens are in $out/shots and $out/a68tools.pbm" >&2
    exit 1
fi
$py "$t/lisafs.py" "$out/a68tools-profile.dc42" > "$out/a68tools-files.txt"
fetch() {               # the Lisa's name, the object, the tool's number, its name on the desktop
    if ! grep -q -i " A68/${1}L.OBJ\$" "$out/a68tools-files.txt"; then
        echo "lisa-a68tools: A68/$1 was not compiled or not linked; what the Workshop said is on the screens" >&2
        echo "  $out/shots/a68-*-compiled-$1.pbm and $out/shots/a68-*-linked-$1.pbm" >&2
        exit 1
    fi
    $py "$t/lisafs.py" "$out/a68tools-profile.dc42" get "A68/${1}L.OBJ" "$out/$2"
    if [ -e "$t/icons/${2%.obj}.txt" ]; then
        $py "$t/lisaicon.py" "$t/icons/${2%.obj}.txt" "$out/${2%.obj}.icon"
    fi
    # 16 December 2026: the clock's time zones (tools/lisa/mkzones.py), put on the disk beside it as {T70}zones
    if [ "$2" = a68clock.obj ]; then
        $py "$t/mkzones.py" build "$t/a68clock/zones.txt" "$out/a68clock.zones" > /dev/null
    fi
    # 24 December 2026: LisaDig's questions (tools/lisa/mkdig.py), put on the disk beside it as {T76}bank
    if [ "$2" = a68dig.obj ]; then
        $py "$t/mkdig.py" build "$out/a68dig.bank" "$t"/a68dig/questions/*.txt > /dev/null || exit 1
    fi
    # 28 December 2026: a picture of every colour for Aurora68 Pictures (tools/lisa/mkpic.py), on the disk as {T77}pic1
    if [ "$2" = a68pic.obj ]; then
        $py "$t/mkpic.py" sample "$out/a68pic.pic1" > /dev/null || exit 1
    fi
    # the same day: a chime of our own for Aurora68 Sound (tools/lisa/mksnd.py), on the disk as {T78}snd1
    if [ "$2" = a68snd.obj ]; then
        $py "$t/mksnd.py" sample "$out/a68snd.snd1" > /dev/null || exit 1
    fi
    # the same day: Aurora68 Radio's stations, Aurora68 Play's own list (tools/lisa/mkstations.py), as {T79}stations
    if [ "$2" = a68radio.obj ]; then
        $py "$t/mkstations.py" make "$out/a68radio.stations" > /dev/null || exit 1
    fi
    printf '%s\t%s\t%s\n' "$3" "$out/$2" "$4" >> "$out/tools.txt"
    echo "lisa-a68tools: $out/$2 ($(wc -c < "$out/$2" | tr -d ' ') bytes): tool $3, $4"
}
[ -z "$want_info" ] || fetch INFO a68info.obj 68 'Aurora68'
[ -z "$want_mand" ] || fetch MAND a68mand.obj 69 'Mandelbrot'
[ -z "$want_clock" ] || fetch CLOK a68clock.obj 70 'Aurora68 Clock'
[ -z "$want_net" ] || fetch NET a68net.obj 71 'Aurora68 Network'
[ -z "$want_term" ] || fetch TERM a68term.obj 74 'Aurora68 Terminal'
[ -z "$want_share" ] || fetch SHAR a68share.obj 72 'Lagoon'
[ -z "$want_colour" ] || fetch COLR a68color.obj 73 'Aurora68 Colours'
[ -z "$want_tree" ] || fetch TREE a68tree.obj 75 'Christmas Tree'
[ -z "$want_dig" ] || fetch DIG a68dig.obj 76 'LisaDig'
[ -z "$want_pic" ] || fetch PIC a68pic.obj 77 'Aurora68 Pictures'
[ -z "$want_snd" ] || fetch SND a68snd.obj 78 'Aurora68 Sound'
[ -z "$want_radio" ] || fetch RAD a68radio.obj 79 'Aurora68 Radio'
rm -f "$out/a68tools-profile.dc42" "$out/a68tools-pm.bin" "$out/list.txt"

# 4. onto a copy of an Office System ProFile: each program under its tool's number, and the desktop's entry
if [ -n "$office" ]; then
    cp "$office" "$out/a68tools-step.dc42"
    while IFS="$(printf '\t')" read -r number object name; do
        icon=
        [ ! -e "${object%.obj}.icon" ] || icon="{T$number}ICON=${object%.obj}.icon"
        zones=
        [ ! -e "${object%.obj}.zones" ] || zones="{T$number}zones=${object%.obj}.zones"
        bank=
        [ ! -e "${object%.obj}.bank" ] || bank="{T$number}bank=${object%.obj}.bank"
        pic=
        [ ! -e "${object%.obj}.pic1" ] || pic="{T$number}pic1=${object%.obj}.pic1"
        snd=
        [ ! -e "${object%.obj}.snd1" ] || snd="{T$number}snd1=${object%.obj}.snd1"
        sta=
        [ ! -e "${object%.obj}.stations" ] || sta="{T$number}stations=${object%.obj}.stations"
        $py "$t/lisaput.py" "$out/a68tools-step.dc42" "$out/a68tools-step2.dc42" "{T$number}obj=$object" \
            ${icon:+"$icon"} ${zones:+"$zones"} ${bank:+"$bank"} ${pic:+"$pic"} ${snd:+"$snd"} ${sta:+"$sta"} | tail -1
        $py "$t/lisadesk.py" "$out/a68tools-step2.dc42" "$out/a68tools-step.dc42" --tool "$number" "$name"
    done < "$out/tools.txt"
    mv "$out/a68tools-step.dc42" "$installed"
    rm -f "$out/a68tools-step2.dc42"
    echo "lisa-a68tools: $installed is $office with the tools on it: their icons are in the disk's window"
fi
