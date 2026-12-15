#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# a68fpga.py - the reference model of Aurora68's colour for an FPGA Lisa: what a68_bus.sv and a68_plane.sv do,
# written as Python so that it can be run and tested on a PC (fpgatest.py). The two Verilog modules follow this
# file state for state; when one changes, the other does.
#
# Backstory (15 December 2026). The owner asked: "See if you can create a patch for Lisa FPGA for colour". LisaFPGA
# (github.com/alexthecat123/LisaFPGA) is a Lisa 2 in an Artix-7: the CPU board, the I/O board and a memory board
# written in SystemVerilog from the schematics, with ijor's fx68k as the 68000, and an HDMI output that takes the
# Lisa's video signal into a frame buffer of its own and shows it at 1080p. On Aurora68 a Lisa program asks for
# colour with one instruction, $71A6, which no 68000 has: the emulated 68000 hands it to the board (lisa_board.h,
# LISA_CALL_OPCODE), and the probe EXG D0,D0 with 'A68?' in D0 leaves 'A68!' (LISA_PROBE_*). The colour plane
# keeps a pair of colours for each pixel (docs/28-lisa.md, sections 58, 60, 62). The FPGA's 68000 is fx68k, which is
# not ours to change (and a change to it would be a change to a CPU that is meant to be exact), so everything here
# happens on the bus, beside it:
#
# - The probe. The tools ask with MOVE.L #'A68?',D0 then EXG D0,D0. When the program fetches $203C, $4136 and
#   $383F at three addresses in a row, the CPU is given $3821 for the third: D0 is loaded with 'A68!' at once, and
#   EXG D0,D0 does what it always does. (A program that loads 'A68?' into D0 for its own reasons sees 'A68!', as on
#   the Pi a program that exchanges D0 with itself while it holds those letters does.)
#
# - The call. A real 68000 takes the illegal-instruction exception for $71A6: it pushes the PC of the $71A6 and
#   the SR on the supervisor stack, reads vector 4 at $000010 and fetches the handler there. Only then, when the PC
#   it pushed is the address the word $71A6 was fetched from, does this logic step in: the CPU's fetches from the
#   handler's address are answered with nine words of its own (CALL_CODE below), which push D1 and D0, pop D0
#   (that read is answered with the register's value), drop D1, add 2 to the PC in the frame and return with RTE.
#   Nothing is changed before the exception is taken, so a $71A6 that is an extension word (an immediate, a
#   displacement) is never touched; the real handler's code in memory is only read, never run; the call keeps the
#   condition codes, since RTE puts the SR back. The registers are those of lisa_board.h at level 10, as far as
#   they mean something here: 0 the level, 6 the host (LISA_HOST_FPGA), 25 to 28 the colour, 32 on the name.
#
# - Interrupts. The colour plane does not take the pair for writes made at interrupt time (the pointer moved by the
#   mouse, which Lisa OS draws from its interrupt), and the call does not look at data while one is served. An
#   interrupt starts with the CPU's interrupt acknowledge (FC 7); the logic notes where the CPU puts its frame and
#   ends it when, after an RTE was fetched from memory, the frame's three words are read back with no other
#   supervisor data between them, or after 2 ms of the Lisa's time (the Pi's colour_in_int and colour_int_sp,
#   lisa_board.c, do the same). A handler that reads the saved SR alone does not end it.
#
# - The plane. The Pi compares the screen with a copy at each retrace; an FPGA sees every write, so it stamps the
#   pair on the pixels a write changes as it happens, which is exact. Each pixel keeps one colour (8 bits) and the
#   bit it had when it was stamped: shown, a pixel whose bit is still that bit has that colour, any other is black
#   or white as it is. So a pixel the pointer covers and uncovers comes back in its colour, as the Pi's pointer rule
#   has it, without the rule. Under a pair other than the default the changed pixels take (bit ? fg : bg). Under
#   the default pair, the changed pixels and the black pixels of the bytes written become plain (a window drawn
#   over coloured pixels does not keep their colour where its own black falls on theirs). A pair other than the
#   default lapses after 2 seconds of the Lisa's time (120 retraces), as LISA_COLOUR_LEASE.
#
# Nothing of LisaFPGA's is in this file or in the two modules; how they are wired into it is described in
# tools/lisa/fpga/README.md.

PROBE = (0x203C, 0x4136, 0x383F)
PROBE_ANSWER = 0x3821
CALL_OPCODE = 0x71A6
ILLEGAL_VECTOR = 0x000010
RTE = 0x4E73
CALL_CODE = (
    0x2F01,     # MOVE.L D1,-(SP)
    0x2F00,     # MOVE.L D0,-(SP)
    0x201F,     # MOVE.L (SP)+,D0     the two reads answered with the register
    0x588F,     # ADDQ.L #4,SP        D1 dropped
    0x54AF,     # ADDQ.L #2,2(SP)     past the $71A6
    0x0002,
    0x4E73,     # RTE
    0x4E71,     # NOP, only fetched
    0x4E71,
)
CALL_RTE_INDEX = 6

LEVEL = 10
HOST_FPGA = 3
NAME = b"LisaFPGA"
VERSION = b"Aurora68 colour 1"
REG_LEVEL, REG_HOST = 0, 6
REG_COLOUR, REG_COLOURS, REG_PALETTE, REG_HIDDEN = 25, 26, 27, 28
REG_NAME, REG_VERSION = 32, 64
WRITE = 0x8000

PLAIN = 0x0001          # LISA_COLOUR_WIDE(black, white)
LEASE_FRAMES = 120
INT_LIMIT = 40750       # 2 ms of DOTCK at the Lisa's 20.375 MHz
CALL_LIMIT = 10_187_520  # half a second: a call that never came back is forgotten

FIRST16 = (0xffffff, 0x000000, 0xfcf305, 0xf20884, 0xdd0806, 0x02abea, 0x1fb714, 0x0000d4,
           0xff6403, 0x4600a5, 0x006411, 0x562c05, 0x90713a, 0xc0c0c0, 0x808080, 0x404040)


def default_palette():
    p = list(FIRST16)
    for i in range(216):
        p.append((i // 36) * 0x330000 + (i // 6 % 6) * 0x3300 + (i % 6) * 0x33)
    for i in range(24):
        p.append((8 + 10 * i) * 0x010101)
    return p


def text_word(text, word):
    hi = text[word * 2] if word * 2 < len(text) else 0
    lo = text[word * 2 + 1] if word * 2 + 1 < len(text) else 0
    return hi << 8 | lo


class Bus:
    """a68_bus.sv: the probe, the call, the registers, the interrupt and the pair."""

    def __init__(self):
        self.reset()

    def reset(self):
        # the probe: how many of PROBE were fetched in a row, and where the next is
        self.probe_n = 0
        self.probe_next = 0
        # the call: idle, seen (an exception frame for B is awaited), vector (V being read), code (V's code served)
        self.state = "idle"
        self.b = None
        self.frame_hi = None    # address of the last supervisor write of B's high word
        self.frame_lo = None
        self.s0 = 0             # where the exception's SR is
        self.v = 0
        self.served_rte = False
        self.d0 = 0
        self.d1 = 0
        self.answered = False
        self.answer = 0
        self.call_age = 0
        # the interrupt
        self.in_int = False
        self.int_frame = None   # the lowest address of the frame's writes
        self.int_writes = 0
        self.int_age = 0
        self.rte_seen = False
        self.rte_reads = 0      # which of the frame's three words were read since: bits 0, 1, 2
        # the pair and the palette, for the plane
        self.pair = PLAIN
        self.hidden = False
        self.lease = 0
        self.plane_on = False
        self.palette = default_palette()
        self.calls = 0

    # ---- time ----
    def tick(self, n=1):
        if self.in_int:
            self.int_age += n
            if self.int_age > INT_LIMIT:
                self.in_int = False         # it went on to another process
        if self.state != "idle":
            self.call_age += n
            if self.call_age > CALL_LIMIT:
                self.state = "idle"

    def retrace(self):
        if self.pair != PLAIN:
            self.lease -= 1
            if self.lease <= 0:
                self.pair = PLAIN
                self.hidden = False

    # ---- the registers ----
    def read_register(self, r):
        if r == REG_LEVEL:
            return LEVEL
        if r == REG_HOST:
            return HOST_FPGA
        if r in (REG_COLOUR, REG_HIDDEN):
            return 1
        if r == REG_COLOURS:
            return 256
        if REG_NAME <= r < REG_NAME + 32:
            return text_word(NAME, r - REG_NAME)
        if REG_VERSION <= r < REG_VERSION + 32:
            return text_word(VERSION, r - REG_VERSION)
        return 0

    def set_pair(self, pair):
        if pair != PLAIN:
            self.plane_on = True
            self.lease = LEASE_FRAMES
        else:
            self.hidden = False
        self.pair = pair
        self.in_int = False     # an interrupt that did not come back to where it was taken ends here
        return 1

    def call(self, d0, d1):
        self.calls += 1
        r = d0 & 0x7FFF
        v = d1 & 0xFFFF
        if not d0 & WRITE:
            return self.read_register(r)
        if r == REG_COLOUR:
            return 0 if v > 0xFF else self.set_pair((v & 15) | (v >> 4) << 8)
        if r == REG_COLOURS:
            return self.set_pair(v)
        if r == REG_PALETTE:
            i = d1 >> 24 & 0xFF
            if i < 8:
                return 0
            self.palette[i] = d1 & 0xFFFFFF
            return 1
        if r == REG_HIDDEN:
            if v > 1:
                return 0
            if v == 0:
                self.hidden = False
                return 1
            if self.pair == PLAIN:
                return 0
            self.hidden = True
            return 1
        return self.read_register(r)

    # ---- one bus cycle ----
    def cycle(self, fc, addr, read, data):
        """fc 0-7, addr the byte address (even), read or write, data the memory's word (read) or the CPU's
        (write). Returns the word the CPU is given on a read, or None."""
        prog = fc in (2, 6)
        sdata = fc == 5
        seen = data
        if fc == 7:
            if not self.in_int:
                self.in_int = True
                self.int_frame = None
                self.int_writes = 0
                self.int_age = 0
                self.rte_seen = False
                self.rte_reads = 0
            return data if read else None

        if prog and read:
            seen = self._fetch(fc, addr, data)
            if self.in_int and seen == data and data == RTE and fc == 6:
                self.rte_seen = True
                self.rte_reads = 0
            return seen

        if sdata and self.in_int and self.rte_seen and self.int_frame is not None:
            i = (addr - self.int_frame) // 2
            if read and 0 <= i < 3 and addr >= self.int_frame:
                self.rte_reads |= 1 << i
                if self.rte_reads == 7:
                    self.in_int = False     # the RTE read its frame back
                    self.rte_seen = False
                return data
            self.rte_reads = 0

        if not read and sdata and self.in_int and self.int_writes < 3:
            self.int_writes += 1
            self.int_frame = addr if self.int_frame is None else min(self.int_frame, addr)

        # the call, on data
        if self.state == "seen" and not read and sdata and not self.in_int:
            if data == self.b >> 16:
                self.frame_hi = addr
            if data == self.b & 0xFFFF:
                self.frame_lo = addr
        elif self.state == "seen" and read and sdata and addr == ILLEGAL_VECTOR and not self.in_int:
            if self.frame_hi is not None and self.frame_lo == self.frame_hi + 2:
                self.s0 = self.frame_hi - 2
                self.v = data << 16
                self.state = "vector"
            else:
                self.state = "idle"
        elif self.state == "vector" and read and sdata and addr == ILLEGAL_VECTOR + 2:
            self.v |= data
            self.state = "code"
            self.served_rte = False
            self.answered = False
            self.call_age = 0
        elif self.state == "code" and not self.in_int and fc in (1, 5):
            if not read and addr == self.s0 - 4:
                self.d1 = (self.d1 & 0xFFFF) | data << 16
            elif not read and addr == self.s0 - 2:
                self.d1 = (self.d1 & 0xFFFF0000) | data
            elif not read and addr == self.s0 - 8:
                self.d0 = (self.d0 & 0xFFFF) | data << 16
            elif not read and addr == self.s0 - 6:
                self.d0 = (self.d0 & 0xFFFF0000) | data
            elif read and addr == self.s0 - 8:
                if not self.answered:
                    self.answer = self.call(self.d0, self.d1) & 0xFFFFFFFF
                    self.answered = True
                return self.answer >> 16
            elif read and addr == self.s0 - 6 and self.answered:
                return self.answer & 0xFFFF
        return seen if read else None

    def _fetch(self, fc, addr, data):
        # the call's code, while it is served
        if self.state == "code" and not self.in_int:
            i = (addr - self.v) // 2
            if 0 <= i < len(CALL_CODE) and addr >= self.v:
                if i == CALL_RTE_INDEX:
                    self.served_rte = True
                return CALL_CODE[i]
            if self.served_rte:
                self.state = "idle"
        # the opcode: noted, never changed
        if data == CALL_OPCODE and self.state in ("idle", "seen"):
            self.state = "seen"
            self.b = addr
            self.frame_hi = self.frame_lo = None
            self.call_age = 0
        # the probe
        if self.probe_n > 0 and addr != self.probe_next:
            self.probe_n = 0
        if data == PROBE[self.probe_n]:
            self.probe_n += 1
            self.probe_next = addr + 2
            if self.probe_n == 3:
                self.probe_n = 0
                return PROBE_ANSWER
        else:
            self.probe_n = 1 if data == PROBE[0] else 0
            self.probe_next = addr + 2
        return data


WORDS = 720 // 16 * 364         # the screen's words, 45 a row (ROM H's 720 by 364)


class Plane:
    """a68_plane.sv: the shadow of the screen, the plane (a colour and a bit for each pixel) and what is shown."""

    def __init__(self):
        self.shadow = [0] * 16384
        self.colour = [0] * (16384 * 16)
        self.bit = [0] * (16384 * 16)
        self.page = 0

    def clear(self):
        self.colour = [0] * (16384 * 16)
        self.bit = [0] * (16384 * 16)

    def set_page(self, page, bus):
        if page != self.page:
            self.page = page
            self.clear()
            bus.plane_on = False

    def write(self, bus, addr, data, lanes):
        """a write to memory at byte address addr, lanes 2 the high byte, 1 the low (as UDS and LDS)."""
        if addr >> 15 != self.page:
            return
        o = (addr & 0x7FFF) >> 1
        mask = (0xFF00 if lanes & 2 else 0) | (0x00FF if lanes & 1 else 0)
        old = self.shadow[o]
        new = (old & ~mask) | (data & mask)
        self.shadow[o] = new
        if not bus.plane_on or bus.in_int:
            return
        changed = (old ^ new) & mask
        fg, bg = bus.pair & 0xFF, bus.pair >> 8
        for k in range(16):
            m = 0x8000 >> k
            b = 1 if new & m else 0
            p = o * 16 + k
            if bus.pair != PLAIN:
                if changed & m:
                    self.bit[p], self.colour[p] = b, fg if b else bg
            elif mask & m and (changed & m or b):
                self.bit[p], self.colour[p] = b, b

    def show(self, bus, x, y, b):
        """the pixel at x, y whose bit in memory is b: None black or white as it is, else its $RRGGBB."""
        if not bus.plane_on:
            return None
        p = (y * 45 + x // 16) * 16 + x % 16
        if self.bit[p] != b or self.colour[p] == b:
            return None
        return bus.palette[self.colour[p]]
