#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# drawicons.py - draws the icons of Aurora68's Lisa tools as the text drawings beside it (a68info.txt and the
# rest), which tools/lisa/lisaicon.py makes into the tools' {T<n>}ICON files. Only needed to draw them again:
# the drawings are kept, and the build reads them with no more than Python. Needs Pillow.
#
# Backstory (15 December 2026): the owner asked for "custom icons for our apps and incorporate some colour into
# the icons if that is possible". Each is 48 by 32 pixels, and a Lisa's pixels are half again as tall as they
# are wide, so a circle is an ellipse 48 wide and 32 high. Ink in a colour is black on a Lisa's own screen; the
# letters say which colour (lisaicon.py). All are our own drawings.
#
#   python3 drawicons.py [DIR]       writes the drawings into DIR (this file's directory by default)
import os
import sys
from PIL import Image, ImageDraw

W, H = 48, 32
LETTER = {0: '.', 1: '#', 2: 'y', 3: 'm', 4: 'r', 5: 'c', 6: 'g', 7: 'b', 8: 'o', 9: 'p', 11: 'w', 18: 'n'}
WHITE, BLACK, YELLOW, MAGENTA, RED, CYAN, GREEN, BLUE, ORANGE, PURPLE, BROWN, NAVY = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 18


def canvas():
    im = Image.new('P', (W, H), WHITE)
    return im, ImageDraw.Draw(im)


def text_of(im, note):
    lines = ['; ' + note]
    for y in range(H):
        lines.append(''.join(LETTER[im.getpixel((x, y))] for x in range(W)))
    return '\n'.join(lines) + '\n'


# digits 3 wide, 5 high, drawn twice the size
DIGITS = {'6': ['###', '#..', '###', '#.#', '###'], '8': ['###', '#.#', '###', '#.#', '###']}


def info():
    """the processor: a chip with gold legs, 68 on it in blue"""
    im, d = canvas()
    d.rectangle([11, 6, 36, 25], fill=WHITE, outline=BLACK)
    d.rectangle([12, 7, 35, 24], outline=BLACK)
    for x in range(14, 35, 3):
        d.line([x, 2, x, 5], fill=YELLOW)
        d.line([x + 1, 2, x + 1, 5], fill=YELLOW)
        d.line([x, 26, x, 29], fill=YELLOW)
        d.line([x + 1, 26, x + 1, 29], fill=YELLOW)
    d.ellipse([14, 9, 16, 10], fill=BLACK)              # pin 1
    for left, ch in ((17, '6'), (25, '8')):             # the digits, each pixel 2 wide and 2 high
        for j, row in enumerate(DIGITS[ch]):
            for i, c in enumerate(row):
                if c == '#':
                    d.rectangle([left + 2 * i, 12 + 2 * j, left + 2 * i + 1, 13 + 2 * j], fill=BLUE)
    return im


def mandelbrot():
    """the set in a frame, its bulbs, and a ring round it"""
    im, d = canvas()
    d.rectangle([1, 1, 46, 30], outline=BLACK)
    # the ring in grey on a Lisa's own screen (every other pixel), so that the set stands out; the first
    # drawing had it solid, and on the desktop the icon was a black slab
    for y in range(2, 30):
        for x in range(2, 46):
            if (x + y) % 2 == 0:
                im.putpixel((x, y), BLUE if min(x - 2, y - 2, 45 - x, 29 - y) < 2 else CYAN)
    d.rectangle([5, 5, 42, 26], outline=BLACK)
    d.rectangle([6, 6, 41, 25], fill=WHITE)
    # the set, worked out (the main body and the left bulb), a pixel at a time
    for y in range(6, 26):
        for x in range(6, 42):
            cr = -2.1 + (x - 6) * 2.8 / 36
            ci = -1.2 + (y - 6) * 2.4 / 20
            zr = zi = 0.0
            n = 0
            while n < 40 and zr * zr + zi * zi < 4:
                zr, zi = zr * zr - zi * zi + cr, 2 * zr * zi + ci
                n += 1
            if n == 40:
                im.putpixel((x, y), BLACK)
            elif n > 6:
                im.putpixel((x, y), (RED, ORANGE, YELLOW)[n % 3])
    return im


def clock():
    """a round face, its hours, the hands at ten past ten, a red second hand"""
    im, d = canvas()
    d.ellipse([1, 0, 46, 31], fill=WHITE, outline=NAVY)
    d.ellipse([2, 1, 45, 30], outline=NAVY)
    d.ellipse([3, 1, 44, 30], outline=NAVY)
    import math
    for h in range(12):
        a = h * math.pi / 6
        x0, y0 = 23.5 + 18 * math.sin(a), 15.5 - 12 * math.cos(a)
        x1, y1 = 23.5 + 15.5 * math.sin(a), 15.5 - 10.3 * math.cos(a)
        d.line([round(x0), round(y0), round(x1), round(y1)], fill=RED if h % 3 == 0 else BLACK)
    d.line([24, 16, 15, 10], fill=BLACK, width=2)        # the hour hand at ten
    d.line([24, 16, 33, 7], fill=BLACK, width=2)         # the minute hand at two
    d.line([24, 16, 24, 27], fill=RED)                   # the second hand at half past
    d.rectangle([23, 15, 24, 16], fill=BLACK)
    return im


def network():
    """the earth with its lines, and waves going out from it"""
    im, d = canvas()
    d.ellipse([1, 2, 32, 29], fill=WHITE, outline=BLUE)
    d.ellipse([2, 2, 31, 29], outline=BLUE)
    d.ellipse([10, 2, 23, 29], outline=BLUE)
    d.line([16, 3, 16, 28], fill=BLUE)
    d.line([2, 15, 31, 15], fill=BLUE)
    d.line([5, 8, 28, 8], fill=BLUE)
    d.line([5, 22, 28, 22], fill=BLUE)
    # land, a little of it
    d.polygon([(6, 10), (11, 10), (12, 13), (9, 14), (7, 13)], fill=GREEN)
    d.polygon([(19, 17), (25, 16), (26, 19), (22, 21), (20, 20)], fill=GREEN)
    # waves
    for r in (5, 9, 13):
        d.arc([33 - r, 15 - r, 33 + r, 15 + r], -40, 40, fill=BLACK)
    return im


def lagoon():
    """a folder with water under it: shares from the network"""
    im, d = canvas()
    d.polygon([(4, 7), (16, 7), (19, 10), (43, 10), (43, 24), (4, 24)], fill=WHITE, outline=BLACK)
    d.line([4, 12, 43, 12], fill=BLACK)
    d.rectangle([5, 13, 42, 23], fill=YELLOW)
    d.rectangle([7, 15, 40, 21], fill=WHITE)
    d.line([9, 17, 26, 17], fill=BLACK)
    d.line([9, 19, 22, 19], fill=BLACK)
    for y, ink in ((26, CYAN), (29, BLUE)):
        for x in range(2, 46, 6):
            d.line([x, y + 1, x + 2, y - 1], fill=ink)
            d.line([x + 3, y - 1, x + 5, y + 1], fill=ink)
    return im


def colours():
    """a painter's palette with six paints"""
    im, d = canvas()
    d.ellipse([2, 2, 45, 29], fill=WHITE, outline=BROWN)
    d.ellipse([3, 2, 44, 29], outline=BROWN)
    d.ellipse([28, 17, 37, 24], fill=WHITE, outline=BROWN)     # the thumb's hole
    for (x, y), ink in zip(((10, 9), (18, 6), (27, 6), (35, 9), (9, 17), (17, 21)),
                           (RED, ORANGE, YELLOW, GREEN, BLUE, PURPLE)):
        d.ellipse([x - 3, y - 2, x + 3, y + 2], fill=ink)
    return im


def terminal():
    """16 December 2026, Aurora68 Terminal: a screen with a prompt and a line of colours, on a keyboard"""
    im, d = canvas()
    d.rectangle([6, 1, 41, 22], fill=WHITE, outline=BLACK)
    d.rectangle([7, 2, 40, 21], outline=BLACK)
    d.rectangle([9, 4, 38, 19], fill=BLACK)
    d.line([11, 7, 13, 9], fill=GREEN)                  # the prompt, >
    d.line([13, 9, 11, 11], fill=GREEN)
    d.rectangle([16, 10, 18, 11], fill=GREEN)           # the cursor
    for i, ink in enumerate((RED, YELLOW, GREEN, CYAN, BLUE, MAGENTA)):
        d.rectangle([11 + 4 * i, 15, 13 + 4 * i, 16], fill=ink)
    d.rectangle([20, 22, 27, 24], fill=WHITE, outline=BLACK)
    d.polygon([(4, 26), (43, 26), (46, 30), (1, 30)], fill=WHITE, outline=BLACK)
    for x in range(6, 42, 4):
        d.line([x, 28, x + 1, 28], fill=BLACK)
    return im


def tree():
    """23 December 2026, Christmas Tree: three tiers of green, a yellow star, baubles, a brown trunk and a present"""
    im, d = canvas()
    for top, bot, w0, w1 in ((4, 13, 1, 8), (9, 19, 4, 12), (15, 26, 6, 16)):
        for y in range(top, bot + 1):
            w = w0 + (w1 - w0) * (y - top) // (bot - top)
            d.line([24 - w, y, 24 + w, y], fill=GREEN)
        d.line([24 - w1, bot, 24 + w1, bot], fill=BLACK)
    d.rectangle([22, 27, 26, 30], fill=BROWN)
    d.line([24, 0, 24, 5], fill=YELLOW)                 # the star
    d.line([21, 2, 27, 2], fill=YELLOW)
    d.line([22, 1, 26, 3], fill=YELLOW)
    d.line([22, 3, 26, 1], fill=YELLOW)
    for x, y, ink in ((21, 11, RED), (27, 9, BLUE), (19, 17, YELLOW), (28, 16, RED), (24, 14, MAGENTA),
                      (15, 24, BLUE), (22, 22, RED), (31, 23, YELLOW), (26, 25, CYAN)):
        d.rectangle([x, y, x + 1, y + 1], fill=ink)
    d.rectangle([33, 25, 41, 30], fill=RED, outline=BLACK)   # a present
    d.line([37, 25, 37, 30], fill=YELLOW)
    d.line([34, 27, 40, 27], fill=YELLOW)
    d.line([0, 31, 47, 31], fill=BLACK)
    return im


def dig():
    """24 December 2026, LisaDig: layers of earth in a cut, a Lisa uncovered in one, a shovel going in"""
    im, d = canvas()
    d.rectangle([0, 0, 47, 31], outline=BLACK)
    d.line([1, 5, 46, 5], fill=GREEN)
    for y, ink in ((8, ORANGE), (14, BROWN), (20, RED), (26, NAVY)):
        for x in range(1, 47):
            if (x + y) % 2 == 0:
                d.point((x, y), fill=ink)
                d.point((x, y + 2), fill=ink)
            else:
                d.point((x, y + 1), fill=ink)
    d.rectangle([5, 15, 23, 25], fill=WHITE, outline=BLACK)  # a Lisa, uncovered
    d.rectangle([7, 17, 14, 23], fill=BLACK)
    d.line([17, 19, 21, 19], fill=BLACK)
    d.line([30, 1, 38, 17], fill=BROWN)                       # the shovel's handle, then its blade
    d.line([31, 1, 39, 17], fill=BROWN)
    d.line([28, 1, 33, 1], fill=BLACK)
    d.polygon([(36, 17), (42, 15), (45, 22), (40, 26)], fill=BLACK)
    return im


def pictures():
    """28 December 2026, Aurora68 Pictures: a picture in a frame, a blue sky, a yellow sun, green hills, a red roof"""
    im, d = canvas()
    d.rectangle([4, 2, 43, 29], outline=BLACK)
    d.rectangle([5, 3, 42, 28], outline=BLACK)
    for y in range(4, 28):                                     # the sky half-toned: grey on a Lisa without colour
        for x in range(6 + y % 2, 42, 2):
            d.point((x, y), fill=CYAN)
    d.ellipse([31, 6, 37, 11], fill=WHITE, outline=ORANGE)
    d.ellipse([32, 7, 36, 10], fill=YELLOW)
    d.polygon([(6, 20), (14, 13), (22, 19), (29, 14), (41, 21), (41, 27), (6, 27)], fill=GREEN)
    d.rectangle([12, 20, 19, 25], fill=WHITE, outline=BLACK)   # a house
    d.polygon([(11, 20), (15, 16), (20, 20)], fill=RED)
    d.rectangle([15, 22, 16, 25], fill=BROWN)
    return im


def sound():
    """28 December 2026, Aurora68 Sound: a loudspeaker, its cone in blue, three waves going out from it in orange
    and red, and a note in purple above them"""
    im, d = canvas()
    d.rectangle([6, 12, 12, 20], fill=BLACK)                   # the magnet, then the cone
    d.polygon([(12, 12), (22, 4), (22, 28), (12, 20)], fill=BLUE, outline=BLACK)
    d.line([22, 4, 22, 28], fill=BLACK)
    for k, ink in enumerate((ORANGE, RED, ORANGE)):            # the waves: arcs of ellipses, half again as tall
        r = 5 + 5 * k
        d.arc([22 - r, 16 - int(r * 1.5), 22 + r, 16 + int(r * 1.5)], -40, 40, fill=ink)
        d.arc([23 - r, 16 - int(r * 1.5), 23 + r, 16 + int(r * 1.5)], -40, 40, fill=ink)
    d.ellipse([40, 5, 43, 8], fill=PURPLE)                     # a note
    d.line([43, 0, 43, 7], fill=PURPLE)
    d.line([43, 0, 46, 2], fill=PURPLE)
    return im


def radio():
    """28 December 2026, Aurora68 Radio: a wireless set of the 1930s, its cabinet in brown, the cloth of its
    loudspeaker in orange, a dial in yellow with a red needle, two black knobs, and blue waves over its aerial"""
    im, d = canvas()
    d.rounded_rectangle([4, 10, 43, 30], radius=5, fill=BROWN, outline=BLACK)
    d.rectangle([8, 14, 23, 26], fill=ORANGE, outline=BLACK)  # the loudspeaker's cloth, and its bars
    for x in (12, 16, 20):
        d.line([x, 15, x, 25], fill=BROWN)
    d.rectangle([27, 14, 39, 20], fill=YELLOW, outline=BLACK)   # the dial and its needle
    d.line([33, 15, 35, 19], fill=RED)
    d.ellipse([27, 23, 31, 27], fill=BLACK)                     # the knobs
    d.ellipse([35, 23, 39, 27], fill=BLACK)
    d.line([36, 10, 40, 6], fill=BLACK)                         # the aerial and what it hears
    for r in (3, 5):
        d.arc([40 - r, 6 - r, 40 + r, 6 + r], 190, 350, fill=BLUE)
    return im


ICONS = (('a68info', 68, 'Aurora68: the processor', info), ('a68mand', 69, 'Aurora68 Mandelbrot', mandelbrot),
         ('a68clock', 70, 'Aurora68 Clock', clock), ('a68net', 71, 'Aurora68 Network', network),
         ('a68share', 72, 'Lagoon', lagoon), ('a68color', 73, 'Aurora68 Colours', colours),
         ('a68term', 74, 'Aurora68 Terminal', terminal), ('a68tree', 75, 'Christmas Tree', tree),
         ('a68dig', 76, 'LisaDig', dig), ('a68pic', 77, 'Aurora68 Pictures', pictures),
         ('a68snd', 78, 'Aurora68 Sound', sound), ('a68radio', 79, 'Aurora68 Radio', radio))

if __name__ == '__main__':
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    for name, tool, what, draw in ICONS:
        open(os.path.join(out, name + '.txt'), 'w').write(text_of(draw(), '%s, tool %d (drawicons.py)' % (what, tool)))
