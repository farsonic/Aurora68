#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# fpgatest.py - tests of a68fpga.py, the model of Aurora68's colour on an FPGA Lisa (tools/lisa/fpga/README.md).
#
# Backstory (15 December 2026). The Verilog cannot be simulated here (no HDL simulator is on this computer), so the
# logic is written twice: a68fpga.py, which this runs, and the two modules that follow it. To test the probe and
# the call on the bus as a 68000 drives it, this has a small 68000 of its own: the dozen instructions the tools'
# calls and the logic's own code use, a prefetch of two words as the 68000 has (an instruction starts with the next
# word already fetched), the illegal-instruction exception and interrupts with their frames. The order of the
# cycles inside an instruction is not the 68000's to the cycle; the logic was written not to depend on it, and
# the tests try both orders where it matters.
#
# Run: python3 tools/lisa/fpga/fpgatest.py    (prints the checks that failed, then "N checks, M failed")

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import a68fpga as F    # noqa: E402

checks = 0
failed = 0


def check(cond, what):
    global checks, failed
    checks += 1
    if not cond:
        failed += 1
        print("FAILED:", what)


class Stop(Exception):
    pass


class Cpu:
    """a 68000 for the tests: D0-D7, A7 as USP or SSP, SR, the prefetch, and every cycle through the logic."""

    def __init__(self, bus, plane=None, frame_order="lo-sr-hi"):
        self.bus, self.plane = bus, plane
        self.mem = {}
        self.d = [0] * 8
        self.usp, self.ssp = 0x00F80000, 0x00001000
        self.sr = 0x0000
        self.pending = None         # an interrupt level to take before the next instruction
        self.frame_order = frame_order
        self.log = []
        self.illegal_runs = 0

    # ---- the bus ----
    def fc(self, prog):
        return (6 if prog else 5) if self.sr & 0x2000 else (2 if prog else 1)

    def fetch(self, a):
        w = self.bus.cycle(self.fc(True), a, True, self.mem.get(a, 0x4AFC))
        self.bus.tick(8)
        return w

    def rd(self, a):
        w = self.bus.cycle(self.fc(False), a, True, self.mem.get(a, 0))
        self.bus.tick(8)
        return w

    def wr(self, a, w, fc=None):
        self.bus.cycle(fc if fc is not None else self.fc(False), a, False, w & 0xFFFF)
        self.mem[a] = w & 0xFFFF
        if self.plane is not None:
            self.plane.write(self.bus, a, w & 0xFFFF, 3)
        self.bus.tick(8)

    def rdl(self, a):
        hi = self.rd(a)
        return hi << 16 | self.rd(a + 2)

    # ---- the stack ----
    @property
    def sp(self):
        return self.ssp if self.sr & 0x2000 else self.usp

    @sp.setter
    def sp(self, v):
        if self.sr & 0x2000:
            self.ssp = v & 0xFFFFFFFF
        else:
            self.usp = v & 0xFFFFFFFF

    def pushl(self, v):
        self.sp -= 4
        self.wr(self.sp + 2, v)          # the 68000 writes the low word of a -(An) long first
        self.wr(self.sp, v >> 16)

    # ---- the prefetch ----
    def jump(self, t):
        self.pc = t
        self.ird = self.fetch(t)
        self.irc = self.fetch(t + 2)
        self.fp = t + 4

    def ext(self):
        v = self.irc
        self.irc = self.fetch(self.fp)
        self.fp += 2
        return v

    def next(self):
        self.ird = self.irc
        self.irc = self.fetch(self.fp)
        self.fp += 2
        self.pc = self.fp - 4

    # ---- exceptions ----
    def exception(self, vector, pc, iack_level=None):
        sr = self.sr
        if iack_level is not None:
            self.bus.cycle(7, 0xFFFFF0 | iack_level << 1, True, 0)
            self.sr = (self.sr & ~0x0700) | iack_level << 8
        self.sr |= 0x2000
        s = self.ssp
        frame = {"lo": (s - 2, pc & 0xFFFF), "sr": (s - 6, sr), "hi": (s - 4, pc >> 16)}
        for part in self.frame_order.split("-"):
            self.wr(*frame[part], fc=5)
        self.ssp = s - 6
        v = self.rd(vector * 4) << 16
        v |= self.rd(vector * 4 + 2)
        self.jump(v)

    # ---- one instruction ----
    def step(self):
        if self.pending is not None and self.pending > (self.sr >> 8 & 7):
            level, self.pending = self.pending, None
            self.exception(24 + level, self.pc, iack_level=level)
            return
        op, pc = self.ird, self.pc
        self.log.append((pc, op))
        if op == 0x4E71:                                    # NOP
            self.next()
        elif op in (0x303C, 0x323C):                        # MOVE.W #imm,D0 / D1
            n = (op >> 9) & 7
            self.d[n] = (self.d[n] & 0xFFFF0000) | self.ext()
            self.next()
        elif op in (0x203C, 0x223C):                        # MOVE.L #imm,D0 / D1
            n = (op >> 9) & 7
            hi = self.ext()
            self.d[n] = hi << 16 | self.ext()
            self.next()
        elif op == 0xC140:                                  # EXG D0,D0
            self.next()
        elif op & 0xFFF8 == 0x2F00:                         # MOVE.L Dn,-(SP)
            self.next()
            self.pushl(self.d[op & 7])
        elif op == 0x201F:                                  # MOVE.L (SP)+,D0
            self.d[0] = self.rdl(self.sp)
            self.sp += 4
            self.next()
        elif op == 0x588F:                                  # ADDQ.L #4,SP
            self.sp += 4
            self.next()
        elif op == 0x54AF:                                  # ADDQ.L #2,d16(SP)
            a = self.sp + self.ext()
            v = (self.rdl(a) + 2) & 0xFFFFFFFF
            self.next()
            self.wr(a + 2, v)
            self.wr(a, v >> 16)
        elif op == 0x4A42:                                  # TST.W D2
            self.z = (self.d[2] & 0xFFFF) == 0
            self.next()
        elif op & 0xFF00 == 0x6700 and op & 0xFF:           # BEQ.S
            if self.z:
                d = op & 0xFF
                self.jump(pc + 2 + (d - 256 if d & 0x80 else d))
            else:
                self.next()
        elif op & 0xFF00 == 0x6000 and op & 0xFF:           # BRA.S
            d = op & 0xFF
            self.jump(pc + 2 + (d - 256 if d & 0x80 else d))
        elif op == 0x3080:                                  # MOVE.W D0,(A0), A0 = $8000 here: a screen write
            self.next()
            self.wr(0x8000, self.d[0])
        elif op == 0x4E73:                                  # RTE
            sr = self.rd(self.ssp)
            hi = self.rd(self.ssp + 2)
            lo = self.rd(self.ssp + 4)
            self.ssp += 6
            self.sr = sr
            self.jump(hi << 16 | lo)
        elif op == 0x4E72:                                  # STOP: the end of a test
            raise Stop()
        elif op == 0x4AFC:                                  # ILLEGAL: the real handler's code ran
            self.illegal_runs += 1
            raise Stop()
        else:                                               # $71A6 and anything else: illegal instruction
            self.exception(4, pc)

    def run(self, start, limit=400, interrupt_at=None, level=1):
        self.jump(start)
        n = 0
        try:
            while n < limit:
                if interrupt_at is not None and n == interrupt_at:
                    self.pending = level
                self.step()
                n += 1
        except Stop:
            return True
        return False

    def load(self, addr, words):
        for i, w in enumerate(words):
            self.mem[addr + 2 * i] = w


HANDLER = 0x00002000        # the real illegal-instruction handler: ILLEGAL words, so running it ends the test
INTHANDLER = 0x00003000     # an interrupt handler: D0 saved, a screen write, D0 back (a read the call must not
                            # answer, at the place its own pop reads), RTE
CODE = 0x00010000


def machine(order="lo-sr-hi", plane=False):
    bus = F.Bus()
    p = F.Plane() if plane else None
    if p is not None:
        p.page = 0x8000 >> 15
    c = Cpu(bus, p, order)
    c.load(4 * 4, [HANDLER >> 16, HANDLER & 0xFFFF])
    c.load((24 + 1) * 4, [INTHANDLER >> 16, INTHANDLER & 0xFFFF])
    c.load(HANDLER, [0x4AFC] * 16)
    c.load(INTHANDLER, [0x2F00, 0x303C, 0x5555, 0x3080, 0x201F, 0x4E73])
    return c, bus, p


def call_code(reg, value=None, write=False):
    w = [0x303C, (reg | (0x8000 if write else 0)) & 0xFFFF]
    if value is not None:
        w += [0x223C, value >> 16 & 0xFFFF, value & 0xFFFF]
    return w + [0x71A6, 0x4E72]


def test_probe():
    for order in ("lo-sr-hi", "hi-lo-sr"):
        c, bus, _ = machine(order)
        c.load(CODE, [0x203C, 0x4136, 0x383F, 0xC140, 0x4E72])
        check(c.run(CODE) and c.d[0] == 0x41363821, "the probe answers 'A68!'")
    c, bus, _ = machine()
    c.load(CODE, [0x203C, 0x4136, 0x3840, 0xC140, 0x4E72])
    c.run(CODE)
    check(c.d[0] == 0x41363840, "other letters are left alone")
    c, bus, _ = machine()
    c.load(CODE, [0x203C, 0x1234, 0x383F, 0x4E72])
    c.run(CODE)
    check(c.d[0] == 0x1234383F, "only after $203C $4136")


def test_call_registers():
    for order in ("lo-sr-hi", "hi-lo-sr", "sr-hi-lo"):
        c, bus, _ = machine(order)
        c.load(CODE, call_code(0))
        ok = c.run(CODE)
        check(ok and c.illegal_runs == 0, "the call returns (%s)" % order)
        check(c.d[0] == F.LEVEL, "register 0 is the level (%s): %x" % (order, c.d[0]))
        check(c.sp == 0x00F80000 and c.ssp == 0x1000 and not c.sr & 0x2000, "the stacks and mode are as before")
        check(bus.state == "idle", "the logic is idle after the call")
    for reg, want in ((6, F.HOST_FPGA), (25, 1), (26, 256), (28, 1), (32, 0x4C69), (33, 0x7361), (36, 0), (5, 0)):
        c, bus, _ = machine()
        c.load(CODE, call_code(reg))
        c.run(CODE)
        check(c.d[0] == want, "register %d reads %x: %x" % (reg, want, c.d[0]))
    c, bus, _ = machine()
    c.load(CODE, [0x303C, 0x0000, 0x71A6, 0x303C, 0x0006, 0x71A6, 0x4E72])
    c.run(CODE)
    check(c.d[0] == F.HOST_FPGA and bus.calls == 2, "two calls in a row")


def test_call_colour():
    c, bus, _ = machine()
    c.load(CODE, call_code(25, 0x0024, True))
    c.run(CODE)
    check(c.d[0] == 1 and bus.pair == (4 | 2 << 8) and bus.plane_on, "register 25 sets red on yellow")
    check(c.d[1] == 0x0024, "D1 is kept")
    c, bus, _ = machine()
    c.load(CODE, call_code(25, 0x0124, True))
    c.run(CODE)
    check(c.d[0] == 0 and bus.pair == F.PLAIN, "register 25 refuses a code past 15")
    c, bus, _ = machine()
    c.load(CODE, call_code(26, 0x10C8, True))
    c.run(CODE)
    check(c.d[0] == 1 and bus.pair == 0x10C8, "register 26 sets a wide pair")
    c, bus, _ = machine()
    c.load(CODE, call_code(27, 0x40123456, True))
    c.run(CODE)
    check(c.d[0] == 1 and bus.palette[0x40] == 0x123456, "register 27 sets a colour")
    c, bus, _ = machine()
    c.load(CODE, call_code(27, 0x05123456, True))
    c.run(CODE)
    check(c.d[0] == 0 and bus.palette[5] == F.FIRST16[5], "LisaGraf's eight stay")
    c, bus, _ = machine()
    c.load(CODE, call_code(28, 1, True))
    c.run(CODE)
    check(c.d[0] == 0, "register 28 refuses under the default pair")
    c, bus, _ = machine()
    c.load(CODE, call_code(26, 0x0007, True)[:-1] + call_code(28, 1, True))
    c.run(CODE)
    check(c.d[0] == 1 and bus.hidden, "register 28 under blue")
    for _ in range(F.LEASE_FRAMES):
        bus.retrace()
    check(bus.pair == F.PLAIN and not bus.hidden, "the pair lapses after 120 retraces")


def test_call_not_taken():
    # $71A6 as an extension word: MOVE.W #$71A6,D0 is never changed
    c, bus, _ = machine()
    c.load(CODE, [0x303C, 0x71A6, 0x4E72])
    c.run(CODE)
    check(c.d[0] & 0xFFFF == 0x71A6 and bus.calls == 0, "an immediate $71A6 is left alone")
    check(bus.state == "seen", "it is only noted")
    # branched over: the word is fetched but never run
    c, bus, _ = machine()
    c.load(CODE, [0x4A42, 0x6702, 0x71A6, 0x4E72])
    c.d[2] = 0
    c.run(CODE)
    check(c.illegal_runs == 0 and bus.calls == 0, "a $71A6 branched over is not called")
    c.d[2] = 1
    c.run(CODE)
    check(c.illegal_runs == 0 and bus.calls == 1, "and called when it is not branched over")
    # another illegal instruction goes to the real handler
    c, bus, _ = machine()
    c.load(CODE, [0x303C, 0x71A6, 0x4E7B, 0x4E72])
    c.run(CODE)
    check(c.illegal_runs == 1 and bus.calls == 0, "another illegal instruction reaches the real handler")


def test_call_interrupted():
    for at in range(3, 12):
        c, bus, plane = machine(plane=True)
        c.load(CODE, call_code(26, 0x0004, True))
        ok = c.run(CODE, interrupt_at=at)
        check(ok and c.illegal_runs == 0, "an interrupt at step %d: the call returns" % at)
        check(c.d[0] == 1 and bus.pair == 0x0004, "an interrupt at step %d: the call is made: %x" % (at, c.d[0]))
        check(not bus.in_int, "an interrupt at step %d: it ended" % at)
        check(c.ssp == 0x1000 and c.usp == 0x00F80000, "an interrupt at step %d: the stacks" % at)


def test_interrupt_tracking():
    c, bus, plane = machine(plane=True)
    c.load(CODE, [0x4E71] * 6 + [0x4E72])
    c.run(CODE, interrupt_at=2)
    check(not bus.in_int, "an interrupt ends at its RTE")
    bus.in_int = True
    bus.int_age = 0
    bus.tick(F.INT_LIMIT + 1)
    check(not bus.in_int, "or after 2 ms")


def test_plane():
    c, bus, plane = machine(plane=True)
    # blue on white, write $F0F0 to the first word of the screen
    c.load(CODE, call_code(26, 0x0007, True)[:-1] + [0x303C, 0xF0F0, 0x3080, 0x4E72])
    c.run(CODE)
    show = [plane.show(bus, x, 0, 1 if 0xF0F0 & 0x8000 >> x else 0) for x in range(16)]
    check(show[0] == F.FIRST16[7] and show[4] is None, "black pixels blue, white ones white: %r" % show[:8])
    check(plane.show(bus, 0, 0, 0) is None, "a pixel whose bit changed since is plain")
    # under the default pair, $FF00: the black pixels and the changed ones plain
    bus.set_pair(F.PLAIN)
    plane.write(bus, 0x8000, 0xFF00, 3)
    check(all(plane.show(bus, x, 0, 1 if x < 8 else 0) is None for x in range(16)),
          "the default pair makes the black and the changed plain")
    # interrupt writes are not stamped
    bus.set_pair(0x0004)
    bus.in_int = True
    plane.write(bus, 0x8002, 0xFFFF, 3)
    check(plane.show(bus, 16, 0, 1) is None, "an interrupt's write is not stamped")
    bus.in_int = False
    plane.write(bus, 0x8002, 0x0000, 3)
    plane.write(bus, 0x8002, 0xFFFF, 3)
    check(plane.show(bus, 16, 0, 1) == F.FIRST16[4], "a program's is")
    # the pointer: covered and uncovered at interrupt time, the colour comes back
    bus.in_int = True
    plane.write(bus, 0x8002, 0x0FFF, 3)
    check(plane.show(bus, 16, 0, 0) is None and plane.show(bus, 20, 0, 1) == F.FIRST16[4], "under the pointer")
    plane.write(bus, 0x8002, 0xFFFF, 3)
    check(plane.show(bus, 16, 0, 1) == F.FIRST16[4], "and back")
    bus.in_int = False
    # byte writes stamp only their byte
    plane.write(bus, 0x8004, 0x0000, 3)
    bus.set_pair(0x0006)
    plane.write(bus, 0x8004, 0xFFFF, 1)
    check(plane.show(bus, 32 + 15, 0, 1) == F.FIRST16[6] and plane.show(bus, 32, 0, 0) is None, "a byte write")
    # a pair of one colour twice shows it on the white pixels it changed
    bus.set_pair(0x0505)
    plane.write(bus, 0x8006, 0xFFFF, 3)
    plane.write(bus, 0x8006, 0x0000, 3)
    check(plane.show(bus, 48, 0, 0) == F.FIRST16[5], "a pair of one colour")
    # a new screen page starts again
    plane.set_page(0x10, bus)
    check(not bus.plane_on and plane.show(bus, 0, 0, 1) is None, "a new page is plain")
    # the second row
    plane.page = 0x8000 >> 15
    bus.set_pair(0x0002)
    plane.write(bus, 0x8000 + 90, 0x8000, 3)
    check(plane.show(bus, 0, 1, 1) == F.FIRST16[2], "row 1 starts at word 45")


def test_sr_read_alone():
    bus = F.Bus()
    bus.cycle(7, 0xFFFFF2, True, 0)
    for a in (0xFFA, 0xFFC, 0xFFE):
        bus.cycle(5, a, False, 0)
    bus.cycle(6, 0x3000, True, F.RTE)
    bus.cycle(5, 0xFFA, True, 0x2000)
    bus.cycle(5, 0x0F00, True, 0)
    check(bus.in_int, "a read of the saved SR alone does not end the interrupt")
    for a in (0xFFC, 0xFFA, 0xFFE):
        bus.cycle(5, a, True, 0)
    check(not bus.in_int, "the frame's three words, in any order, do")


def test_verilog_tables():
    import re
    here = os.path.dirname(os.path.abspath(__file__))
    bus = open(os.path.join(here, "a68_bus.sv")).read()
    words = [int(w, 16) for w in re.findall(r"call_code = 16'h([0-9A-Fa-f]{4});", bus)]
    check(tuple(words[:7]) == F.CALL_CODE[:7] and words[7] == 0x4E71, "a68_bus.sv's code is the model's")
    check("LEVEL = %d;" % F.LEVEL in bus and "HOST_FPGA = %d;" % F.HOST_FPGA in bus, "a68_bus.sv's level and host")
    check('"%s"' % F.NAME.decode() in bus and '"%s"' % F.VERSION.decode() in bus, "a68_bus.sv's name and version")
    check("LEASE_FRAMES = %d;" % F.LEASE_FRAMES in bus and "INT_LIMIT = %d;" % F.INT_LIMIT in bus, "its times")
    plane = open(os.path.join(here, "a68_plane.sv")).read()
    first = [int(c, 16) for c in re.findall(r"default_colour = 24'h([0-9a-f]{6});", plane)]
    check(tuple(first) == F.FIRST16, "a68_plane.sv's first sixteen colours are the model's")


def test_palette_default():
    p = F.default_palette()
    check(len(p) == 256 and p[16] == 0 and p[231] == 0xFFFFFF and p[232] == 0x080808 and p[255] == 0xEEEEEE,
          "the default palette, as lisa_board.c's")


def main():
    for t in (test_probe, test_call_registers, test_call_colour, test_call_not_taken, test_call_interrupted,
              test_interrupt_tracking, test_sr_read_alone, test_plane, test_palette_default, test_verilog_tables):
        t()
    print("%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
