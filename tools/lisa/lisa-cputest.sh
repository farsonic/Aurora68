#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-cputest.sh - Lisa OS on each CPU lisarun has: the 68000 first, then the 68010, 68020 and
# 68030 with the 68000's exception frames (lisaSetCpuCompat), each opening the Calculator and working out 12 x 12
# (scripts/calculator.lsc); every later CPU's Calculator must match the 68000's pixel for pixel.
#
# Backstory (14 December 2026): docs/28, section 17.5.
#
#   tools/lisa/lisa-cputest.sh --roms DIR --profile lisa-profile.dc42 --pm lisa-pm.bin --out DIR [--speed N]
#
# The ProFile is an installed one (tools/lisa/lisa-install.sh makes it); it is copied for each run, never written.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= profile= pm= out= speed=8
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    *) echo "lisa-cputest: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '10p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') && lo=$(rom '341-?0176') && io=$(rom '341-?0290') && prom=$(rom '342-?0172') || {
    echo "lisa-cputest: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
}
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ]; then
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out"
failed=0
for cpu in 68000 68010 68020 68030; do
    cp "$profile" "$out/profile.dc42"
    cp "$pm" "$out/pm.bin"
    if [ $cpu = 68000 ]; then
        extra= ref=$out/68000-calculator.pbm
        # the 68000's own picture is its reference: written by shot just before expect reads it
    else
        extra="--cpu $cpu --cpu-compat"
    fi
    if OUT="$out/$cpu-" REF="$ref" "$lisarun" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/profile.dc42" --pm "$out/pm.bin" --date now --speed "$speed" $extra \
        --script "$top/tools/lisa/scripts/calculator.lsc" --screen "$out/$cpu-end.pbm" > "$out/$cpu.log" 2>&1; then
        echo "lisa-cputest: $cpu: the Calculator as the 68000's, and the Lisa turned itself off" \
             "($(grep -o '[0-9.]* s: the Lisa has turned' "$out/$cpu.log" | cut -d' ' -f1) s)"
    else
        echo "lisa-cputest: $cpu: $(grep '^lisarun: script line\|had not ended' "$out/$cpu.log" | head -1)"
        failed=1
    fi
done
exit $failed
