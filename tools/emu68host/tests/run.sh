#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# run.sh BUILD
#
# Step 1b of the native build (docs/native/01-plan.md): run each test body tests/run_*.s on the big-endian and the
# little-endian hosted builds (host.run=10000) and on qemu-m68k's 68040 (with wrap_linux.s, which calls the body the
# same way), and compare the registers: D0-D7, A0-A7 and the CCR. Then each test again with mac.fpu=double, where the
# FPU computes in double precision (results differ from a 68040's by design): there the two builds must agree with
# each other. Then each supervisor test tests/sv_*.s (exceptions and the like, which qemu-m68k's user mode cannot run):
# it checks itself and leaves D0 = 0 when it passes, and the two builds must end with the same registers.
# Prints "ALL OK" when everything agrees.

set -u
BUILD=${1:?usage: run.sh BUILD}
HERE=$(dirname "$0")
OUT=$BUILD/run
mkdir -p "$OUT"
fail=0

# the CCR from the hosted build's last line (SR=xxxx), or the reference's CCR=xx line, as two hex digits
norm() {
    sed -n -e 's/^\(D0=.*\)$/\1/p' -e 's/^\(A0=.*\)$/\1/p' \
        -e 's/^PC=[0-9a-f]* SR=\([0-9a-f]*\).*/CCR \1/p' -e 's/^CCR=\([0-9a-f]*\)$/CCR \1/p' "$1" |
    awk '$1 == "CCR" { printf "CCR=%02x\n", ("0x" $2) % 32; next } { print }'
}

for src in "$HERE"/run_*.s; do
    t=$(basename "$src" .s)
    m68k-linux-gnu-as -m68040 -o "$OUT/$t.o" "$src" || { fail=1; continue; }
    m68k-linux-gnu-as -m68040 -o "$OUT/wrap.o" "$HERE/wrap_linux.s" || { fail=1; continue; }
    m68k-linux-gnu-ld --no-warn-rwx-segments -T "$HERE/run.ld" -e body -o "$OUT/$t.flat.elf" "$OUT/$t.o"
    m68k-linux-gnu-objcopy -O binary -j .text "$OUT/$t.flat.elf" "$OUT/$t.bin"
    m68k-linux-gnu-ld --no-warn-rwx-segments -T "$HERE/run.ld" -e _start -o "$OUT/$t.linux.elf" "$OUT/$t.o" "$OUT/wrap.o"
    timeout 60 qemu-m68k -cpu m68040 "$OUT/$t.linux.elf" > "$OUT/$t.ref.raw" 2>&1
    timeout 60 qemu-aarch64_be "$BUILD/be/emu68-hosted" host.run=10000 "$OUT/$t.bin" 10000 > "$OUT/$t.be.raw" 2> "$OUT/$t.be.log"
    timeout 60 qemu-aarch64 "$BUILD/le/emu68-hosted" host.run=10000 "$OUT/$t.bin" 10000 > "$OUT/$t.le.raw" 2> "$OUT/$t.le.log"
    for v in ref be le; do norm "$OUT/$t.$v.raw" > "$OUT/$t.$v"; done
    if [ "$(wc -l < "$OUT/$t.ref")" -ne 3 ]; then
        echo "FAIL $t: no registers from qemu-m68k (see $OUT/$t.ref.raw)"; fail=1; continue
    fi
    for v in be le; do
        if [ "$(wc -l < "$OUT/$t.$v")" -ne 3 ]; then
            echo "FAIL $t: no registers from the $v build (see $OUT/$t.$v.raw, $OUT/$t.$v.log)"; fail=1
        elif ! cmp -s "$OUT/$t.ref" "$OUT/$t.$v"; then
            echo "FAIL $t ($v):"; diff "$OUT/$t.ref" "$OUT/$t.$v" | sed 's/^/    /'; fail=1
        else
            echo "ok   $t ($v)"
        fi
    done
    timeout 60 qemu-aarch64_be "$BUILD/be/emu68-hosted" host.run=10000 mac.fpu=double "$OUT/$t.bin" 10000 \
        > "$OUT/$t.dbe.raw" 2> "$OUT/$t.dbe.log"
    timeout 60 qemu-aarch64 "$BUILD/le/emu68-hosted" host.run=10000 mac.fpu=double "$OUT/$t.bin" 10000 \
        > "$OUT/$t.dle.raw" 2> "$OUT/$t.dle.log"
    norm "$OUT/$t.dbe.raw" > "$OUT/$t.dbe"
    norm "$OUT/$t.dle.raw" > "$OUT/$t.dle"
    if [ "$(wc -l < "$OUT/$t.dbe")" -ne 3 ] || ! cmp -s "$OUT/$t.dbe" "$OUT/$t.dle"; then
        echo "FAIL $t (mac.fpu=double): the builds differ (see $OUT/$t.dbe.raw, $OUT/$t.dle.raw)"; fail=1
    else
        echo "ok   $t (mac.fpu=double, be = le)"
    fi
done

for src in "$HERE"/sv_*.s; do
    t=$(basename "$src" .s)
    m68k-linux-gnu-as -m68040 -o "$OUT/$t.o" "$src" || { fail=1; continue; }
    m68k-linux-gnu-ld --no-warn-rwx-segments -T "$HERE/run.ld" -e body -o "$OUT/$t.flat.elf" "$OUT/$t.o"
    m68k-linux-gnu-objcopy -O binary -j .text "$OUT/$t.flat.elf" "$OUT/$t.bin"
    timeout 60 qemu-aarch64_be "$BUILD/be/emu68-hosted" host.run=10000 "$OUT/$t.bin" 10000 > "$OUT/$t.be.raw" 2> "$OUT/$t.be.log"
    timeout 60 qemu-aarch64 "$BUILD/le/emu68-hosted" host.run=10000 "$OUT/$t.bin" 10000 > "$OUT/$t.le.raw" 2> "$OUT/$t.le.log"
    for v in be le; do norm "$OUT/$t.$v.raw" > "$OUT/$t.$v"; done
    if [ "$(wc -l < "$OUT/$t.be")" -ne 3 ] || [ "$(wc -l < "$OUT/$t.le")" -ne 3 ]; then
        echo "FAIL $t: no registers (see $OUT/$t.be.raw, $OUT/$t.le.raw and the .log files)"; fail=1
    elif ! cmp -s "$OUT/$t.be" "$OUT/$t.le"; then
        echo "FAIL $t: the builds differ:"; diff "$OUT/$t.be" "$OUT/$t.le" | sed 's/^/    /'; fail=1
    elif ! grep -q '^D0=00000000 ' "$OUT/$t.be"; then
        echo "FAIL $t: its own checks failed: $(head -1 "$OUT/$t.be" | cut -d' ' -f1-2)"; fail=1
    else
        echo "ok   $t (be = le, its own checks pass)"
    fi
done

[ $fail -eq 0 ] && echo "ALL OK"
exit $fail
