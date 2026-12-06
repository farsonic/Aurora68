#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# mac-test.sh EMU68HOSTED DIR
#
# On the Mac (docs/native/01-plan.md): the native build against the results the Linux builds give (DIR, made by
# tests/mac-kit.sh). Every block of every translation test program must translate to the same code (its hash), and
# every run test must end with the same 68k registers. Plain sh and the Mac's own tools: no qemu, no m68k binutils.
# Prints "ALL OK" when everything agrees.

set -u
EXE=${1:?usage: mac-test.sh EMU68HOSTED DIR}
DIR=${2:?usage: mac-test.sh EMU68HOSTED DIR}
OUT=${TMPDIR:-/tmp}/emu68-mac-test
mkdir -p "$OUT"
fail=0

# the registers from a run's output, as run.sh normalises them: the D and A lines, and the CCR from SR=
regs() {
    while IFS= read -r line; do
        case $line in
            D0=*|A0=*) echo "$line" ;;
            PC=*)
                sr=${line#*SR=}
                sr=${sr%% *}
                printf 'CCR=%02x\n' $((0x$sr % 32))
                ;;
        esac
    done < "$1"
}

for exp in "$DIR"/tr-*.le; do
    name=$(basename "$exp" .le)
    base=${name%-double}
    bin=$DIR/$base.bin
    size=$(wc -c < "$bin")
    range=$(printf '%x-%x/2' $((0x10000)) $((0x10000 + size)))
    if [ "$name" = "$base" ]; then
        "$EXE" "$bin" 10000 "$range" > "$OUT/$name.out" 2> "$OUT/$name.log"
    else
        "$EXE" "$bin" 10000 "$range" mac.fpu=double > "$OUT/$name.out" 2> "$OUT/$name.log"
    fi
    r=$?
    n=$(wc -l < "$exp" | tr -d ' ')
    if [ $r -ne 0 ]; then
        echo "FAIL $name: exit $r (see $OUT/$name.log)"
        fail=1
    elif cmp -s "$exp" "$OUT/$name.out"; then
        echo "ok   $name: $n blocks translated alike"
    else
        echo "FAIL $name: $(diff "$exp" "$OUT/$name.out" | grep -c '^<') of $n lines differ (diff $exp $OUT/$name.out)"
        fail=1
    fi
done

for exp in "$DIR"/run-*.regs; do
    name=$(basename "$exp" .regs)
    bin=$DIR/$name.bin
    "$EXE" host.run=10000 "$bin" 10000 > "$OUT/$name.raw" 2> "$OUT/$name.log"
    regs "$OUT/$name.raw" > "$OUT/$name.regs"
    if cmp -s "$exp" "$OUT/$name.regs"; then
        echo "ok   $name"
    else
        echo "FAIL $name (see $OUT/$name.raw, $OUT/$name.log):"
        diff "$exp" "$OUT/$name.regs" | sed 's/^/    /'
        fail=1
    fi
    if [ -e "$DIR/$name.dregs" ]; then
        "$EXE" host.run=10000 mac.fpu=double "$bin" 10000 > "$OUT/$name.draw" 2> "$OUT/$name.dlog"
        regs "$OUT/$name.draw" > "$OUT/$name.dregs"
        if cmp -s "$DIR/$name.dregs" "$OUT/$name.dregs"; then
            echo "ok   $name (mac.fpu=double)"
        else
            echo "FAIL $name (mac.fpu=double; see $OUT/$name.draw):"
            diff "$DIR/$name.dregs" "$OUT/$name.dregs" | sed 's/^/    /'
            fail=1
        fi
    fi
done

[ $fail -eq 0 ] && echo "ALL OK"
exit $fail
