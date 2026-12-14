#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-a68info.sh - builds Aurora68's own tool for the Lisa Office System on the Lisa Workshop in
# lisarun, and puts it on an Office System ProFile: a window that names the processor, its speed, the memory,
# the computer underneath and the ProFile's traffic, and sets the processor's speed (docs/28-lisa.md,
# section 26).
#
# Backstory (14 December 2026): the owner, with the Office System starting on a Pi 3 from the ProFile the
# one-command build makes, asked for a Lisa application showing the CPU and the memory, then for it to slow
# the CPU down and speed it up, then for it to be on the image. The tool's source is ours
# (tools/lisa/a68info); the Workshop compiles it against the interfaces of Apple's libraries, which the
# Workshop's own disks carry, and links it with two of them, as it would any program written on a Lisa.
#
#   tools/lisa/lisa-a68info.sh --roms DIR --build FILE --pm FILE --out DIR [--office FILE --installed FILE] [--cpu 68020|68030] [--ram N] [--speed N]
#
# --build is the ProFile a kernel build left (os-profile.dc42 from tools/lisa/lisa-osbuild.sh: the Workshop,
# the release's exec files and the interface of the privileged system calls) and --pm the parameter memory
# beside it (os-pm.bin); both are copied, never written. --cpu and --ram are what the kernel on that ProFile
# was built for, when that is not the 68000 with 2 MB: the Workshop is then run on that machine (the tool
# itself is the same program on all of them).
#
# The result, in DIR, is a68info.obj. With --office FILE --installed FILE it is also put on a copy of the
# Office System ProFile FILE, written as the second FILE: the program as {T68}obj with the desktop's label on
# it, and an entry in the desktop's list, so that an icon named Aurora68 is in the disk's window at the next
# start. By hand that is:
#
#   python3 -I tools/lisa/lisaput.py lisa-profile.dc42 step.dc42 '{T68}obj=DIR/a68info.obj'
#   python3 -I tools/lisa/lisadesk.py step.dc42 new-profile.dc42 --tool 68 Aurora68
#
# The tool asks the emulated machine through an instruction only Aurora68's 68000 has ($71A6), so it runs on
# Aurora68's Lisa (the Pi's and lisarun's) and nowhere else: on a real Lisa the instruction is an illegal
# one, and Lisa OS ends the program. The object is linked with Apple's libraries, so like everything built
# with the Workshop it stays on the owner's computer.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= build= pm= out= office= installed= speed=16 cpu=68000 ram=2
toolnumber=68
toolname=Aurora68
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --office) office=$2; shift 2 ;;
    --installed) installed=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    *) echo "lisa-a68info: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$build" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-a68info.sh/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
if { [ -n "$office" ] && [ -z "$installed" ]; } || { [ -z "$office" ] && [ -n "$installed" ]; }; then
    echo "lisa-a68info: --office FILE and --installed FILE go together" >&2
    exit 2
fi
runcpu=
case "$cpu" in
68000) ;;
68020|68030) runcpu="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-a68info: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) ;;
3|4|5|6|7|8|9|10|11|12|13|14|15) runcpu="$runcpu --ram $ram" ;;
*) echo "lisa-a68info: --ram is 2 to 15 (MB)" >&2; exit 2 ;;
esac
for f in "$build" "$pm" ${office:+"$office"}; do
    if [ ! -f "$f" ]; then
        echo "lisa-a68info: $f is not there" >&2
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
    echo "lisa-a68info: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
        [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
py="python3 -I"
mkdir -p "$out/shots"
rm -f "$out/a68info.obj"

# 1. the two sources as Lisa text files on a copy of the build's ProFile
$py "$top/tools/lisa/lisafs.py" "$build" > "$out/build-files.txt"
for name in OBJECT/PSYSCALL.OBJ SysCall.Obj BUILD/COMP.TEXT BUILD/ASSEMB.TEXT Sys1Lib.Obj IOSPasLib.Obj; do
    if ! grep -q -i " $name\$" "$out/build-files.txt"; then
        echo "lisa-a68info: $build has no $name: --build is the ProFile a kernel build left (os-profile.dc42)" >&2
        exit 2
    fi
done
$py "$top/tools/lisa/lisatext.py" to-lisa "$top/tools/lisa/a68info/a68info.pas" "$out/INFO.TEXT"
$py "$top/tools/lisa/lisatext.py" to-lisa "$top/tools/lisa/a68info/a68call.asm" "$out/CALL.TEXT"
printf 'A68/INFO.TEXT\t%s\nA68/CALL.TEXT\t%s\n' "$out/INFO.TEXT" "$out/CALL.TEXT" > "$out/list.txt"
$py "$top/tools/lisa/lisaput.py" "$build" "$out/a68info-profile.dc42" --list "$out/list.txt" | tail -1
cp "$pm" "$out/a68info-pm.bin"

# 2. assemble the one routine, compile the program, link the two with the Pascal library and the system's
#    first library
echo "lisa-a68info: assembling, compiling and linking the tool (the log in $out/a68info.log)"
# shellcheck disable=SC2086 # $runcpu holds lisarun options (the chip, the memory)
if ! OUT="$out/shots" "$lisarun" $runcpu --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/a68info-profile.dc42" --pm "$out/a68info-pm.bin" --date now --speed "$speed" \
        --script "$top/tools/lisa/scripts/a68info-build.lsc" --screen "$out/a68info.pbm" > "$out/a68info.log" 2>&1; then
    tail -n 3 "$out/a68info.log" >&2
    echo "lisa-a68info: the run did not finish; the screens are in $out/shots and $out/a68info.pbm" >&2
    exit 1
fi
$py "$top/tools/lisa/lisafs.py" "$out/a68info-profile.dc42" > "$out/a68info-files.txt"
if ! grep -q -i " A68/INFOL.OBJ\$" "$out/a68info-files.txt"; then
    echo "lisa-a68info: the tool was not compiled or not linked; what the Workshop said is on the screens" >&2
    echo "  $out/shots/a68info-2-compiled.pbm and $out/shots/a68info-3-linked.pbm" >&2
    exit 1
fi
$py "$top/tools/lisa/lisafs.py" "$out/a68info-profile.dc42" get A68/INFOL.OBJ "$out/a68info.obj"
rm -f "$out/a68info-profile.dc42" "$out/a68info-pm.bin" "$out/INFO.TEXT" "$out/CALL.TEXT" "$out/list.txt"
echo "lisa-a68info: done: $out/a68info.obj ($(wc -c < "$out/a68info.obj" | tr -d ' ') bytes)"

# 3. onto a copy of an Office System ProFile: the program under the tool's number, and the desktop's entry
if [ -n "$office" ]; then
    $py "$top/tools/lisa/lisaput.py" "$office" "$out/a68info-step.dc42" "{T$toolnumber}obj=$out/a68info.obj" | tail -1
    $py "$top/tools/lisa/lisadesk.py" "$out/a68info-step.dc42" "$installed" --tool "$toolnumber" "$toolname"
    rm -f "$out/a68info-step.dc42"
    echo "lisa-a68info: $installed is $office with the tool on it: an icon named $toolname in the disk's window"
fi
