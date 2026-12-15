#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# sixstripes.py - writes the Six Stripes view's apple (a68color.pas, SixStripes) from a picture of the striped
# apple: the body with its bite and the leaf as runs of pixels a row, in the Lisa's tall pixels (a row is 1.5
# columns), and the colour in the middle of each of the six stripes.
#
#   python3 -I sixstripes.py PICTURE [ROWS]    the Pascal lines on stdout, the sizes and colours on stderr
#
# PICTURE is any picture of the logo on white, the leaf apart from the body. ROWS is the body's height on the Lisa
# (120: six stripes of 20 rows).
#
# Backstory (15 December 2026). The first Six Stripes was two ovals side by side; the owner wanted "the real 80s
# logo not the fat one" and sent a picture of it. Rather than draw it again by eye, this traces the picture: the
# body and the leaf are the two largest shapes that are not white, each followed round its edge pixel by pixel,
# smoothed (a moving average of seven) so the staircase of the pixels goes, scaled to the Lisa's tall pixels and
# filled again row by row. The tool paints those runs as rectangles of one row: a first try with the outline as
# a LisaGraf polygon of 48 points hung inside PaintPoly part way through the first stripe. The picture is the
# owner's and is not kept here; the runs in a68color.pas are its shape at the Lisa's size.
import sys
from collections import deque

import numpy as np
from PIL import Image
src = sys.argv[1]
rows_out = int(sys.argv[2]) if len(sys.argv) > 2 else 120
im = np.asarray(Image.open(src).convert('RGB')).astype(int)
h, w, _ = im.shape
mask = (im.sum(axis=2) < 690)

# components
lab = np.zeros((h, w), int); n = 0; sizes = {}
for y in range(h):
    for x in range(w):
        if mask[y, x] and not lab[y, x]:
            n += 1; q = deque([(y, x)]); lab[y, x] = n; c = 0
            while q:
                cy, cx = q.popleft(); c += 1
                for dy, dx in ((1,0),(-1,0),(0,1),(0,-1)):
                    yy, xx = cy+dy, cx+dx
                    if 0 <= yy < h and 0 <= xx < w and mask[yy, xx] and not lab[yy, xx]:
                        lab[yy, xx] = n; q.append((yy, xx))
            sizes[n] = c
big = sorted(sizes, key=sizes.get, reverse=True)[:2]
comps = {}
for k in big:
    ys, xs = np.nonzero(lab == k)
    comps[k] = (ys.min(), ys.max(), xs.min(), xs.max())
body_k = max(big, key=lambda k: sizes[k]); leaf_k = [k for k in big if k != body_k][0]
by0, by1, bx0, bx1 = comps[body_k]

def trace(k):
    m = (lab == k)
    # start: topmost-leftmost pixel; Moore neighbour tracing on pixel centres
    ys, xs = np.nonzero(m)
    i = np.lexsort((xs, ys))[0]; start = (ys[i], xs[i])
    nb = [(-1,0),(-1,1),(0,1),(1,1),(1,0),(1,-1),(0,-1),(-1,-1)]
    def inside(p): return 0 <= p[0] < h and 0 <= p[1] < w and m[p]
    pts = [start]; cur = start; d = 6
    while True:
        for j in range(8):
            dd = (d + 1 + j) % 8   # search clockwise from the back-left
            nxt = (cur[0] + nb[dd][0], cur[1] + nb[dd][1])
            if inside(nxt):
                break
        d = (dd + 4) % 8
        cur = nxt
        if cur == start: break
        pts.append(cur)
        if len(pts) > 20000: break
    return [(p[1] + 0.5, p[0] + 0.5) for p in pts]

sy = rows_out / (by1 + 1 - by0)          # rows per reference pixel
sx = sy * 1.5                            # columns per reference pixel (tall Lisa pixels)
def conv(pts):
    out = []
    for x, y in pts:
        p = (round((x - bx0) * sx), round((y - by0) * sy))
        if not out or out[-1] != p: out.append(p)
    while len(out) > 1 and out[0] == out[-1]: out.pop()
    return out

res = {}
for name, k in (('body', body_k), ('leaf', leaf_k)):
    t = trace(k)
    a = np.array(t); kk = 3       # smooth the pixel staircase: a circular moving average of 7
    t = [tuple(np.mean([a[(i + j) % len(a)] for j in range(-kk, kk + 1)], axis=0)) for i in range(len(a))]
    res[name] = [((x - bx0) * sx, (y - by0) * sy) for x, y in t]


def spans(poly, top):
    # the rows the outline covers, from row top, each as runs of columns whose centres are inside it
    from PIL import ImageDraw
    wide = int(max(x for x, _ in poly)) + 2
    high = int(max(y for _, y in poly)) - top + 2
    img = Image.new('L', (wide, high), 0)
    ImageDraw.Draw(img).polygon([(x - 0.5, y - top - 0.5) for x, y in poly], fill=1)
    m = np.asarray(img)
    out = []
    for r in range(high):
        row = m[r]; c = 0
        while c < wide:
            if row[c]:
                s = c
                while c < wide and row[c]: c += 1
                out.append((r + top, s, c))
            c += 1
    return out


# the colours: the middle of each sixth of the body, a third of the way across
col = bx0 + (bx1 - bx0) // 3
res['width'] = round((bx1 + 1 - bx0) * sx)
res['colours'] = ['%02X%02X%02X' % tuple(int(v) for v in im[by0 + int((i + 0.5) * (by1 + 1 - by0) / 6), col])
                  for i in range(6)]


def pascal(runs, bands):
    # runs as Run (row, first, after) calls, a colour call before each stripe's first
    out = []; line = []; band = None
    for r, s, e in runs:
        nb = min(max(r, 0) // bands, 5) if bands else None
        if nb != band:
            if line: out.append('  ' + ' '.join(line)); line = []
            out.append('  Stripe (%d);' % nb); band = nb
        line.append('Run (%d, %d, %d);' % (r, s, e))
        if len(line) == 5: out.append('  ' + ' '.join(line)); line = []
    if line: out.append('  ' + ' '.join(line))
    return out


body = spans(res['body'], 0)
leaf = spans(res['leaf'], int(min(y for _, y in res['leaf'])) - 1)
lines = pascal(body, rows_out // 6)
lines.append('  Stripe (0);')
lines += [l for l in pascal(leaf, 0) if 'Stripe' not in l]
print('\n'.join(lines))
print('width %d, %d runs for the body and %d for the leaf, colours %s'
      % (res['width'], len(body), len(leaf), ' '.join(res['colours'])), file=sys.stderr)
