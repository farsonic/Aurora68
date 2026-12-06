#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# mac-kit.sh BUILD DIR [--check]
#
# The Mac's expected results (docs/native/01-plan.md), from the Linux builds, for tests/mac-test.sh to check the native
# Mac build against without qemu or m68k binutils there. Into DIR:
#   tr-NAME.bin, tr-NAME.le, tr-NAME-double.le   a translation test program and the hashes of every block the
#                                                little-endian build makes of it (exact FPU, then mac.fpu=double)
#   run-NAME.bin, run-NAME.regs [, .dregs]       a run test and the registers it must end with: qemu-m68k's 68040 for
#                                                run_*.s (and the builds' with mac.fpu=double), the test's own for sv_*.s
# Run after tests/run.sh (make mac-kit does both). --check makes them in BUILD/mac-kit and compares with DIR instead.

set -u
BUILD=${1:?usage: mac-kit.sh BUILD DIR [--check]}
DIR=${2:?usage: mac-kit.sh BUILD DIR [--check]}
HERE=$(dirname "$0")
LE=$BUILD/le/emu68-hosted
T=$DIR
if [ "${3:-}" = --check ]; then
    T=$BUILD/mac-kit
fi
mkdir -p "$T"
rm -f "$T"/tr-* "$T"/run-*
fail=0

for bin in "$BUILD"/tests/*.bin; do
    t=$(basename "$bin" .bin)
    cp "$bin" "$T/tr-$t.bin"
    size=$(wc -c < "$bin")
    range=$(printf '%x-%x/2' $((0x10000)) $((0x10000 + size)))
    qemu-aarch64 "$LE" "$bin" 10000 "$range" > "$T/tr-$t.le" 2> /dev/null || { echo "FAIL kit: $t"; fail=1; }
    qemu-aarch64 "$LE" "$bin" 10000 "$range" mac.fpu=double > "$T/tr-$t-double.le" 2> /dev/null ||
        { echo "FAIL kit: $t (mac.fpu=double)"; fail=1; }
done

for src in "$HERE"/run_*.s "$HERE"/sv_*.s; do
    t=$(basename "$src" .s)
    cp "$BUILD/run/$t.bin" "$T/run-$t.bin"
    case $t in
        run_*)
            cp "$BUILD/run/$t.ref" "$T/run-$t.regs"
            cp "$BUILD/run/$t.dle" "$T/run-$t.dregs"
            ;;
        sv_*)
            grep -q '^D0=00000000 ' "$BUILD/run/$t.le" || { echo "FAIL kit: $t does not pass here"; fail=1; }
            cp "$BUILD/run/$t.le" "$T/run-$t.regs"
            ;;
    esac
done

if [ "$T" != "$DIR" ]; then
    for f in "$T"/* "$DIR"/tr-* "$DIR"/run-*; do
        n=$(basename "$f")
        if [ ! -e "$DIR/$n" ] || [ ! -e "$T/$n" ] || ! cmp -s "$T/$n" "$DIR/$n"; then
            echo "FAIL mac kit: $n is not current (make mac-kit, then commit $DIR)"
            fail=1
            break
        fi
    done
    [ $fail -eq 0 ] && echo "ok   mac kit current ($DIR)"
else
    [ $fail -eq 0 ] && echo "mac kit written to $DIR ($(ls "$DIR" | wc -l | tr -d ' ') files)"
fi
exit $fail
