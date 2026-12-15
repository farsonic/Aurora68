#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-osbuild.sh - builds the Lisa OS kernel (SYSTEM.OS) and its low-level drivers (SYSTEM.LLD) from
# the owner's copy of Apple's source release on the Lisa Workshop in lisarun, installs them on a copy of the
# Workshop ProFile and boots them: the fourth step of the one-command build (docs/29-lisa-source.md, section 3;
# docs/28-lisa.md, sections 19 and 20).
#
# Backstory (14 December 2026): written when the Workshop first compiled the release's units copied onto its
# ProFile, and finished the same day when the kernel linked from them booted. The plan (tools/lisa/lisasrc.py)
# comes from the sources themselves; the exec files that compile and assemble each unit and the link list are the
# release's own (LISA_OS/BUILD, "OS exec files"). Later that day the build learned to change the source on the way
# in (tools/lisa/lisaedit.py rules, --edits) and to build SYSTEM.LLD too, for the first change: real years
# (--years real, tools/lisa/edits/years.edits), and in the evening to build a kernel for the 68020 and 68030
# (--cpu, tools/lisa/edits/cpu020.edits).
#
#   tools/lisa/lisa-osbuild.sh --roms DIR --src DIR --profile FILE --pm FILE --out DIR [--lpcc DIR --libs DIR] [--speed N] [--years real|YYYY] [--osversion A.B.C] [--cpu 68020|68030] [--ram N] [--switches source] [--names off] [--bigdisk] [--desktop] [--edits RULES]...
#
# --years real builds with the rules in tools/lisa/edits/years.edits, which read the clock's year as 2021 to 2036,
# and runs the Lisa with lisarun --years real, the clock such a system expects (lisa.years=real on the Pi).
# --years YYYY (2022 to 2049; that evening, for the years after 2036) builds with tools/lisa/edits/years-from.edits
# filled in for the sixteen years from YYYY: such a kernel counts its time stamps from 1929 and not 1901, so they
# last to 2065, and reads dates written by any other Lisa OS 28 years late (lisarun --years YYYY, lisa.years=YYYY).
# --osversion A.B.C (the same evening) gives the kernel a version of one's own in place of the release's 13.3.1,
# with tools/lisa/edits/osversion.edits: A is 1 to 327, B and C one digit each. Each
# --edits adds a file of rules of one's own. --cpu 68020 or 68030 builds with tools/lisa/edits/cpu020.edits, a
# kernel for those chips only: the Workshop still compiles on the 68000, and the kernel is then booted on the chip
# asked for, with Apple's boot loader given the 68000's frames (lisarun --cpu-compat=loader, lisa.cpu=68020-loader
# on the Pi). --ram N (3 to 128, in MB) builds a kernel for the emulated machine with more than a Lisa's 2 MB and
# for that machine only (lisarun --ram N, lisa.ram=N on the Pi): with tools/lisa/edits/mem.edits to 15 MB, and
# from 16 MB with tools/lisa/edits/mem128.edits, whose kernel keeps page numbers in 32 bits; the Workshop still
# compiles on the plain machine, and the new kernel is then booted with N MB. --bigdisk (later that evening)
# builds the ProFile driver too, with tools/lisa/edits/bigdisk.edits: a driver that takes a drive of up to
# 262,136 blocks (128 MB) at its word, where Apple's takes one above 30,000 for a 5 MB ProFile. The driver is
# linked as the release links its other drivers (tools/lisa/scripts/os-link-profile.lsc), put in place of the
# Workshop ProFile's SYSTEM.CD_PROFILE, so that the boot in step 5 is from it, and left in DIR as
# system.cd_profile.obj. It asks nothing of the machine: it is as good on a Lisa with a ProFile. --desktop (that
# night) builds with tools/lisa/edits/desktop.edits: a kernel and drivers that take a larger screen when the
# machine offers one (lisarun --desktop WxH, lisa.screen=WxH on the Pi) and are as they were when it does not;
# the Office System draws on such a screen only with the system library built for it as well
# (tools/lisa/lisa-syslib.sh --desktop). The boot in step 5 is without the offer.
#
# The kernel is laid out as the ones Apple shipped with 3.0 (docs/28-lisa.md, section 22), which the Office
# System needs: the kernel's jump table must hold the same entries in the same order. Two things give that. The
# rules in tools/lisa/edits/release.edits switch off the performance measurements and the Twiggy driver, which
# the source release has on; --switches source leaves them as the release has them (such a kernel runs the
# Workshop only). And each assembled file's code is put in the segment Apple's build gave it (the table before
# step 4), a step of Apple's build that the release's files do not record. The build says whether the table came
# out in that order. --names off compiles every unit without the procedure names Lisa Pascal puts after each
# routine by default, as Apple's kernels were; it makes the kernel about 7 KB smaller and changes nothing else.
#
# --src is the top of the release (the folder holding LISA_OS). FILE is a 10 MB Workshop ProFile from
# tools/lisa/lisa-workshop.sh --size 10; it is copied, never written. The results are in DIR: os-profile.dc42
# (the copy, with the source, every object the Workshop made and the new SYSTEM.OS installed), system.os.obj (the
# linked kernel), plan.txt, missing.txt, the logs and the screens. The source and everything built from it stay
# on the owner's computer: Apple's licence allows neither to be passed on. Exit status 0 when the kernel built
# from source has booted the Workshop and turned the Lisa off.
#
# --lpcc DIR --libs DIR (15 December 2026, the owner's request): compile, assemble and link on this computer with
# the Lisa Pascal cross compiler (DIR a checkout from tools/lisa/lisa-lpcc-get.sh; the libraries' folder from
# tools/lisa/lisahost.py boot, out of the owner's Workshop disks) instead of on the Workshop in lisarun: seconds
# instead of the longest step of the build, and the same objects and the same SYSTEM.OS, SYSTEM.LLD and
# SYSTEM.CD_PROFILE, byte for byte (docs/29-lisa-source.md, section 11). The work is in DIR/host (the source
# under its Lisa names, OBJECT/ and logs/), and DIR/psyscall.obj is left for the programs built after the kernel.
# --roms, --profile and --pm are then needed only for the boot test (step 5), which is made when they are given:
# the new kernel and drivers in place of the Workshop ProFile's own on a copy of it (os-profile.dc42), started
# as before. Without them nothing of the Lisa runs here; the one-command build starts the finished disk at its end.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= src= profile= pm= out= lpcc= libs= speed=16 years=stand-in edits= cpu=68000 names=on switches=release ram=2 osversion= bigdisk=0 desktop=0
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --src) src=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --lpcc) lpcc=$2; shift 2 ;;
    --libs) libs=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --years) years=$2; shift 2 ;;
    --osversion) osversion=$2; shift 2 ;;
    --edits) edits="$edits --edits $2"; shift 2 ;;
    --bigdisk) bigdisk=1; shift ;;
    --desktop) desktop=1; shift ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    --names) names=$2; shift 2 ;;
    --switches) switches=$2; shift 2 ;;
    *) echo "lisa-osbuild: unknown argument $1" >&2; exit 2 ;;
    esac
done
usage() {
    sed -n '/^#   tools\/lisa\/lisa-osbuild.sh/p' "$0" | sed 's/^# *//' >&2
    exit 2
}
boottest=1
if [ -n "$lpcc" ] || [ -n "$libs" ]; then
    # the cross compiler: the Lisa runs only for the boot test, when its ROMs and a Workshop ProFile are given
    [ -n "$lpcc" ] && [ -n "$libs" ] && [ -n "$src" ] && [ -n "$out" ] || usage
    if [ -z "$roms" ] && [ -z "$profile" ] && [ -z "$pm" ]; then
        boottest=0
    elif [ -z "$roms" ] || [ -z "$profile" ] || [ -z "$pm" ]; then
        echo "lisa-osbuild: the boot test needs --roms, --profile and --pm together (or none of them, for no test)" >&2
        exit 2
    fi
elif [ -z "$roms" ] || [ -z "$src" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    usage
fi
# rules with words to fill in are written into OUT with the words filled, and applied from there
filled=
case "$years" in
real) edits=" --edits $top/tools/lisa/edits/years.edits$edits" ;;
stand-in) ;;
20[2-4][0-9])
    if [ "$years" -lt 2022 ]; then
        echo "lisa-osbuild: --years $years: the sixteen years from 2021 are --years real; a year is 2022 to 2049" >&2
        exit 2
    fi
    filled="$filled years-from"
    edits=" --edits $out/years-from.edits$edits" ;;
*) echo "lisa-osbuild: --years is real, stand-in or the first of sixteen years, 2022 to 2049" >&2; exit 2 ;;
esac
osnumber=
if [ -n "$osversion" ]; then
    if ! echo "$osversion" | grep -q -x -E '[1-9][0-9]{0,2}\.[0-9]\.[0-9]'; then
        echo "lisa-osbuild: --osversion is A.B.C: A from 1 to 327, B and C one digit each (the release is 13.3.1)" >&2
        exit 2
    fi
    osnumber=$(echo "$osversion" | awk -F. '{print $1 * 100 + $2 * 10 + $3}')
    if [ "$osnumber" -gt 32767 ]; then
        echo "lisa-osbuild: --osversion $osversion: the number is kept in 16 bits, so A is 327 at most" >&2
        exit 2
    fi
    filled="$filled osversion"
    edits="$edits --edits $out/osversion.edits"
fi
case "$cpu" in
68000) bootcpu= ;;
68020|68030) edits=" --edits $top/tools/lisa/edits/cpu020.edits$edits" bootcpu="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-osbuild: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) bootram= ;;
3|4|5|6|7|8|9|10|11|12|13|14|15) edits=" --edits $top/tools/lisa/edits/mem.edits$edits" bootram="--ram $ram" ;;
*) if [ "$ram" -ge 16 ] 2> /dev/null && [ "$ram" -le 128 ]; then
       edits=" --edits $top/tools/lisa/edits/mem128.edits$edits" bootram="--ram $ram"
   else
       echo "lisa-osbuild: --ram is 2 to 128 (MB)" >&2; exit 2
   fi ;;
esac
if [ "$bigdisk" = 1 ]; then
    edits=" --edits $top/tools/lisa/edits/bigdisk.edits$edits"
fi
if [ "$desktop" = 1 ]; then
    edits=" --edits $top/tools/lisa/edits/desktop.edits$edits"
fi
case "$switches" in
release) edits=" --edits $top/tools/lisa/edits/release.edits$edits" ;;
source) ;;
*) echo "lisa-osbuild: --switches is release or source" >&2; exit 2 ;;
esac
case "$names" in
on) ;;
off) edits="$edits --no-names" ;;
*) echo "lisa-osbuild: --names is on or off" >&2; exit 2 ;;
esac
L=$src/LISA_OS
for d in OS LIBS/LIBHW BUILD "OS exec files"; do
    if [ ! -d "$L/$d" ]; then
        echo "lisa-osbuild: $L/$d is missing: --src is the folder that holds LISA_OS" >&2
        exit 2
    fi
done
linklist="$L/OS exec files/BUILD-LINKLIST.TEXT.unix.txt"
if [ ! -f "$linklist" ]; then
    echo "lisa-osbuild: the kernel's link list is missing: $linklist" >&2
    exit 2
fi
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
if [ "$boottest" = 1 ]; then
    hi=$(rom '341-?0175') || true
    lo=$(rom '341-?0176') || true
    io=$(rom '341-?0290') || true
    prom=$(rom '342-?0172') || true
    if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
        echo "lisa-osbuild: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
        exit 2
    fi
    lisarun=$top/build/lisa/lisarun
    if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
            [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
        sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
    fi
fi
if [ -n "$lpcc" ]; then
    for f in pascal/lpc.py assembler/assembler.py linker/lisalinker.py; do
        if [ ! -f "$lpcc/$f" ]; then
            echo "lisa-osbuild: $lpcc has no $f: --lpcc is a checkout of the cross compiler (tools/lisa/lisa-lpcc-get.sh)" >&2
            exit 2
        fi
    done
    if [ ! -f "$libs/Intrinsic.Lib" ]; then
        echo "lisa-osbuild: $libs has no Intrinsic.Lib: --libs is the folder tools/lisa/lisahost.py boot made" >&2
        exit 2
    fi
fi
py="python3 -I"
mkdir -p "$out/shots"
for rules in $filled; do
    case "$rules" in
    years-from)
        sed -e "s/@FIRST@/$years/g" -e "s/@LAST@/$((years + 15))/g" \
            -e "s/@ADD@/$(((16 - (years - 1980) % 16) % 16))/g" \
            -e "s/@OLDFIRST@/$((years - 100))/g" -e "s/@OLDLAST@/$((years - 85))/g" \
            "$top/tools/lisa/edits/years-from.edits" > "$out/years-from.edits" ;;
    osversion)
        sed -e "s/@NUMBER@/$osnumber/g" -e "s/@TEXT@/$osversion/g" \
            "$top/tools/lisa/edits/osversion.edits" > "$out/osversion.edits" ;;
    esac
done

# one run of the Lisa on the build's ProFile: run NAME SCRIPT [LISARUN OPTIONS]
run() {
    name=$1 script=$2
    shift 2
    if ! OUT="$out/shots" "$lisarun" "$@" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
            --profile "$out/os-profile.dc42" --pm "$out/os-pm.bin" --date now --years "$years" --speed "$speed" \
            --script "$script" --screen "$out/$name.pbm" > "$out/$name.log" 2>&1; then
        tail -n 3 "$out/$name.log" >&2
        echo "lisa-osbuild: the $name run did not finish; the screens are in $out/shots and $out/$name.pbm" >&2
        exit 1
    fi
}

# 1. the release's files under their Lisa names on a copy of the Workshop ProFile; the exec files of
#    LISA_OS/BUILD are the Workshop 3.0 ones and come first, the OS's link list from "OS exec files" after them
# shellcheck disable=SC2086 # $edits holds --edits FILE pairs (file names without spaces)
$py "$top/tools/lisa/lisasrc.py" prepare "$out/src" $edits "$L/BUILD" "$L/OS exec files" "$L/OS" "$L/LIBS/LIBHW"
$py "$top/tools/lisa/lisasrc.py" plan "$L/OS" "$L/LIBS/LIBHW" > "$out/plan.txt"
host=$out/host
if [ -n "$lpcc" ]; then
    # 2. compile and assemble here, with the cross compiler, in OUT/host (an object made again replaces the old)
    echo "lisa-osbuild: compiling and assembling $(wc -l < "$out/plan.txt") units with the cross compiler (the logs in $host/logs)"
    $py "$top/tools/lisa/lisahost.py" tree "$out/src/list.txt" "$host" > /dev/null
    $py "$top/tools/lisa/lisahost.py" make "$lpcc" "$libs" "$host" "$out/plan.txt" "$out/missing.txt" |
        sed 's/^lisahost: /lisa-osbuild: /'
    (cd "$host" && ls OBJECT) | sed 's,^,OBJECT/,' | LC_ALL=C tr 'a-z' 'A-Z' > "$out/files.txt"
else
    $py "$top/tools/lisa/lisasrc.py" script "$out/plan.txt" "$out/oscompile.lsc"
    $py "$top/tools/lisa/lisaput.py" "$profile" "$out/os-profile.dc42" --list "$out/src/list.txt" | tail -1
    cp "$pm" "$out/os-pm.bin"

    # 2. compile and assemble
    echo "lisa-osbuild: compiling and assembling $(wc -l < "$out/plan.txt") units (the log in $out/oscompile.log)"
    run oscompile "$out/oscompile.lsc"
    $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" | awk '{print toupper($NF)}' > "$out/files.txt"
    made=0 missing=0
    : > "$out/missing.txt"
    while read -r kind source obj; do
        if grep -q -x "$obj.OBJ" "$out/files.txt"; then
            made=$((made + 1))
        else
            missing=$((missing + 1))
            echo "$kind $source $obj" >> "$out/missing.txt"
        fi
    done < "$out/plan.txt"
    echo "lisa-osbuild: $made objects made, $missing not (listed in $out/missing.txt)"
fi

# 3. every object the kernel's link list names must be there (units outside the kernel may fail to build)
need=0 lacking=
# (LC_ALL=C: the list is Lisa text, and a Mac's tr stops at a byte that is not UTF-8, which left this check empty)
for obj in $(LC_ALL=C tr '\r' '\n' < "$linklist" | LC_ALL=C grep -i '^object/' | LC_ALL=C tr 'a-z' 'A-Z'); do
    need=$((need + 1))
    grep -q -x "$obj.OBJ" "$out/files.txt" || lacking="$lacking $obj"
done
if [ "$need" -eq 0 ]; then
    echo "lisa-osbuild: the kernel's link list $linklist names no objects (it could not be read?)" >&2
    exit 1
fi
if [ -n "$lacking" ]; then
    echo "lisa-osbuild: the kernel cannot be linked; not built:$lacking" >&2
    exit 1
fi

# 4. the segment of each assembled file, then link, install as SYSTEM.OS and SYSTEM.LLD. Apple's exec file for
#    an assembly ends by giving the object a segment with the Workshop's ChangeSeg; which segment each file got
#    is not in the release. The table below was read from the kernel on Apple's Workshop 3.0 disk: each file's
#    code was found in that kernel's segments, and the lengths then came out the same to the byte for every
#    segment whose source has not changed. The release's own link map (OS exec files, LINKMAP) agrees. The
#    assembly files not listed stay in the unnamed segment; FSASM names its segments itself.
segments='CDCONFIGASM:fs4 DBGASM:debugRes PROCASM:kr_prims INITRAP:kr_prims EXCEPASM:kr_prims MMASM:kr_prims
    NMIHANDLER:kr_prims MOVER:krgenio STARASM2:init STARASM3:initcd'
if [ -n "$lpcc" ]; then
    for pair in $segments; do
        obj=${pair%%:*}
        $py "$top/tools/lisa/lisaobj.py" chseg "$host/OBJECT/$obj.OBJ" "$host/OBJECT/$obj.new" "${pair##*:}"
        mv "$host/OBJECT/$obj.new" "$host/OBJECT/$obj.OBJ"
    done
    # the link list as the build has it (its own copy, with any rules made), the objects in its order
    objects=$($py "$top/tools/lisa/lisahost.py" linklist "$host/BUILD/LINKLIST.TEXT")
    echo "lisa-osbuild: linking the kernel from $need objects and the low-level drivers with the cross linker (the log in $out/oslink.log)"
    {
        # shellcheck disable=SC2086 # $objects holds Lisa names (without spaces)
        $py "$top/tools/lisa/lisahost.py" link "$lpcc" "$libs" "$host" OBJECT/SYSTEM.OS --no-osdata --domain0 \
            -m "$out/system.os.map" $objects
        $py "$top/tools/lisa/lisahost.py" link "$lpcc" "$libs" "$host" OBJECT/SYSTEM.LLD --no-osdata \
            OBJECT/DRIVERS OBJECT/DRVRMAIN IOSPASLIB
        if [ "$bigdisk" = 1 ]; then
            $py "$top/tools/lisa/lisahost.py" link "$lpcc" "$libs" "$host" OBJECT/CDPROFILE --no-osdata --domain0 \
                OBJECT/DRIVERASM OBJECT/PROFILEASM OBJECT/DRIVERMAIN OBJECT/PROFILE OBJECT/OSINTPASLIB
        fi
    } > "$out/oslink.log" 2>&1 || {
        tail -n 20 "$out/oslink.log" >&2
        echo "lisa-osbuild: the link did not succeed (the log in $out/oslink.log)" >&2
        exit 1
    }
    cp "$host/OBJECT/SYSTEM.OS.OBJ" "$out/system.os.obj"
    cp "$host/OBJECT/SYSTEM.LLD.OBJ" "$out/system.lld.obj"
    cdname= cdput=
    if [ "$bigdisk" = 1 ]; then
        cp "$host/OBJECT/CDPROFILE.OBJ" "$out/system.cd_profile.obj"
        cdname=", system.cd_profile.obj" cdput="SYSTEM.CD_PROFILE=$out/system.cd_profile.obj"
    fi
    # the interface of the privileged system calls, which the Clock and Aurora68's tools are compiled against
    cp "$host/OBJECT/PSYSCALL.OBJ" "$out/psyscall.obj"
    $py "$top/tools/lisa/lisaobj.py" check "$out/system.os.obj"
    if [ "$($py "$top/tools/lisa/lisaobj.py" jumps "$out/system.os.obj")" = "502 3a5f6007ce3344d9" ]; then
        echo "lisa-osbuild: the jump table is laid out as in Apple's 3.0 kernels: this kernel runs the Office System too"
    else
        echo "lisa-osbuild: the jump table is not laid out as in Apple's 3.0 kernels: this kernel runs the Workshop only"
    fi
    if [ "$boottest" = 0 ]; then
        echo "lisa-osbuild: built with the cross compiler, in $out: system.os.obj, system.lld.obj$cdname"
        exit 0
    fi
    # for the boot test: the Workshop's ProFile with the new kernel and drivers in place of its own
    $py "$top/tools/lisa/lisaput.py" "$profile" "$out/os-profile.dc42" --replace "SYSTEM.OS=$out/system.os.obj" \
        "SYSTEM.LLD=$out/system.lld.obj" ${cdput:+"$cdput"} > /dev/null
    cp "$pm" "$out/os-pm.bin"
else
    mkdir -p "$out/seg"
    replace=
    for pair in $segments; do
        obj=${pair%%:*}
        $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get "OBJECT/$obj.OBJ" "$out/seg/$obj.obj"
        $py "$top/tools/lisa/lisaobj.py" chseg "$out/seg/$obj.obj" "$out/seg/$obj.new" "${pair##*:}"
        replace="$replace OBJECT/$obj.OBJ=$out/seg/$obj.new"
    done
    # shellcheck disable=SC2086 # $replace holds NAME=FILE pairs (names without spaces)
    $py "$top/tools/lisa/lisaput.py" "$out/os-profile.dc42" "$out/os-profile.new" --replace $replace > /dev/null
    mv "$out/os-profile.new" "$out/os-profile.dc42"
    echo "lisa-osbuild: linking the kernel from $need objects and the low-level drivers (the log in $out/oslink.log)"
    run oslink "$top/tools/lisa/scripts/os-link.lsc"
    $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get OBJECT/SYSTEM.OS.OBJ "$out/system.os.obj"
    $py "$top/tools/lisa/lisaobj.py" check "$out/system.os.obj"
    # 502 entries, each into the same segment as in Apple's 3.0 kernels (lisaobj.py jumps: the count and a hash of
    # the segment names in entry order, taken from the kernel on Apple's Workshop 3.0 disk)
    if [ "$($py "$top/tools/lisa/lisaobj.py" jumps "$out/system.os.obj")" = "502 3a5f6007ce3344d9" ]; then
        echo "lisa-osbuild: the jump table is laid out as in Apple's 3.0 kernels: this kernel runs the Office System too"
    else
        echo "lisa-osbuild: the jump table is not laid out as in Apple's 3.0 kernels: this kernel runs the Workshop only"
    fi
    $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get SYSTEM.OS "$out/installed.os"
    $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get OBJECT/SYSTEM.LLD.OBJ "$out/system.lld.obj"
    $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get SYSTEM.LLD "$out/installed.lld"
    if ! cmp -s "$out/system.os.obj" "$out/installed.os" || ! cmp -s "$out/system.lld.obj" "$out/installed.lld"; then
        echo "lisa-osbuild: SYSTEM.OS or SYSTEM.LLD on the ProFile is not the one just linked" >&2
        exit 1
    fi
    rm -f "$out/installed.os" "$out/installed.lld"
    if [ "$bigdisk" = 1 ]; then
        echo "lisa-osbuild: linking the ProFile driver (the log in $out/osdriver.log)"
        # (this run starts from the kernel just linked, so on the machine that kernel is for)
        # shellcheck disable=SC2086 # $bootcpu and $bootram hold lisarun options (words without spaces)
        run osdriver "$top/tools/lisa/scripts/os-link-profile.lsc" $bootcpu $bootram
        $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get OBJECT/CDPROFILE.OBJ "$out/system.cd_profile.obj"
        $py "$top/tools/lisa/lisafs.py" "$out/os-profile.dc42" get SYSTEM.CD_PROFILE "$out/installed.cd"
        if ! cmp -s "$out/system.cd_profile.obj" "$out/installed.cd"; then
            echo "lisa-osbuild: SYSTEM.CD_PROFILE on the ProFile is not the driver just linked" >&2
            exit 1
        fi
        rm -f "$out/installed.cd"
    fi
fi

# 5. boot it
echo "lisa-osbuild: booting the kernel built from source on a $cpu with $ram MB (the log in $out/osboot.log)"
# shellcheck disable=SC2086 # $bootcpu and $bootram hold lisarun options (words without spaces)
run osboot "$top/tools/lisa/scripts/os-boot.lsc" $bootcpu $bootram
echo "lisa-osbuild: the kernel and drivers built from source booted the Workshop and turned the Lisa off;"
echo "  the ProFile is $out/os-profile.dc42 (the screen at boot: $out/shots/boot-1-workshop.pbm)"
