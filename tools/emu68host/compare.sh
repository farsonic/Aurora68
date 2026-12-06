#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# compare.sh BUILD [FILE LOAD [RANGE]]...
#
# Phase 1a of the native build (docs/native/01-plan.md): the same translator built for a big-endian host (the Pi's
# byte order) and a little-endian one (a Mac's) must translate every 68k block to the same AArch64 code. Runs both
# builds under qemu-aarch64_be / qemu-aarch64 over each test program in BUILD/tests, then over each FILE given
# (loaded at hex address LOAD; RANGE is START-END/STEP in hex, the whole file by default), once with the exact FPU
# and once with mac.fpu=double, and compares the hashes the two print (host.words=1 for the test programs, so a
# difference shows the instructions). The little-endian build runs with host.swap=0: from step 1b it swaps bytes on
# every access to 68k memory, and without the swaps its code must equal the big-endian build's. Apple ROMs are inputs that are never committed: pass them by path.

set -u
BUILD=${1:?usage: compare.sh BUILD [FILE LOAD [RANGE]]...}
shift
BE=$BUILD/be/emu68-hosted
LE=$BUILD/le/emu68-hosted
OUT=$BUILD/compare
mkdir -p "$OUT"
fail=0

# one comparison: NAME FILE LOAD RANGE [options]
run() {
    name=$1 file=$2 load=$3 range=$4
    shift 4
    qemu-aarch64_be "$BE" "$file" "$load" "$range" "$@" > "$OUT/$name.be" 2> "$OUT/$name.be.log"
    rb=$?
    qemu-aarch64 "$LE" "$file" "$load" "$range" host.swap=0 "$@" > "$OUT/$name.le" 2> "$OUT/$name.le.log"
    rl=$?
    nb=$(wc -l < "$OUT/$name.be")
    if [ $rb -ne 0 ] || [ $rl -ne 0 ]; then
        echo "FAIL $name: exit $rb (big-endian), $rl (little-endian); see $OUT/$name.*.log"
        fail=1
    elif [ "$nb" -eq 0 ]; then
        echo "FAIL $name: no blocks translated"
        fail=1
    elif cmp -s "$OUT/$name.be" "$OUT/$name.le"; then
        echo "ok   $name: $nb lines the same"
    else
        echo "FAIL $name: $(diff "$OUT/$name.be" "$OUT/$name.le" | grep -c '^<') of $nb lines differ (diff $OUT/$name.be $OUT/$name.le)"
        fail=1
    fi
}

# the whole of FILE from LOAD, every even address
whole() {
    size=$(wc -c < "$1")
    printf '%x-%x/2' $((0x$2)) $((0x$2 + size))
}

for bin in "$BUILD"/tests/*.bin; do
    [ -e "$bin" ] || continue
    t=$(basename "$bin" .bin)
    run "$t" "$bin" 10000 "$(whole "$bin" 10000)" host.words=1
    run "$t-double" "$bin" 10000 "$(whole "$bin" 10000)" host.words=1 mac.fpu=double
done

while [ $# -ge 2 ]; do
    file=$1 load=$2
    shift 2
    range=
    if [ $# -gt 0 ] && printf '%s' "$1" | grep -Eqx '[0-9A-Fa-f]+-[0-9A-Fa-f]+/[0-9A-Fa-f]+'; then
        range=$1
        shift
    fi
    [ -n "$range" ] || range=$(whole "$file" "$load")
    t=$(basename "$file" | tr -c 'A-Za-z0-9.\n' '_')
    run "$t" "$file" "$load" "$range"
    run "$t-double" "$file" "$load" "$range" mac.fpu=double
done

[ $fail -eq 0 ] && echo "ALL OK"
exit $fail
