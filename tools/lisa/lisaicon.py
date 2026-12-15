#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaicon.py - makes a Lisa Office System tool icon, the {T<n>}ICON file the desktop draws a tool with, from a
# drawing in text (tools/lisa/icons/*.txt), and checks or shows one.
#
# Backstory (15 December 2026). The owner asked for "custom icons for our apps", in colour if possible. Until
# then Aurora68's tools showed the desktop's plain tool icon. The file is a LisaGraf font of four characters,
# each 48 pixels wide and 32 high: 0 the tool's icon, 1 the same again, 2 its mask (where it is solid, for the
# desktop to draw it selected and dragged) and 3 a grey square. The layout was worked out from the icon of Lisa
# TattleTale (github.com/GyroPilot/Apple-LisaTattleTale, MIT, its icon/TTLICONA.BIN): a header of 13 words
# (font type 3, characters 0 to 2, widest 48, kern 0, descent -32, the rectangle 48 by 32, the width table's
# place 394 words on from the header's eighth word, ascent 0, descent 32, leading 0, 12 words a row), the bit
# image of 32 rows of 24 bytes, the five places of the characters (0, 48, 96, 144, 192) and their widths (48
# four times, then -1); the file is one block of 1,024 bytes. Nothing of Apple's is in it.
#
# A drawing is 32 lines of 48 characters: '.' white, '#' black, and a letter a coloured ink, black on a Lisa's
# own screen: y yellow, m magenta, r red, c cyan, g green, b blue (LisaGraf's colours), o orange, p purple,
# n navy, w brown (Aurora68's colours 8 and on, docs/28-lisa.md section 60). Lines starting with ';' are notes.
# The mask is worked out: every pixel not reached from the edge through white ones.
#
#   lisaicon.py DRAWING.txt OUT        the icon file
#   lisaicon.py --show FILE            an icon file, its four characters, as text
#   lisaicon.py --check FILE           1 if FILE is an icon file of this layout
import struct
import sys

WIDE, HIGH, ROW_WORDS, CHARS = 48, 32, 12, 4
INKS = {'#': 1, 'y': 2, 'm': 3, 'r': 4, 'c': 5, 'g': 6, 'b': 7, 'o': 8, 'p': 9, 'w': 11, 'n': 18}
HEADER = (3, 0, 2, WIDE, 0, -HIGH, WIDE, HIGH, 394, 0, HIGH, 0, ROW_WORDS)
SIZE = 1024


class IconError(Exception):
    pass


def read_drawing(path):
    rows = []
    for line in open(path, encoding='ascii'):
        line = line.rstrip('\n')
        if line.startswith(';') or not line.strip():
            continue
        if len(line) != WIDE:
            raise IconError('%s: a line of %d characters, not %d: %r' % (path, len(line), WIDE, line))
        for c in line:
            if c != '.' and c not in INKS:
                raise IconError('%s: %r is not a pixel' % (path, c))
        rows.append(line)
    if len(rows) != HIGH:
        raise IconError('%s: %d lines, not %d' % (path, len(rows), HIGH))
    return rows


def mask_of(rows):
    """solid where the edge cannot be reached through white pixels"""
    outside = [[False] * WIDE for _ in range(HIGH)]
    todo = [(x, y) for x in range(WIDE) for y in (0, HIGH - 1)] + [(x, y) for y in range(HIGH) for x in (0, WIDE - 1)]
    while todo:
        x, y = todo.pop()
        if 0 <= x < WIDE and 0 <= y < HIGH and not outside[y][x] and rows[y][x] == '.':
            outside[y][x] = True
            todo += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    return [''.join('.' if outside[y][x] else '#' for x in range(WIDE)) for y in range(HIGH)]


def build(rows):
    ink = [''.join('.' if c == '.' else '#' for c in r) for r in rows]
    grey = [''.join('#' if (x + y) % 2 == 0 else '.' for x in range(WIDE)) for y in range(HIGH)]
    chars = [ink, ink, mask_of(rows), grey]
    image = bytearray()
    for y in range(HIGH):
        bits = ''.join(ch[y] for ch in chars)
        image += int(bits.replace('#', '1').replace('.', '0'), 2).to_bytes(ROW_WORDS * 2, 'big')
    data = struct.pack('>13h', *HEADER) + bytes(image)
    data += struct.pack('>5h', *[WIDE * i for i in range(CHARS + 1)])
    widths_at = 16 + HEADER[8] * 2
    data += bytes(widths_at - len(data))
    data += struct.pack('>5h', WIDE, WIDE, WIDE, WIDE, -1)
    return data + bytes(SIZE - len(data))


def chars_of(data):
    if len(data) != SIZE or struct.unpack('>13h', data[:26]) != HEADER:
        raise IconError('not an icon file of this layout')
    out = []
    for n in range(CHARS):
        rows = []
        for y in range(HIGH):
            row = data[26 + y * ROW_WORDS * 2:26 + (y + 1) * ROW_WORDS * 2]
            bits = int.from_bytes(row, 'big')
            rows.append(''.join('#' if bits >> (ROW_WORDS * 16 - 1 - x) & 1 else '.'
                                for x in range(n * WIDE, (n + 1) * WIDE)))
        out.append(rows)
    return out


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == '--show':
            for n, rows in enumerate(chars_of(open(argv[2], 'rb').read())):
                print('character %d' % n)
                print('\n'.join(rows))
            return 0
        if len(argv) == 3 and argv[1] == '--check':
            chars_of(open(argv[2], 'rb').read())
            print(1)
            return 0
        if len(argv) == 3:
            data = build(read_drawing(argv[1]))
            open(argv[2], 'wb').write(data)
            return 0
    except (IconError, OSError) as e:
        sys.stderr.write('lisaicon.py: %s\n' % e)
        return 1
    sys.stderr.write('usage: lisaicon.py DRAWING.txt OUT | --show FILE | --check FILE\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
