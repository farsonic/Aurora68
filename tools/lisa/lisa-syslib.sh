#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-syslib.sh - builds the Lisa's first system library, SYS1LIB (LisaGraf, the fonts, the windows,
# the menus, the alerts: what every Office System program draws with), from the owner's copy of Apple's source
# release on the Lisa Workshop in lisarun, and, when asked, puts it on a copy of an Office System ProFile and
# starts that (docs/28-lisa.md, section 38; docs/29-lisa-source.md, section 9).
#
# Backstory (14 December 2026). The owner had asked for other screen sizes; the screen's size is fixed in this
# library, so the library had to be built first. The release has lost the exec files that compiled and linked
# it, but keeps three files that say enough (tools/lisa/lisalib.py has which). The first full run on the Workshop
# compiled all 34 units and assembled all 36 files; the first link that the Linker accepted came out with all 23
# segments at the sizes in Apple's own listing, and their code was, byte for byte, the code of the SYS1LIB on
# Apple's Office System disks. The Office System then started on it. Nothing of Apple's is in this file.
#
#   tools/lisa/lisa-syslib.sh --roms DIR --src DIR --profile FILE --pm FILE --out DIR [--edits RULES]...
#                             [--desktop] [--colour] [--office FILE --office-pm FILE] [--years real|YYYY]
#                             [--cpu 68020|68030] [--ram N] [--speed N]
#
# --src is the top of the release (the folder holding LISA_OS). --profile and --pm are a 10 MB Workshop ProFile
# and its parameter memory from tools/lisa/lisa-workshop.sh --size 10 (the library's sources and objects do not
# fit beside the Workshop on 5 MB); they are copied, never written. Each --edits adds a file of rules
# (tools/lisa/lisaedit.py) that change the library's source on the way in. --desktop adds
# tools/lisa/edits/desktop-lib.edits: a library that draws on the screen the drivers say there is, for a kernel
# built with tools/lisa/lisa-osbuild.sh --desktop (with any other kernel it draws on 720 by 364 as Apple's
# does). --colour adds tools/lisa/edits/colour-lib.edits (16 December 2026): LisaGraf tells Aurora68's colour
# plane what it draws, so that colours follow copies, moves and menus exactly (on a real Lisa it draws as
# Apple's does). --cpu and --ram are for the start in step 4, when the Office System's disk has a kernel built for
# that processor or that much memory.
#
# What it does, each step a run of the Lisa:
#   1. the 88 source files the library is made of, and the release's two exec files that compile and assemble,
#      go onto a copy of the Workshop's ProFile; the Workshop compiles the units in the order their USES clauses
#      need and assembles the rest;
#   2. each assembled file gets the segment Apple's exec file gave it with the Workshop's ChangeSeg (which the
#      Workshop disks do not have: tools/lisa/lisaobj.py chseg does it here), and the one renamed routine its name;
#   3. the Workshop's Linker links the 70 objects and the Pascal library as an intrinsic library, with the map
#      from the sources' 80-odd segment names to the library's 23. Its listing is compared with Apple's own
#      listing of the same link: the same segments, each of the same size (with rules of one's own that change
#      code the sizes differ, and the build says so and goes on);
#   4. with --office (an Office System ProFile from tools/lisa/lisa-install.sh or the one-command build, and its
#      parameter memory): the code of each segment is compared with the library on that disk; the Workshop's
#      IUManager installs our library into a copy of that disk's library directory (INTRINSIC.LIB); library and
#      directory go onto a copy of the disk, and the Lisa is started from it to the desktop. --years as the
#      disk's kernel was built (tools/lisa/lisa-osbuild.sh).
#
# The results are in DIR: sys1lib.obj (the library), sys1lib-map.txt (the Linker's listing), lib-profile.dc42
# (the Workshop's disk with the sources and every object), and with --office: intrinsic.lib (the new directory),
# office-profile.dc42 with office-pm.bin (the Office System disk with the library built from source), and the
# desktop's picture. The source and everything built from it stay on the owner's computer: Apple's licence
# allows neither to be passed on. Exit status 0 when the library is linked and, with --office, the Office System
# has started on it.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= src= profile= pm= out= speed=16 edits= office= officepm= years=stand-in startopts=
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --src) src=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --edits) edits="$edits --edits $2"; shift 2 ;;
    --desktop) edits="$edits --edits $top/tools/lisa/edits/desktop-lib.edits"; shift ;;
    --colour) edits="$edits --edits $top/tools/lisa/edits/colour-lib.edits"; shift ;;
    --cpu) startopts="$startopts --cpu $2 --cpu-compat=loader"; shift 2 ;;
    --ram) startopts="$startopts --ram $2"; shift 2 ;;
    --office) office=$2; shift 2 ;;
    --office-pm) officepm=$2; shift 2 ;;
    --years) years=$2; shift 2 ;;
    *) echo "lisa-syslib: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$src" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-syslib.sh/,/^#  *\[--office/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
if [ -n "$office" ] && [ -z "$officepm" ]; then
    echo "lisa-syslib: --office needs --office-pm, the disk's parameter memory" >&2
    exit 2
fi
if [ ! -d "$src/LISA_OS/LIBS" ]; then
    echo "lisa-syslib: $src/LISA_OS/LIBS is missing: --src is the folder that holds LISA_OS" >&2
    exit 2
fi
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
    echo "lisa-syslib: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
sh "$top/tools/lisa/build.sh" --if-old "$top/build/lisa" > /dev/null
py="python3 -I"
lib="$py $top/tools/lisa/lisalib.py"
fs="$py $top/tools/lisa/lisafs.py"
obj="$py $top/tools/lisa/lisaobj.py"
put="$py $top/tools/lisa/lisaput.py"
mkdir -p "$out/shots" "$out/seg"

# one run of the Lisa: run NAME SCRIPT PROFILE PM [LISARUN OPTIONS]
run() {
    name=$1 script=$2 disk=$3 mem=$4
    shift 4
    if ! OUT="$out/shots" "$lisarun" "$@" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
            --profile "$disk" --pm "$mem" --date now --speed "$speed" \
            --script "$script" --screen "$out/$name.pbm" > "$out/$name.log" 2>&1; then
        tail -n 3 "$out/$name.log" >&2
        echo "lisa-syslib: the $name run did not finish; the screens are in $out/shots and $out/$name.pbm" >&2
        exit 1
    fi
}

# 1. the sources onto a copy of the Workshop's ProFile; compile and assemble
# shellcheck disable=SC2086 # $edits holds --edits FILE pairs (file names without spaces)
$lib prepare "$src" "$out/src" $edits
$lib script "$out/src/plan.txt" "$out/compile.lsc"
$put "$profile" "$out/lib-profile.dc42" --list "$out/src/list.txt" | tail -1
cp "$pm" "$out/lib-pm.bin"
echo "lisa-syslib: compiling and assembling $(wc -l < "$out/src/plan.txt") files (the log in $out/compile.log)"
run compile "$out/compile.lsc" "$out/lib-profile.dc42" "$out/lib-pm.bin"
$fs "$out/lib-profile.dc42" | awk '{print toupper($NF)}' > "$out/files.txt"
missing=
while read -r kind source object segment; do
    grep -q -x "$object.OBJ" "$out/files.txt" || missing="$missing $object"
done < "$out/src/plan.txt"
if [ -n "$missing" ]; then
    echo "lisa-syslib: not made:$missing (the compiler's screens are in $out/shots)" >&2
    exit 1
fi

# 2. the segments of the assembled files, and the routine the assembler could not be given by its name
replace=
while read -r kind source object segment; do
    [ "$kind" = assemb ] || continue
    if [ "$segment" = - ] && [ "$object" != LIBQD/LINES ]; then
        continue
    fi
    name=$(echo "$object" | tr '/' '-')
    $fs "$out/lib-profile.dc42" get "$object.OBJ" "$out/seg/$name.obj"
    cp "$out/seg/$name.obj" "$out/seg/$name.new"
    if [ "$segment" != - ]; then
        # a file that names a segment of its own in every module has it changed too, as ChangeSeg did
        $obj chseg "$out/seg/$name.obj" "$out/seg/$name.new" "$segment" 2> /dev/null ||
            $obj chseg "$out/seg/$name.obj" "$out/seg/$name.new" "$segment" all
    fi
    if [ "$object" = LIBQD/LINES ]; then
        $lib fixmove "$out/seg/$name.new" "$out/seg/$name.fix"
        mv "$out/seg/$name.fix" "$out/seg/$name.new"
    fi
    replace="$replace $object.OBJ=$out/seg/$name.new"
done < "$out/src/plan.txt"
# shellcheck disable=SC2086 # $replace holds NAME=FILE pairs (names without spaces)
$put "$out/lib-profile.dc42" "$out/lib-profile.new" --replace $replace > /dev/null
mv "$out/lib-profile.new" "$out/lib-profile.dc42"

# 3. link
$lib linkscript "$out/src/inputs.txt" "$out/src/maps.txt" "$out/link.lsc" LIB/SYS1LIB LIB/SYS1MAP
echo "lisa-syslib: linking the library from $(wc -l < "$out/src/inputs.txt") objects (the log in $out/link.log)"
run link "$out/link.lsc" "$out/lib-profile.dc42" "$out/lib-pm.bin"
if ! $fs "$out/lib-profile.dc42" get LIB/SYS1LIB.OBJ "$out/sys1lib.obj" 2> /dev/null; then
    echo "lisa-syslib: the Linker made no library; its screen is $out/shots/link.pbm" >&2
    exit 1
fi
$fs "$out/lib-profile.dc42" get LIB/SYS1MAP.TEXT "$out/sys1lib-map.lisa"
$py "$top/tools/lisa/lisatext.py" from-lisa "$out/sys1lib-map.lisa" "$out/sys1lib-map.txt"
rm -f "$out/sys1lib-map.lisa"
if ! grep -q 'usable IULibrary' "$out/sys1lib-map.txt"; then
    echo "lisa-syslib: the Linker did not call its output a usable library (its listing: $out/sys1lib-map.txt)" >&2
    exit 1
fi
same=yes
$lib sizes "$src" "$out/sys1lib-map.txt" || same=no
if [ "$same" = no ] && [ -z "$edits" ]; then
    echo "lisa-syslib: built without rules of our own, the library should be the size of Apple's" >&2
    exit 1
fi
echo "lisa-syslib: the library is $out/sys1lib.obj ($(wc -c < "$out/sys1lib.obj" | tr -d ' ') bytes)"
if [ -z "$office" ]; then
    exit 0
fi

# 4. onto a copy of the Office System's disk: compare, install into its directory, start
$fs "$office" get SYS1LIB.OBJ "$out/office-sys1lib.obj"
$fs "$office" get SYSTEM.UNPACK "$out/office-unpack.bin"
$fs "$office" get INTRINSIC.LIB "$out/office-intrinsic.lib"
$obj code "$out/sys1lib.obj" | sort > "$out/code-ours.txt"
$obj code "$out/office-sys1lib.obj" "$out/office-unpack.bin" | sort > "$out/code-office.txt"
if cmp -s "$out/code-ours.txt" "$out/code-office.txt"; then
    echo "lisa-syslib: the code of all $(wc -l < "$out/code-ours.txt" | tr -d ' ') segments is, byte for byte, that of the library on the Office System's disk"
else
    differ=$(diff "$out/code-ours.txt" "$out/code-office.txt" | grep -c '^<' || true)
    echo "lisa-syslib: $differ segments' code is not that of the library on the Office System's disk"
fi
rm -f "$out/office-sys1lib.obj" "$out/office-unpack.bin"
number=$($lib filenumber "$out/office-intrinsic.lib" SYS1LIB.OBJ)
$lib installscript "$number" LIB/OFFICE.LIB LIB/NEW.LIB LIB/SYS1LIB SYS1LIB "$out/install.lsc"
$put "$out/lib-profile.dc42" "$out/lib-profile.new" "LIB/OFFICE.LIB=$out/office-intrinsic.lib" > /dev/null
mv "$out/lib-profile.new" "$out/lib-profile.dc42"
echo "lisa-syslib: the Workshop's IUManager installs the library as file $number of the Office System's directory"
run install "$out/install.lsc" "$out/lib-profile.dc42" "$out/lib-pm.bin"
if ! $fs "$out/lib-profile.dc42" get LIB/NEW.LIB "$out/intrinsic.lib" 2> /dev/null; then
    echo "lisa-syslib: IUManager wrote no directory; its screens are $out/shots/install-*.pbm" >&2
    exit 1
fi
if [ "$($lib filenumber "$out/intrinsic.lib" SYS1LIB.OBJ)" != "$number" ]; then
    echo "lisa-syslib: the new directory does not name SYS1LIB.OBJ as file $number" >&2
    exit 1
fi
$put "$office" "$out/office-profile.dc42" --replace "SYS1LIB.OBJ=$out/sys1lib.obj" \
    "INTRINSIC.LIB=$out/intrinsic.lib" | tail -1
cp "$officepm" "$out/office-pm.bin"
cat > "$out/start.lsc" << 'EOF'
busy 300
quiet 6 600
wait 10
shot ${OUT}/desktop.pbm
dclick 660 340
wait 30
shot ${OUT}/disk-window.pbm
power
off 300
end
EOF
echo "lisa-syslib: starting the Office System on the library built from source (the log in $out/start.log)"
# shellcheck disable=SC2086 # $startopts holds options
run start "$out/start.lsc" "$out/office-profile.dc42" "$out/office-pm.bin" --years "$years" $startopts
# (the run ends when the Office System, asked by the power switch, has put its things away and turned the Lisa
# off: a Lisa that stopped on the way to the desktop stays on, and the run fails above. Everything on that
# desktop, the menu bar, the icons and the window, is drawn through this library.)
echo "lisa-syslib: the Office System started on the library built from source, opened the disk's window and"
echo "  turned the Lisa off. The disk is $out/office-profile.dc42 with $out/office-pm.bin;"
echo "  the desktop's picture is $out/shots/desktop.pbm and the window's $out/shots/disk-window.pbm."
