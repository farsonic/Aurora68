#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""tracecmp.py BUILD TEST [le|be] [-REG...]

When a run test (run.sh) disagrees with qemu-m68k, find the first instruction after which the registers differ.
Runs the test's Linux program on qemu-m68k's 68040 one instruction per block with its CPU log, and the hosted build
with host.depth=1 host.trace=1 (one 68k instruction per block, the registers at each block's start), and walks both
from the body's first instruction (0x10000) to its return. Prints the last instruction both agree on and the
registers that differ after the next one.
-D6 (for example) leaves a register out: one the test loads a raw value into and masks before it folds it. The hosted trace has no SR, but run_ops.s folds the CCR into d7."""

import os
import re
import subprocess
import sys
import tempfile

BODY = 0x10000


def qemu_states(elf):
    with tempfile.TemporaryDirectory() as tmp:
        log = os.path.join(tmp, "cpu.log")
        subprocess.run(["qemu-m68k", "-one-insn-per-tb", "-cpu", "m68040", "-d", "cpu,nochain", "-D", log, elf],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
        text = open(log).read()
    states = []
    # each state is the eight lines of D and A registers, then "PC = ..." (the registers at that instruction)
    for block in re.split(r"^(?=D0 = )", text, flags=re.M)[1:]:
        m = re.search(r"^PC = ([0-9a-f]{8})", block, re.M)
        regs = dict(re.findall(r"\b([DA][0-7]) = ([0-9a-f]{8})", block))
        if m and len(regs) == 16:
            pc = int(m.group(1), 16)
            states.append((pc, [int(regs["D%d" % i], 16) for i in range(8)] +
                       [int(regs["A%d" % i], 16) for i in range(8)]))
    # from the body's entry to the instruction after its return (the wrapper's next one)
    start = next(i for i, s in enumerate(states) if s[0] == BODY)
    end = next((i for i in range(start, len(states)) if states[i][0] < BODY or states[i][0] >= 0x70000
                or (states[i][1][15] == 0x80000 and i > start)), len(states))
    return states[start:end + 1]


def hosted_states(build, order, binary, limit):
    runner = "qemu-aarch64" if order == "le" else "qemu-aarch64_be"
    out = subprocess.run([runner, os.path.join(build, order, "emu68-hosted"), "host.run=10000", "host.trace=1",
                          "host.depth=1", "host.blocks=%d" % limit, binary, "10000"],
                         capture_output=True, text=True, timeout=600)
    states = []
    for line in (out.stdout + out.stderr).splitlines():
        f = line.split()
        if len(f) == 20 and f[0] == "[RUN]":
            states.append((int(f[1], 16), [int(x, 16) for x in f[3:11] + f[12:20]]))
    return states


def name(i):
    return ("D%d" % i) if i < 8 else ("A%d" % (i - 8))


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    build, test = sys.argv[1], sys.argv[2]
    rest = sys.argv[3:]
    ignore = {name(i) for i in range(16)} & {a[1:].upper() for a in rest if a.startswith("-")}
    words = [a for a in rest if not a.startswith("-")]
    order = words[0] if words else "le"
    keep = [i for i in range(16) if name(i) not in ignore]
    run = os.path.join(build, "run")
    ref = qemu_states(os.path.join(run, test + ".linux.elf"))
    got = hosted_states(build, order, os.path.join(run, test + ".bin"), len(ref) + 10)
    # the translator joins some pairs even at depth 1 (move then ext, for one): when the hosted build is ahead,
    # skip qemu's states up to its PC and compare there
    k = 0
    last = None
    compared = 0
    for g in got:
        start = k
        while k < len(ref) and ref[k][0] != g[0] and k - start < 4:
            k += 1
        if k >= len(ref) or ref[k][0] != g[0]:
            print("after %s: next PC: qemu %08x, hosted %08x" % ("%08x" % last if last is not None else "entry",
                                                               ref[start][0] if start < len(ref) else 0, g[0]))
            return 1
        r = ref[k]
        if any(r[1][i] != g[1][i] for i in keep):
            print("after the instruction at %s (instruction %d):" % ("%08x" % last if last is not None else "entry", k))
            for i in keep:
                if r[1][i] != g[1][i]:
                    print("  %s: qemu %08x, hosted %08x" % (name(i), r[1][i], g[1][i]))
            return 1
        last = g[0]
        compared += 1
        k += 1
        if k >= len(ref):
            break
    print("the same at %d instructions (qemu %d states, hosted %d)" % (compared, len(ref), len(got)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
