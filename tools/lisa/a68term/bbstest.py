#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# bbstest.py - a BBS of one page per feature for Aurora68 Terminal (tools/lisa/a68term) to be tried against:
# telnet's options and every answer the terminal owes are checked by machine, the rest is drawn to be looked at.
#
# Backstory (16 December 2026). The owner reached a real BBS from the Lisa and wrote "Terminal works, might need
# some serious work to be fully functional with something like a telnet BBS"; the escape sequences of libvterm
# and st (both MIT) were then written into the Terminal in Lisa Pascal ("Yea port it all"), and the owner added
# "If it helps set up a BBS locally to test against and ensure we have full protocol coverage". A real BBS
# (Synchronet, Mystic) shows what one BBS sends, not every sequence; this one sends each of them on purpose.
# What the terminal must answer (telnet's options, the terminal type and size, the cursor's place, the device
# attributes, the window's size) is checked when a session starts, and also shows whether the parser came out
# of strings (OSC, DCS), CAN and the modes in the right state, since each answer depends on the cursor being
# where it should be. The pages are for the eye: colours, attributes, code page 437, lines and blocks, editing,
# scrolling regions, tab stops, the alternate screen, UTF-8, scroll-back and the keys sent.
#
# Python's standard library only. Run it on any machine the Lisa can reach, then on the Lisa's Terminal:
# telnet NAME 2323 (or the port given). --selftest runs a session against a scripted client here.
#
#   python3 -I bbstest.py [--port 2323] [--bind 0.0.0.0] [--selftest]

import argparse
import re
import select
import socket
import socketserver
import sys
import threading
import time

IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240
BINARY, ECHO, SGA, TTYPE, NAWS = 0, 1, 3, 24, 31
ESC = '\x1b'
CSI = ESC + '['


def sgr(*a):
    return CSI + ';'.join(str(x) for x in a) + 'm'


class Session:
    """one telnet connection: bytes in, with the IAC commands taken out and kept"""

    def __init__(self, sock, log):
        self.sock = sock
        self.log = log
        self.data = bytearray()        # what the far end typed or answered, IAC commands removed
        self.opts = []                 # (command, option) received
        self.subs = []                 # subnegotiations received, as bytes
        self.raw = bytearray()
        self.results = []

    def send(self, s):
        if isinstance(s, str):
            s = s.encode('cp437', 'replace')
        self.sock.sendall(s.replace(b'\xff', b'\xff\xff'))

    def send_iac(self, *b):
        self.sock.sendall(bytes(b))

    def pump(self, wait):
        r, _, _ = select.select([self.sock], [], [], wait)
        if not r:
            return False
        got = self.sock.recv(4096)
        if not got:
            raise EOFError
        self.raw += got
        self.parse()
        return True

    def parse(self):
        b = self.raw
        i = 0
        while i < len(b):
            if b[i] != IAC:
                self.data.append(b[i])
                i += 1
                continue
            if i + 1 >= len(b):
                break
            c = b[i + 1]
            if c == IAC:
                self.data.append(IAC)
                i += 2
            elif c in (DO, DONT, WILL, WONT):
                if i + 2 >= len(b):
                    break
                self.opts.append((c, b[i + 2]))
                i += 3
            elif c == SB:
                end = b.find(bytes([IAC, SE]), i + 2)
                if end < 0:
                    break
                self.subs.append(bytes(b[i + 2:end]))
                i = end + 2
            else:
                i += 2
        del b[:i]

    def wait_for(self, test, seconds):
        end = time.time() + seconds
        while True:
            hit = test()
            if hit:
                return hit
            left = end - time.time()
            if left <= 0:
                return None
            self.pump(left)

    def answer(self, pattern, seconds=5.0):
        """the first answer matching pattern among the bytes typed, taken out of them"""
        rx = re.compile(pattern.replace(CSI, '\x1b\\[').encode('latin-1'))

        def test():
            m = rx.search(self.data)
            if m:
                hit = bytes(m.group(0))     # before the bytes go: the match reads the buffer itself
                del self.data[:m.end()]
                return hit
            return None
        return self.wait_for(test, seconds)

    def check(self, name, ok, got=''):
        self.results.append((name, ok, got))
        self.log('%-44s %s %s' % (name, 'pass' if ok else 'FAIL', got))

    def key(self):
        """one key: its first byte and whatever follows within a moment (an arrow's ESC [ A)"""
        self.wait_for(lambda: len(self.data) > 0, 3600)
        time.sleep(0.15)
        while self.pump(0.05):
            pass
        k = bytes(self.data)
        self.data.clear()
        return k


# ---------------- the checks ----------------

def check_telnet(s):
    s.send_iac(IAC, DO, TTYPE, IAC, DO, NAWS, IAC, WILL, ECHO, IAC, WILL, SGA, IAC, WILL, BINARY, IAC, DO, BINARY,
               IAC, DO, 99, IAC, WILL, 99)
    want = [((WILL, TTYPE), 'DO TTYPE answered WILL'), ((WILL, NAWS), 'DO NAWS answered WILL'),
            ((DO, ECHO), 'WILL ECHO answered DO'), ((DO, SGA), 'WILL SGA answered DO'),
            ((DO, BINARY), 'WILL BINARY answered DO'), ((WILL, BINARY), 'DO BINARY answered WILL'),
            ((WONT, 99), 'DO 99 (unknown) answered WONT'), ((DONT, 99), 'WILL 99 (unknown) answered DONT')]
    s.wait_for(lambda: all(w in s.opts for w, _ in want), 8)
    for w, name in want:
        s.check(name, w in s.opts)
    s.wait_for(lambda: any(x[:1] == bytes([NAWS]) for x in s.subs), 3)
    naws = [x for x in s.subs if x[:1] == bytes([NAWS])]
    s.check('NAWS says 80 by 24', bool(naws) and naws[-1] == bytes([NAWS, 0, 80, 0, 24]),
            naws[-1][1:].hex() if naws else 'none')
    s.send_iac(IAC, SB, TTYPE, 1, IAC, SE)
    s.wait_for(lambda: any(x[:2] == bytes([TTYPE, 0]) for x in s.subs), 5)
    tt = [x[2:].decode('latin-1') for x in s.subs if x[:2] == bytes([TTYPE, 0])]
    s.check('terminal type is ANSI', tt == ['ANSI'], tt[0] if tt else 'none')


def report(s, name, send, pattern, want=None):
    while s.pump(0.05):
        pass
    s.data.clear()                     # a late answer to the check before is not this one's
    s.send(send)
    got = s.answer(pattern)
    text = got.decode('latin-1').replace(ESC, 'ESC') if got else 'no answer'
    ok = got is not None and (want is None or got == want.encode('latin-1'))
    s.check(name, ok, text)


def check_reports(s):
    s.send(ESC + 'c')
    report(s, 'ESC [ 6 n at 255;255: the corner, 24;80', CSI + '255;255H' + CSI + '6n', CSI + r'\d+;\d+R',
           CSI + '24;80R')
    report(s, 'ESC [ 5 n: the terminal is well', CSI + '5n', CSI + r'\d+n', CSI + '0n')
    report(s, 'ESC [ c: device attributes', CSI + 'c', CSI + r'\?[\d;]*c')
    report(s, 'ESC [ > c: second device attributes', CSI + '>c', CSI + r'>[\d;]*c')
    report(s, 'ESC [ 18 t: the text area, 8;24;80', CSI + '18t', CSI + r'8;\d+;\d+t', CSI + '8;24;80t')
    report(s, 'origin mode: home is the region top', CSI + '5;20r' + CSI + '?6h' + CSI + '6n', CSI + r'\d+;\d+R',
           CSI + '1;1R')
    report(s, 'origin mode off: home is the corner', CSI + '?6l' + CSI + 'r' + CSI + '3;3H' + CSI + 'H' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '1;1R')
    report(s, 'tab stops every 8: two tabs from 1', CSI + '5;1H\t\t' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '5;17R')
    report(s, 'ESC H sets and ESC [ 3 g clears stops', CSI + '3g' + CSI + '5;7H' + ESC + 'H' + CSI + '5;1H\t' + CSI +
           '6n', CSI + r'\d+;\d+R', CSI + '5;7R')
    report(s, 'ESC [ Z back a tab stop', CSI + '5;40H' + CSI + 'Z' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '5;7R')
    report(s, 'ESC [ I forward a tab stop (none: the edge)', CSI + '5;10H' + CSI + 'I' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '5;80R')
    s.send(ESC + 'c')
    report(s, 'ESC c sets the stops again', CSI + '6;1H' + CSI + '2I' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '6;17R')
    report(s, 'wrap off: the last column written again', CSI + '?7l' + CSI + '7;75H0123456789' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '7;80R')
    report(s, 'wrap on: the next line', CSI + '?7h' + CSI + '8;75H0123456789' + CSI + '6n', CSI + r'\d+;\d+R',
           CSI + '9;5R')
    report(s, 'ESC [ b repeats the last character', CSI + '10;1HZ' + CSI + '4b' + CSI + '6n', CSI + r'\d+;\d+R',
           CSI + '10;6R')
    report(s, 'ESC 7 and ESC 8 keep the place', CSI + '11;10H' + ESC + '7' + CSI + '20;1H' + ESC + '8' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '11;10R')
    report(s, 'ESC [ s and ESC [ u keep the place', CSI + '12;20H' + CSI + 's' + CSI + '1;1H' + CSI + 'u' + CSI +
           '6n', CSI + r'\d+;\d+R', CSI + '12;20R')
    report(s, 'an OSC string with BEL passed over', CSI + '13;1H' + ESC + ']0;a title\x07ab' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '13;3R')
    report(s, 'a DCS string with ESC \\ passed over', CSI + '14;1H' + ESC + 'Pq#0;2;0;0;0#0!7~' + ESC + '\\ab' + CSI +
           '6n', CSI + r'\d+;\d+R', CSI + '14;3R')
    report(s, 'APC, PM and SOS strings passed over', CSI + '15;1H' + ESC + '_apc' + ESC + '\\' + ESC + '^pm' + ESC +
           '\\' + ESC + 'Xsos' + ESC + '\\ab' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '15;3R')
    report(s, 'CAN ends a sequence', CSI + '16;1H' + CSI + '12\x18ab' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '16;3R')
    report(s, 'a control inside a sequence obeyed', CSI + '17;5H' + CSI + '1\rC' + CSI + '6n', CSI + r'\d+;\d+R',
           CSI + '17;2R')
    report(s, 'private marks and intermediates kept apart', CSI + '18;1H' + CSI + '?25l' + CSI + '?25h' + CSI +
           '2 q' + CSI + '>4;1m' + 'ab' + CSI + '6n', CSI + r'\d+;\d+R', CSI + '18;3R')
    report(s, 'insert mode moves the cursor as usual', CSI + '19;1HABC' + CSI + '19;2H' + CSI + '4hX' + CSI + '4l' +
           CSI + '6n', CSI + r'\d+;\d+R', CSI + '19;3R')
    report(s, 'line drawing set: one cell a character', CSI + '20;1H' + ESC + '(0lqqk' + ESC + '(B' + CSI + '6n',
           CSI + r'\d+;\d+R', CSI + '20;5R')
    report(s, 'alternate screen and back (1049)', CSI + '21;7H' + CSI + '?1049h' + CSI + '1;1Hx' + CSI + '?1049l' +
           CSI + '6n', CSI + r'\d+;\d+R', CSI + '21;7R')
    s.send(ESC + 'c')


def show_results(s):
    s.send(ESC + 'c' + sgr(1, 37, 44) + CSI + 'K Aurora68 Terminal: the checks' + sgr(0) + '\r\n\r\n')
    bad = 0
    for name, ok, got in s.results:
        mark = sgr(1, 32) + ' pass ' if ok else sgr(1, 31) + ' FAIL '
        bad += 0 if ok else 1
        line = mark + sgr(0) + ' ' + name
        if not ok:
            line += '  ' + sgr(33) + got[:30] + sgr(0)
        s.send(line + '\r\n')
    s.send('\r\n %d of %d passed.\r\n' % (len(s.results) - bad, len(s.results)))


# ---------------- the pages ----------------

def page_colours(s):
    out = [ESC + 'c', sgr(1), 'Colours: the eight and their bright ones (bold), on the eight grounds', sgr(0), '\r\n']
    for bg in range(40, 48):
        for fg in range(30, 38):
            out.append(sgr(fg, bg) + ' %d ' % fg + sgr(1, fg, bg) + 'B ' + sgr(0))
        out.append('\r\n')
    out.append('\r\nThe 16 as 90-97 and 100-107: ')
    for c in range(90, 98):
        out.append(sgr(c) + '#')
    for c in range(100, 108):
        out.append(sgr(30, c) + ' ')
    out.append(sgr(0) + '\r\n\r\nThe 256 (38;5 and 48;5), the cube and the greys:\r\n')
    for row in range(6):
        for g in range(6):
            for b in range(6):
                out.append(CSI + '48;5;%dm ' % (16 + row * 36 + g * 6 + b))
            out.append(sgr(0) + ' ')
        out.append(sgr(0) + '\r\n')
    for g in range(232, 256):
        out.append(CSI + '48;5;%dm  ' % g)
    out.append(sgr(0) + '\r\n\r\nRed, green and blue (38;2 and 48;2), nearest of the cube: ')
    for i in range(0, 256, 16):
        out.append(CSI + '48;2;%d;%d;%dm ' % (i, 255 - i, 128))
    out.append(sgr(0) + '\r\n\r\n')
    out.append('Attributes: ' + sgr(1) + 'bold' + sgr(0) + ' ' + sgr(2) + 'dim' + sgr(0) + ' ' + sgr(4) + 'underline' +
               sgr(0) + ' ' + sgr(5) + 'blink' + sgr(0) + ' ' + sgr(7) + 'reverse' + sgr(0) + ' ' + sgr(9) + 'struck' +
               sgr(0) + ' [' + sgr(8) + 'concealed' + sgr(0) + '] (the brackets empty)\r\n')
    out.append('Dim colours: ' + sgr(2, 37) + 'grey' + sgr(0) + ' ' + sgr(2, 97) + 'white' + sgr(0) + ' ' +
               sgr(4, 33, 44) + 'underlined in colour' + sgr(0) + ' ' + sgr(7, 32) + 'reverse green' + sgr(0) + '\r\n')
    out.append('Blinking grounds (iCE, Screen menu): ')
    for c in range(40, 48):
        out.append(sgr(5, 30, c) + ' %d ' % c)
    out.append(sgr(0) + '\r\n')
    s.send(''.join(out))


def page_cp437(s):
    out = [ESC + 'c', sgr(1), 'Code page 437: every character (rows of 16), 0 to 31 as a PC shows them', sgr(0),
           '\r\n\r\n     0 1 2 3 4 5 6 7 8 9 A B C D E F\r\n']
    for row in range(16):
        out.append(' %X_  ' % row)
        for col in range(16):
            n = row * 16 + col
            if n in (0, 7, 8, 9, 10, 11, 12, 13, 14, 15, 24, 26, 27):
                out.append('. ')           # obeyed, not shown
            else:
                out.append(chr(n) if n < 128 else bytes([n]).decode('cp437'))
                out.append(' ')
        out.append('\r\n')
    out.append('\r\n(. marks the controls that are obeyed: BEL BS HT LF VT FF CR SO SI CAN SUB ESC, and NUL)\r\n')
    s.send(''.join(out))


def frame(x, y, w, h, kind):
    tl, tr, bl, br, hz, vt = kind
    out = [CSI + '%d;%dH' % (y, x) + tl + hz * (w - 2) + tr]
    for i in range(1, h - 1):
        out.append(CSI + '%d;%dH' % (y + i, x) + vt + CSI + '%d;%dH' % (y + i, x + w - 1) + vt)
    out.append(CSI + '%d;%dH' % (y + h - 1, x) + bl + hz * (w - 2) + br)
    return ''.join(out)


def page_lines(s):
    out = [ESC + 'c', sgr(1), 'Lines and blocks: the frames must close, the shades step', sgr(0)]
    out.append(sgr(36) + frame(2, 3, 18, 6, '┌┐└┘─│'))
    out.append(sgr(33) + frame(22, 3, 18, 6, '╔╗╚╝═║'))
    out.append(sgr(32) + frame(42, 3, 18, 6, '╓╖╙╜─║'))
    out.append(sgr(35) + frame(62, 3, 18, 6, '╒╕╘╛═│'))
    out.append(sgr(0) + CSI + '5;4Hsingle' + CSI + '5;24Hdouble' + CSI + '5;44Hdouble sides' + CSI + '5;64Hdouble top')
    out.append(CSI + '10;2H' + sgr(37) + 'Joins: ┌─┬─┐ ╔═╦═╗ ╒═╤═╕ ╓─╥─╖' + CSI + '11;9H├─┼─┤ ╠═╬═╣ ╞═╪═╡ ╟─╫─╢')
    out.append(CSI + '12;9H└─┴─┘ ╚═╩═╝ ╘═╧═╛ ╙─╨─╜' + sgr(0))
    out.append(CSI + '14;2HShades and blocks: ' + sgr(31, 44) + '░░▒▒▓▓██' + sgr(0) + '  halves: ' + sgr(32) +
               '▀▄▌▐■' + sgr(0))
    out.append(CSI + '16;2H' + sgr(1, 33, 41) + ' ▄▄ ' + sgr(0) + ' ' + sgr(1, 36) + '█▀▀█ █▀▀█ █▀▀█ █▀▀█ █▀▀█ ' +
               sgr(0))
    out.append(CSI + '17;2H' + sgr(1, 33, 41) + ' ██ ' + sgr(0) + ' ' + sgr(1, 36) + '█▄▄█ █▄▄▀ █  █ █▄▄▀ █▄▄█ ' +
               sgr(0))
    out.append(CSI + '18;2H' + sgr(1, 33, 41) + ' ▀▀ ' + sgr(0) + ' ' + sgr(36) + '▀  ▀ ▀  ▀ ▀▀▀▀ ▀  ▀ ▀  ▀ ' + sgr(0))
    out.append(CSI + '20;2HThe VT100 set (ESC ( 0): ' + ESC +
               '(0lqqwqqk x x x tqqnqqu x x x mqqvqqj `afgjklmnopqrstuvwxyz{|}~' +
               ESC + '(B')
    out.append(CSI + '21;2HG1 by SO and SI: ' + ESC + ')0\x0elqk\x0f plain' + ESC + ')B' + CSI + '23;1H')
    s.send(''.join(out))


def page_edit(s):
    out = [ESC + 'c', sgr(1), 'Editing: each line says what it must show', sgr(0), '\r\n']
    out.append(CSI + '3;1HShould read ABCDEF:   ABXXEF' + CSI + '4D' + 'CD')
    out.append(CSI + '4;1HShould read ABCDEF:   ABDEF' + CSI + '3D' + CSI + '@C')
    out.append(CSI + '5;1HShould read ABCDEF:   ABXCDEF' + CSI + '5D' + CSI + 'P')
    out.append(CSI + '6;1HShould read AB  EF:   ABCDEF' + CSI + '4D' + CSI + '2X')
    out.append(CSI + '7;1HShould read ABC (rest gone):   ABCxxxxxxxx' + CSI + '8D' + CSI + 'K')
    out.append(CSI + '8;1Hxxxxxxxxxxxxxxxxxxxxxx' + CSI + '8;23H' + CSI + '1K' + '  should read just this')
    out.append(CSI + '9;1HInsert mode, should read ABCDEF:   ABEF' + CSI + '2D' + CSI + '4hCD' + CSI + '4l')
    out.append(CSI + '10;1HRepeat, should read 12 stars: *' + CSI + '11b')
    out.append(CSI + '11;1HTabs: ' + CSI + '11;1H' + '\tA\tB\tC\tD\tE  (A at 9, B 17 ...)')
    out.append(CSI + '12;1H         1         2         3         4         5')
    out.append(CSI + '13;1H12345678901234567890123456789012345678901234567890')
    out.append(CSI + '14;1HLine 14 must stay' + CSI + '15;1HLine 15 is deleted' + CSI + '16;1HLine 16 moves up')
    out.append(CSI + '15;1H' + CSI + 'M')
    out.append(CSI + '17;1HLine 18 moves down' + CSI + '17;1H' + CSI + 'L' + 'Line 17 inserted')
    out.append(CSI + '20;1HA to Z with wrap off, Z last: ' + CSI + '?7l' + CSI + '20;70HABCDEFGHIJKLMNOPQRSTUVWXYZ' +
               CSI + '?7h')
    out.append(CSI + '21;1H' + sgr(4) + 'underlined' + sgr(0) + ', then plain' + CSI + '21;40H' + sgr(1, 31) + ESC +
               '7' + sgr(0) + CSI + '21;24H' + ESC + '8' + 'red bold again after ESC 8' + sgr(0))
    out.append(CSI + '23;1H')
    s.send(''.join(out))


def page_region(s):
    s.send(ESC + 'c' + sgr(1, 37, 44) + CSI + 'K Top line: stays while the middle scrolls' + sgr(0) +
           CSI + '24;1H' + sgr(1, 37, 44) + ' Bottom line: stays too' + CSI + 'K' + sgr(0) + CSI + '3;22r')
    for i in range(1, 41):
        s.send(CSI + '22;1H\r\nscrolling line %d of 40 inside the region' % i)
        time.sleep(0.05)
    s.send(CSI + '3;1H' + ESC + 'M' + 'reverse index: this line pushed in at the top' + CSI + '5S' + CSI + '2T')
    s.send(CSI + 'r' + CSI + '23;1H' + sgr(0))


def page_alt(s):
    s.send(ESC + 'c' + 'This is the main screen. A key goes to the alternate screen (1049).\r\n')
    s.key()
    s.send(CSI + '?1049h' + CSI + 'H' + sgr(1, 33) + 'The alternate screen. A key comes back.' + sgr(0) + CSI + '?25l')
    s.key()
    s.send(CSI + '?25h' + CSI + '?1049l' +
           '\r\nBack: the main screen is cleared (it is not kept), the cursor where it was.\r\n')


def page_utf8(s):
    out = [ESC + 'c', sgr(1), 'UTF-8: choose Screen, UTF-8 Characters first', sgr(0), '\r\n\r\n']
    out.append(' Lines: ┌─┬─┐ ╔═╦═╗ ╭─╮ ┏━┓ ╱╲   Blocks: ░▒▓█ ▀▄▌▐ ▁▂▃▅▆▇ ▖▗▘▝\r\n')
    out.append(' └─┴─┘ ╚═╩═╝ ╰─╯ ┗━┛ ╲╱\r\n\r\n')
    out.append(' Latin-1 as plain letters: déjà vu, Ærø, naïve, Straße, ¿qué?, ±5°, ¼ ½ ¾\r\n')
    out.append(' Signs: “quotes” ‘single’ – — … • ‼ ← ↑ → ↓ ↔ ↕ ↨ ∟ ⌂ ■ ▬ ▲ ► ▼ ◄ ○ ●\r\n')
    out.append(' Faces and suits: ☺ ☻ ♥ ♦ ♣ ♠   maths: ≤ ≥ ≈ ≡ ∞ √   ✓ ✗ € ™\r\n')
    out.append(' Wide (two cells each, ?? here): 日本 漢字 [then this]\r\n')
    out.append(' Combining marks vanish: é ä (e and a)   zero width:a​b\r\n')
    out.append(' Cut short: \xe2\x94 ' + 'then plain\r\n')
    s.send(''.join(out).encode('utf-8', 'surrogateescape').replace(b'\xc3\xa2\xc2\x94', b'\xe2\x94'))


def page_lows(s):
    out = [ESC + 'c', sgr(1), 'Code page 437 below 32, drawn', sgr(0), '\r\n\r\n']
    names = {1: 'face', 2: 'face, filled', 3: 'heart', 4: 'diamond', 5: 'club', 6: 'spade', 16: 'right', 17: 'left',
             18: 'up and down', 19: 'double !', 20: 'pilcrow (P)', 21: 'section (S)', 22: 'bar', 23: 'up, down, base',
             25: 'down', 28: 'right angle', 29: 'left and right', 30: 'up', 31: 'down', 127: 'house'}
    for n, name in names.items():
        out.append(' %3d  ' % n)
        out.append(sgr(1, 33, 44) + chr(n) + sgr(0) + ' ' + chr(n) + '  ' + name + '\r\n')
    s.send(''.join(out))


def page_scroll(s):
    s.send(ESC + 'c')
    for i in range(1, 61):
        s.send('line %d of 60 ' % i + sgr(31 + i % 7) + '#' * (i % 40) + sgr(0) + '\r\n')
        time.sleep(0.02)
    s.send('Look back: Apple and the up arrow, or Screen, Look Back. Line 1 should be among those kept.\r\n')


def page_keys(s):
    s.send(ESC + 'c' + 'Keys: each key pressed is shown as its bytes. K turns the cursor keys mode (ESC [ ? 1 h)\r\n'
           'on and off, Q (capital) leaves.\r\n\r\n')
    ck = False
    while True:
        k = s.key()
        if k == b'Q':
            break
        if k == b'K':
            ck = not ck
            s.send(CSI + ('?1h' if ck else '?1l') + 'cursor keys mode %s\r\n' % ('on: arrows ESC O x' if ck else
                                                                               'off: arrows ESC [ x'))
            continue
        names = {b'\r\n': 'Return (CR LF)', b'\r\x00': 'Return (CR NUL)', b'\r': 'Return (CR)',
                 b'\x08': 'Backspace (BS)',
                 b'\x7f': 'Backspace (DEL)', b'\t': 'Tab', b'\x1b[A': 'up', b'\x1b[B': 'down', b'\x1b[C': 'right',
                 b'\x1b[D': 'left', b'\x1bOA': 'up (ESC O)', b'\x1bOB': 'down (ESC O)', b'\x1bOC': 'right (ESC O)',
                 b'\x1bOD': 'left (ESC O)'}
        what = names.get(k, '')
        if not what and len(k) == 1 and k[0] < 32:
            what = 'Control-' + chr(k[0] + 64)
        s.send(' '.join('%02X' % b for b in k) + '  ' + what + '\r\n')
    s.send(CSI + '?1l')


PAGES = [('1', 'Colours and attributes', page_colours), ('2', 'Code page 437, every character', page_cp437),
         ('3', 'Code page 437 below 32', page_lows), ('4', 'Lines and blocks', page_lines),
         ('5', 'Editing', page_edit), ('6', 'A scrolling region', page_region), ('7', 'The alternate screen', page_alt),
         ('8', 'UTF-8', page_utf8), ('9', 'Scroll-back: 60 lines', page_scroll), ('K', 'The keys sent', page_keys),
         ('C', 'The checks again', None)]


def menu(s):
    out = [ESC + 'c', sgr(1, 37, 44), CSI + 'K', ' Aurora68 Terminal test BBS', sgr(0), '\r\n\r\n']
    for key, name, _ in PAGES:
        out.append('  ' + sgr(1, 33) + key + sgr(0) + '  ' + name + '\r\n')
    out.append('\r\n  ' + sgr(1, 33) + 'R' + sgr(0) + '  The results   ' + sgr(1, 33) + 'Q' + sgr(0) + '  Leave\r\n\r\n'
               'Choose: ')
    s.send(''.join(out))


def run(s):
    s.send(ESC + 'c' + 'Aurora68 Terminal test BBS. Checking telnet and the answers...\r\n')
    check_telnet(s)
    check_reports(s)
    show_results(s)
    s.send('\r\nA key for the menu.')
    s.key()
    while True:
        menu(s)
        k = s.key()[:1].upper()
        if k == b'Q':
            s.send('\r\nGoodbye.\r\n')
            return
        if k == b'R':
            show_results(s)
        elif k == b'C':
            s.results = []
            check_reports(s)
            show_results(s)
        else:
            for key, _, fn in PAGES:
                if k == key.encode() and fn:
                    fn(s)
        s.send(CSI + '24;1H' + sgr(7) + ' A key for the menu ' + sgr(0))
        s.key()


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        log = self.server.log
        peer = '%s:%d' % self.client_address[:2]
        log('session from ' + peer)
        s = Session(self.request, lambda t: log('  ' + t))
        try:
            run(s)
        except (EOFError, OSError):
            pass
        bad = sum(1 for r in s.results if not r[1])
        log('session ended: %d checks, %d failed' % (len(s.results), bad))
        self.server.last = s


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


# ---------------- the Terminal itself, for --selftest ----------------

def term_client(port, steps, seen):
    """Aurora68 Terminal's own Pascal (termmodel.py translates a68term.pas) as the far end of a session: what the
    BBS sends goes through TelByte, the answers go back, Repaint draws (into nothing) as NetTurn does. steps:
    (text to wait for on the screen, bytes to type, name); seen[name] is the model when the text appeared"""
    import os
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from termmodel import TermModel, Blob, G
    here = os.path.dirname(os.path.abspath(__file__))
    m = TermModel(os.path.join(here, 'a68term.pas'))
    m.set('myWindow', Blob())            # Repaint and DrawRow run, the drawing calls doing nothing
    m.set('colOK', True)
    m.set('colWide', True)
    c = socket.create_connection(('127.0.0.1', port))
    c.settimeout(0.3)
    since = time.time()
    k = 0
    while k < len(steps):
        if time.time() - since > 60:
            print('selftest: waited a minute for %r; the screen:' % steps[k][0], file=sys.stderr)
            print('\n'.join(m.text()), file=sys.stderr)
            break
        try:
            got = c.recv(65536)
            if not got:
                break
            out = m.feed(got)
            if out:
                c.sendall(out)
            if G.anydirty:
                m.call('Repaint')
        except socket.timeout:
            pass
        want, keys, name = steps[k]
        screen = '\n'.join(m.text())
        if want in screen:
            if name:
                seen[name] = [list(m.text()), {r: [m.cell(r, col) for col in range(80)] for r in range(24)},
                              m.get('bkCount'), m.get('altOn'), m.get('curKeys')]
            if callable(keys):
                keys(m)
            elif keys:
                time.sleep(0.2)
                c.sendall(keys)
            k += 1
            since = time.time()
    c.close()
    return m, k == len(steps)


def direct_checks(want):
    """the Screen menu's choices and the keys, on the Terminal's own Pascal without a session"""
    import os
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from termmodel import TermModel, Blob, G
    m = TermModel(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'a68term.pas'))
    m.set('myWindow', Blob())
    m.set('colOK', True)
    m.set('colWide', True)
    m.set('iceCol', True)
    m.call('AnsiPen')
    m.feed(b'\x1b[H\x1b[5;41mX\x1b[0m')
    c = m.cell(0, 0)
    want('iCE: blink makes a bright ground, not a blink', c[2] == 10 and c[3] == 0)
    m.set('iceCol', False)
    m.feed(b'\x1b[5mY\x1b[0m')
    c = m.cell(0, 1)
    want('blink kept in the cell without iCE', c[3] == 2)
    m.call('Repaint')
    m.call('BlinkNow')
    want('BlinkNow hides the blinking row', G.blinkoff and G.dirty[0])
    m.call('Repaint')
    G.txlen = 0
    m.set('bsDel', True)
    m.call('DoKey', chr(8), False)
    want('Backspace Sends DEL sends 127', G.txlen >= 1 and ord(G.txbuf[0]) == 127)
    G.txlen = 0
    m.set('curKeys', True)
    m.call('DoArrow', G.kcup)
    want('cursor keys mode: up is ESC O A', [ord(G.txbuf[i]) for i in range(G.txlen)] == [27, 79, 65])
    G.txlen = 0
    m.set('telBin', True)
    m.set('telEcho', True)
    m.call('DoKey', chr(13), False)
    want('binary mode: Return is CR alone', [ord(G.txbuf[i]) for i in range(G.txlen)] == [13])
    G.txlen = 0
    m.set('telBin', False)
    m.call('DoKey', chr(13), False)
    want('not binary: Return is CR LF', [ord(G.txbuf[i]) for i in range(G.txlen)] == [13, 10])
    m.set('colOK', False)
    m.feed(b'\x1b[2;1H\x1b[7mR\x1b[0m')
    want('reverse without the colour plane: the cell inverted', m.cell(1, 0)[3] == 32)
    m.call('Repaint')
    for n in range(60):
        m.feed(b'line %d\r\n' % n)
    m.call('BkMove', 12)
    want('looking back 12 lines', G.bkview == 12)
    m.call('Repaint')
    m.feed(b'more\r\n')
    want('output while looking back keeps the view', G.bkview == 13)
    m.call('BkMove', -100)
    want('back to the screen', G.bkview == 0)
    m.feed(b'\x1b[3J')
    want('ESC [ 3 J forgets the lines kept', G.bkcount == 0)


def selftest():
    srv = Server(('127.0.0.1', 0), Handler)
    lines = []
    srv.log = lambda t: lines.append(t)
    srv.last = None
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    bar = ' A key for the menu'           # text() drops the spaces at a line's end

    def utf_on(m):
        m.set('utfOn', True)

    def look_back(m):
        m.call('BkMove', 12)
        m.call('BkMove', -12)

    steps = [('A key for the menu.', b'x', 'results'),
             ('Choose:', b'5', None), (bar, b'x', 'edit'),
             ('Choose:', b'1', None), (bar, b'x', 'colours'),
             ('Choose:', b'2', None), (bar, b'x', 'cp437'),
             ('Choose:', b'3', None), (bar, b'x', 'lows'),
             ('Choose:', b'4', None), (bar, b'x', 'lines'),
             ('Choose:', b'6', None), (bar, b'x', 'region'),
             ('Choose:', b'7', None), ('goes to the alternate', b'x', None), ('The alternate screen', b'x', 'alt'),
             (bar, b'x', 'altback'),
             ('Choose:', utf_on, None), ('Choose:', b'8', None), (bar, b'x', 'utf8'),
             ('Choose:', b'9', None), (bar, look_back, 'scroll'), (bar, b'x', None),
             ('Choose:', b'K', None), ('Q (capital) leaves', b'K', None), ('cursor keys mode on', b'Q', 'keys'),
             (bar, b'x', None),
             ('Choose:', b'Q', None), ('Goodbye', None, None)]
    seen = {}
    try:
        m, done = term_client(port, steps, seen)
    except Exception as e:
        import traceback
        traceback.print_exc()
        print('selftest: FAILED, the Terminal stopped:', e)
        return 1
    time.sleep(0.5)
    srv.shutdown()
    print('\n'.join(lines))
    bad = []

    def want(what, ok):
        print('%-60s %s' % (what, 'ok' if ok else 'WRONG'))
        if not ok:
            bad.append(what)

    want('every step of the session reached', done)
    s = srv.last
    want('every check passed against the Terminal', s is not None and s.results and all(r[1] for r in s.results))
    if 'edit' in seen:
        t, cells = seen['edit'][0], seen['edit'][1]
        for row in (2, 3, 4, 8):
            want('editing row %d reads ABCDEF' % (row + 1), t[row].endswith('   ABCDEF'))
        want('ECH leaves AB  EF', t[5].endswith('   AB  EF'))
        want('EL 0 leaves ABC', t[6].endswith(':   ABC'))
        want('EL 1 leaves only the text after it', t[7].strip() == 'should read just this')
        want('REP makes 12 stars', t[9].endswith(': ' + '*' * 12))
        want('tab stops at 9, 17, 25', t[10][8] == 'A' and t[10][16] == 'B' and t[10][24] == 'C')
        want('a line deleted, one inserted', t[13:18] == ['Line 14 must stay', 'Line 16 moves up', '',
                                                          'Line 17 inserted', 'Line 18 moves down'])
        want('wrap off writes the last column again', t[19].endswith('ABCDEFGHIJZ'))
        under = cells[20][0]
        want('underline kept in the cell', under[3] & 1 == 1)
        i = t[20].find('red bold again')
        want('ESC 8 brings back the place, bold and red', i == 39 and cells[20][i][1] == 10)
        j = t[20].find('plain')
        want('plain text plain', j > 0 and cells[20][j][1] in (0, 8) and cells[20][j][3] == 0)
    if 'lines' in seen:
        cells = seen['lines'][1]
        want('frames: single and double corners', cells[2][1][0] == 218 and cells[2][21][0] == 201)
        want('VT100 set: l q k drawn as corners and lines', 218 in [c[0] for c in cells[19]])
        want('G1 by SO: drawn, then SI plain', 191 in [c[0] for c in cells[20]] and 'plain' in seen['lines'][0][20])
    if 'utf8' in seen:
        t = seen['utf8'][0]
        want('UTF-8 lines become code page 437', t[2].startswith(' Lines: ┌─┬─┐ ╔═╦═╗ ┌─┐ ┌─┐ /x'))
        want('UTF-8 Latin-1 as plain letters', 'deja vu' in t[5] and 'Strasse' not in t[5] and 'Stra' in t[5])
        want('UTF-8 wide characters as two cells', '???? ???? [then this]' in t[8])
        want('UTF-8 combining marks and zero width vanish', '(e and a)' in t[9] and 'width:ab' in t[9])
        want('UTF-8 cut short shows one ?', 'Cut short: ? then plain' in t[10])
    if 'lows' in seen:
        want('code page 437 below 32 kept to be drawn', seen['lows'][1][2][6][0] == 1)
    if 'alt' in seen:
        want('alternate screen on, then off', seen['alt'][3] and not seen['altback'][3])
    if 'scroll' in seen:
        want('scroll-back holds 40 lines', seen['scroll'][2] == 40)
    if 'keys' in seen:
        want('ESC [ ? 1 h turns the cursor keys mode on', seen['keys'][4])
    direct_checks(want)
    print('selftest:', 'ok' if not bad else 'FAILED (%d)' % len(bad))
    return 0 if not bad else 1


def main():
    ap = argparse.ArgumentParser(description='a test BBS for Aurora68 Terminal')
    ap.add_argument('--port', type=int, default=2323)
    ap.add_argument('--bind', default='0.0.0.0')
    ap.add_argument('--selftest', action='store_true')
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    srv = Server((a.bind, a.port), Handler)
    srv.log = lambda t: print(time.strftime('%H:%M:%S ') + t, flush=True)
    srv.last = None
    print('Aurora68 Terminal test BBS on port %d: on the Lisa, telnet THIS-MACHINE %d' % (a.port, a.port), flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == '__main__':
    sys.exit(main())
