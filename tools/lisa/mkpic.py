#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""mkpic.py - pictures for Aurora68 Pictures (tool 77, tools/lisa/a68pic) on the Lisa.

Backstory (28 December 2026). The owner asked: "Create an app to show images. Let's use this attached image as an
example and use as many colours as we possibly can". The Lisa's colour plane (emu68/src/lisa/lisa_board.h, level 9)
shows 256 colours at once from 16.7 million: 0 to 15 fixed, 16 to 255 a palette a program may set. So a picture
here is 256 colours: the 16 fixed ones and 240 chosen for it (median cut over its colours, then one round of
k-means), with Floyd-Steinberg error diffusion so that its gradients do not band. Beside them each picture has a
black and white copy, dithered as Bill Atkinson dithered for the Macintosh, which is what a Lisa without the plane
shows (and what the Lisa's own bits hold under the colours). The tool draws a picture a band at a time with
CopyBits, and the board gives each pixel its colour from a byte a pixel (level 14, LISA_CALL_COLOUR_PIXELS).

Everything is Python's standard library, as the rest of tools/ is: baseline JPEG (Huffman, restart intervals,
any sampling), PNG (8 and 16 bits, grey, RGB, palette, alpha, not interlaced) and binary PPM/PGM are read here.
A progressive JPEG is refused with a note to save it as a PNG.

The Lisa's pixels are half as tall again as they are wide (720 by 364 shown at 4:3, and the larger desktops made
"tall" the same way, docs/28 section 41.2), so a picture is made 2/3 as many rows as its own pixels would give.

  mkpic.py make IN OUT [--title T] [--width W] [--height H]   one picture (W at most 960, H at most 560 rows unless
                                                               given; both kept in proportion)
  mkpic.py sample OUT [--width W] [--height H]                 a picture of our own: every hue and shade (600 by 280
                                                               unless given: it fits a Lisa's own 720 by 364 screen)
  mkpic.py show IN OUT.ppm [--bw]                              what the Lisa will show, as a PPM (square pixels)
  mkpic.py check IN                                            the header, and whether the file is whole

The file ('A68P', version 1, big-endian like the Lisa):
  0   'A68P'                        16  title, a Pascal string in 32 bytes
  4   version (1)                   48  colours used, of 256
  6   width, in pixels              64  240 colours, red, green, blue each, for palette 16 to 255
  8   height, in rows             1024  the black and white bits, height rows of rowBytes
 10   rowBytes (even)                    then the colours, height rows of width bytes (0 to 255, palette indices)
 12   first colour set (16)
 14   colours set (240)
"""

import math
import os
import struct
import sys
import zlib

LISA_TALL = 1.5             # a Lisa pixel's height over its width
FIXED = (0xffffff, 0x000000, 0xfcf305, 0xf20884, 0xdd0806, 0x02abea, 0x1fb714, 0x0000d4,
         0xff6403, 0x4600a5, 0x006411, 0x562c05, 0x90713a, 0xc0c0c0, 0x808080, 0x404040)   # lisa_board.c colourFirst
FIRST = 16
OWN = 240
HEADER = 1024
MAX_W = 960
MAX_H = 560


class PicError(Exception):
    pass


# ---------------------------------------------------------------- reading pictures

def read_ppm(data):
    """binary PPM (P6) or PGM (P5), 8 bits"""
    fields = []
    i = 0
    while len(fields) < 4:
        while data[i:i + 1].isspace():
            i += 1
        if data[i:i + 1] == b'#':
            while data[i:i + 1] not in (b'\n', b''):
                i += 1
            continue
        j = i
        while not data[j:j + 1].isspace():
            j += 1
        fields.append(data[i:j])
        i = j
    i += 1
    kind, w, h, top = fields[0], int(fields[1]), int(fields[2]), int(fields[3])
    if top != 255:
        raise PicError('only 8-bit PPM and PGM are read')
    if kind == b'P6':
        return w, h, bytearray(data[i:i + w * h * 3])
    if kind == b'P5':
        grey = data[i:i + w * h]
        out = bytearray(w * h * 3)
        out[0::3] = grey
        out[1::3] = grey
        out[2::3] = grey
        return w, h, out
    raise PicError('not a binary PPM or PGM')


def read_png(data):
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise PicError('not a PNG')
    i = 8
    idat = []
    plte = b''
    trns = None
    while i < len(data):
        n, kind = struct.unpack('>I4s', data[i:i + 8])
        body = data[i + 8:i + 8 + n]
        if kind == b'IHDR':
            w, h, depth, ctype, _, _, interlace = struct.unpack('>IIBBBBB', body)
        elif kind == b'PLTE':
            plte = body
        elif kind == b'tRNS':
            trns = body
        elif kind == b'IDAT':
            idat.append(body)
        elif kind == b'IEND':
            break
        i += 12 + n
    if interlace:
        raise PicError('an interlaced PNG: save it again without interlacing')
    chans = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    if depth < 8 and ctype != 3 and ctype != 0:
        raise PicError('a PNG of %d bits a sample is not read' % depth)
    raw = zlib.decompress(b''.join(idat))
    bpp = max(1, chans * depth // 8)
    stride = (w * chans * depth + 7) // 8
    prev = bytearray(stride)
    rows = []
    at = 0
    for _ in range(h):
        f = raw[at]
        line = bytearray(raw[at + 1:at + 1 + stride])
        at += 1 + stride
        if f == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                left = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((left + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line)
        prev = line
    out = bytearray(w * h * 3)
    o = 0
    for line in rows:
        if depth == 16:
            line = line[0::2]
        if depth < 8:                       # grey or palette of 1, 2 or 4 bits
            per = 8 // depth
            vals = [(line[x // per] >> (8 - depth * (x % per + 1))) & ((1 << depth) - 1) for x in range(w)]
            if ctype == 0:
                vals = [v * 255 // ((1 << depth) - 1) for v in vals]
        else:
            vals = line
        for x in range(w):
            if ctype == 3:
                k = vals[x]
                r, g, b = plte[3 * k:3 * k + 3]
                a = trns[k] if trns is not None and k < len(trns) else 255
            elif ctype in (0, 4):
                r = g = b = vals[x * chans]
                a = vals[x * chans + 1] if ctype == 4 else 255
            else:
                r, g, b = vals[x * chans:x * chans + 3]
                a = vals[x * chans + 3] if ctype == 6 else 255
            if a != 255:                     # over white, as the Lisa's paper
                r = (r * a + 255 * (255 - a)) // 255
                g = (g * a + 255 * (255 - a)) // 255
                b = (b * a + 255 * (255 - a)) // 255
            out[o] = r
            out[o + 1] = g
            out[o + 2] = b
            o += 3
    return w, h, out


ZIGZAG = (0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7,
          14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39,
          46, 53, 60, 61, 54, 47, 55, 62, 63)
# COS[u][x] = C(u) / 2 * cos((2x + 1) u pi / 16)
COS = [[(math.sqrt(0.5) if u == 0 else 1.0) / 2 * math.cos((2 * x + 1) * u * math.pi / 16) for x in range(8)]
       for u in range(8)]


def idct(block):
    """8 by 8 coefficients (natural order) to 64 samples, skipping what is zero; level shift and clamp included"""
    rows = []
    for v in range(8):
        r = block[8 * v:8 * v + 8]
        nz = [(u, c) for u, c in enumerate(r) if c]
        if nz:
            g = [0.0] * 8
            for u, c in nz:
                cu = COS[u]
                for x in range(8):
                    g[x] += c * cu[x]
            rows.append((COS[v], g))
    out = [128.0] * 64
    for cv, g in rows:
        for y in range(8):
            k = cv[y]
            if k:
                base = 8 * y
                for x in range(8):
                    out[base + x] += k * g[x]
    return [0 if s < 0 else 255 if s > 255 else int(s + 0.5) for s in out]


class Huffman:
    def __init__(self, counts, symbols):
        self.table = [None] * 65536         # the next 16 bits: (length, symbol)
        code = 0
        k = 0
        for length in range(1, 17):
            for _ in range(counts[length - 1]):
                sym = symbols[k]
                k += 1
                first = code << (16 - length)
                for i in range(first, first + (1 << (16 - length))):
                    self.table[i] = (length, sym)
                code += 1
            code <<= 1


class Bits:
    """the entropy-coded bytes between markers, stuffing removed"""
    def __init__(self, data):
        self.data = data
        self.pos = 0
        self.acc = 0
        self.n = 0

    def fill(self):
        while self.n <= 24:
            b = self.data[self.pos] if self.pos < len(self.data) else 0
            self.pos += 1
            self.acc = (self.acc << 8) | b
            self.n += 8

    def peek16(self):
        if self.n < 16:
            self.fill()
        return (self.acc >> (self.n - 16)) & 0xffff

    def skip(self, k):
        self.n -= k
        self.acc &= (1 << self.n) - 1

    def get(self, k):
        if k == 0:
            return 0
        if self.n < k:
            self.fill()
        v = (self.acc >> (self.n - k)) & ((1 << k) - 1)
        self.skip(k)
        return v


def extend(v, k):
    return v - (1 << k) + 1 if k and v < (1 << (k - 1)) else v


def read_jpeg(data):
    if data[:2] != b'\xff\xd8':
        raise PicError('not a JPEG')
    qt = {}
    ht = {}
    restart = 0
    frame = None
    i = 2
    while i < len(data):
        if data[i] != 0xff:
            i += 1
            continue
        marker = data[i + 1]
        if marker in (0xd8, 0x01) or 0xd0 <= marker <= 0xd7 or marker == 0xff:
            i += 1 if marker == 0xff else 2
            continue
        length = struct.unpack('>H', data[i + 2:i + 4])[0]
        body = data[i + 4:i + 2 + length]
        if marker == 0xdb:
            p = 0
            while p < len(body):
                pq, tq = body[p] >> 4, body[p] & 15
                p += 1
                if pq:
                    vals = struct.unpack('>64H', body[p:p + 128])
                    p += 128
                else:
                    vals = body[p:p + 64]
                    p += 64
                q = [0] * 64
                for k in range(64):
                    q[ZIGZAG[k]] = vals[k]
                qt[tq] = q
        elif marker == 0xc4:
            p = 0
            while p < len(body):
                tc, th = body[p] >> 4, body[p] & 15
                counts = body[p + 1:p + 17]
                n = sum(counts)
                ht[(tc, th)] = Huffman(counts, body[p + 17:p + 17 + n])
                p += 17 + n
        elif marker == 0xdd:
            restart = struct.unpack('>H', body[:2])[0]
        elif marker in (0xc0, 0xc1):
            _, h, w, nc = struct.unpack('>BHHB', body[:6])
            comps = []
            for k in range(nc):
                cid, hv, tq = body[6 + 3 * k:9 + 3 * k]
                comps.append([cid, hv >> 4, hv & 15, tq])
            frame = (w, h, comps)
        elif 0xc2 <= marker <= 0xcf and marker not in (0xc4, 0xc8, 0xcc):
            raise PicError('a progressive or lossless JPEG: save it as a PNG (or a baseline JPEG) first')
        elif marker == 0xda:
            if frame is None:
                raise PicError('a JPEG scan before its frame')
            ns = body[0]
            sel = {body[1 + 2 * k]: (body[2 + 2 * k] >> 4, body[2 + 2 * k] & 15) for k in range(ns)}
            # the scan's bytes up to the next marker that is not a restart
            j = i + 2 + length
            segs = []
            seg = bytearray()
            while j < len(data):
                b = data[j]
                if b == 0xff:
                    m = data[j + 1]
                    if m == 0:
                        seg.append(0xff)
                        j += 2
                        continue
                    if 0xd0 <= m <= 0xd7:
                        segs.append(seg)
                        seg = bytearray()
                        j += 2
                        continue
                    if m == 0xff:
                        j += 1
                        continue
                    break
                seg.append(b)
                j += 1
            segs.append(seg)
            return decode_scan(frame, sel, qt, ht, restart, segs)
        i += 2 + length
    raise PicError('a JPEG with no scan')


def decode_scan(frame, sel, qt, ht, restart, segs):
    w, h, comps = frame
    hmax = max(c[1] for c in comps)
    vmax = max(c[2] for c in comps)
    mcux = (w + 8 * hmax - 1) // (8 * hmax)
    mcuy = (h + 8 * vmax - 1) // (8 * vmax)
    planes = []
    for cid, hs, vs, tq in comps:
        pw = mcux * hs * 8
        ph = mcuy * vs * 8
        planes.append((pw, ph, bytearray(pw * ph)))
    total = mcux * mcuy
    seg_i = 0
    bits = Bits(segs[0])
    pred = [0] * len(comps)
    for mcu in range(total):
        if restart and mcu and mcu % restart == 0:
            seg_i += 1
            bits = Bits(segs[seg_i] if seg_i < len(segs) else b'')
            pred = [0] * len(comps)
        my, mx = divmod(mcu, mcux)
        for ci, (cid, hs, vs, tq) in enumerate(comps):
            td, ta = sel[cid]
            dc_t = ht[(0, td)].table
            ac_t = ht[(1, ta)].table
            q = qt[tq]
            pw, ph, plane = planes[ci]
            for by in range(vs):
                for bx in range(hs):
                    coef = [0] * 64
                    length, s = dc_t[bits.peek16()]
                    bits.skip(length)
                    pred[ci] += extend(bits.get(s), s)
                    coef[0] = pred[ci] * q[0]
                    k = 1
                    while k < 64:
                        length, rs = ac_t[bits.peek16()]
                        bits.skip(length)
                        r, s = rs >> 4, rs & 15
                        if s == 0:
                            if r != 15:
                                break
                            k += 16
                            continue
                        k += r
                        if k > 63:
                            break
                        z = ZIGZAG[k]
                        coef[z] = extend(bits.get(s), s) * q[z]
                        k += 1
                    samples = idct(coef)
                    x0 = (mx * hs + bx) * 8
                    y0 = (my * vs + by) * 8
                    for yy in range(8):
                        at = (y0 + yy) * pw + x0
                        plane[at:at + 8] = bytes(samples[8 * yy:8 * yy + 8])
    out = bytearray(w * h * 3)
    if len(comps) == 1:
        pw, _, plane = planes[0]
        for y in range(h):
            row = plane[y * pw:y * pw + w]
            out[3 * y * w:3 * (y + 1) * w:3] = row
            out[3 * y * w + 1:3 * (y + 1) * w:3] = row
            out[3 * y * w + 2:3 * (y + 1) * w:3] = row
        return w, h, out
    (yw, _, yp), (cbw, _, cbp), (crw, _, crp) = planes[:3]
    sx = [hmax // c[1] for c in comps]
    sy = [vmax // c[2] for c in comps]
    o = 0
    for y in range(h):
        yrow = y * yw
        cbrow = (y // sy[1]) * cbw
        crrow = (y // sy[2]) * crw
        for x in range(w):
            lum = yp[yrow + x]
            cb = cbp[cbrow + x // sx[1]] - 128
            cr = crp[crrow + x // sx[2]] - 128
            r = lum + 1.402 * cr
            g = lum - 0.344136 * cb - 0.714136 * cr
            b = lum + 1.772 * cb
            out[o] = 0 if r < 0 else 255 if r > 255 else int(r + 0.5)
            out[o + 1] = 0 if g < 0 else 255 if g > 255 else int(g + 0.5)
            out[o + 2] = 0 if b < 0 else 255 if b > 255 else int(b + 0.5)
            o += 3
    return w, h, out


def read_picture(path):
    data = open(path, 'rb').read()
    if data[:2] == b'\xff\xd8':
        return read_jpeg(data)
    if data[:8] == b'\x89PNG\r\n\x1a\n':
        return read_png(data)
    if data[:2] in (b'P5', b'P6'):
        return read_ppm(data)
    raise PicError('%s: not a JPEG, PNG or binary PPM' % path)


# ---------------------------------------------------------------- making the Lisa's picture

def fit(w, h, want_w, want_h):
    """the Lisa's size for a picture of w by h square pixels: in proportion, within want_w by want_h"""
    rows = h / LISA_TALL
    scale = min(want_w / w, want_h / rows, 1.0 if want_w == MAX_W and want_h == MAX_H else 1e9)
    return max(1, int(w * scale + 0.5)), max(1, int(rows * scale + 0.5))


def resize(w, h, rgb, nw, nh):
    """box-filtered (every source pixel counted by how much of it each new pixel covers)"""
    out = bytearray(nw * nh * 3)
    xs = []
    for x in range(nw):
        a = x * w / nw
        b = (x + 1) * w / nw
        parts = []
        k = int(a)
        while k < b and k < w:
            lo = max(a, k)
            hi = min(b, k + 1)
            if hi > lo:
                parts.append((k * 3, hi - lo))
            k += 1
        xs.append(parts)
    colsum = [0.0] * (w * 3)
    o = 0
    for y in range(nh):
        a = y * h / nh
        b = (y + 1) * h / nh
        for i in range(w * 3):
            colsum[i] = 0.0
        k = int(a)
        while k < b and k < h:
            wt = min(b, k + 1) - max(a, k)
            if wt > 0:
                row = rgb[k * w * 3:(k + 1) * w * 3]
                for i in range(w * 3):
                    colsum[i] += row[i] * wt
            k += 1
        area_y = b - a
        for parts in xs:
            r = g = bl = 0.0
            tw = 0.0
            for at, wt in parts:
                r += colsum[at] * wt
                g += colsum[at + 1] * wt
                bl += colsum[at + 2] * wt
                tw += wt
            d = tw * area_y
            out[o] = min(255, int(r / d + 0.5))
            out[o + 1] = min(255, int(g / d + 0.5))
            out[o + 2] = min(255, int(bl / d + 0.5))
            o += 3
    return out


def median_cut(rgb, k):
    """k colours for the picture: boxes over its colours (5 bits a channel), split where they hold most"""
    hist = {}
    for i in range(0, len(rgb), 3):
        key = (rgb[i] >> 3) << 10 | (rgb[i + 1] >> 3) << 5 | rgb[i + 2] >> 3
        e = hist.get(key)
        if e is None:
            hist[key] = [1, rgb[i], rgb[i + 1], rgb[i + 2]]
        else:
            e[0] += 1
            e[1] += rgb[i]
            e[2] += rgb[i + 1]
            e[3] += rgb[i + 2]
    points = [(e[1] / e[0], e[2] / e[0], e[3] / e[0], e[0]) for e in hist.values()]
    boxes = [points]

    def score(box):
        if len(box) < 2:
            return -1
        n = sum(p[3] for p in box)
        spread = max(max(p[c] for p in box) - min(p[c] for p in box) for c in range(3))
        return spread * spread * n

    while len(boxes) < k:
        best = max(range(len(boxes)), key=lambda i: score(boxes[i]))
        box = boxes[best]
        if score(box) <= 0:
            break
        axis = max(range(3), key=lambda c: max(p[c] for p in box) - min(p[c] for p in box))
        box.sort(key=lambda p: p[axis])
        half = sum(p[3] for p in box) / 2
        run = 0
        cut = 1
        for i, p in enumerate(box):
            run += p[3]
            if run >= half:
                cut = max(1, min(len(box) - 1, i + 1))
                break
        boxes[best:best + 1] = [box[:cut], box[cut:]]
    pal = []
    for box in boxes:
        n = sum(p[3] for p in box)
        pal.append(tuple(int(sum(p[c] * p[3] for p in box) / n + 0.5) for c in range(3)))
    return pal, points


def nearest_table(full):
    """for every colour at 5 bits a channel, the nearest of the 256 (weighted for the eye: 3 red, 4 green, 2 blue)"""
    table = bytearray(32768)
    cands = [(i, c[0], c[1], c[2]) for i, c in enumerate(full)]
    for key in range(32768):
        r = ((key >> 10) << 3) + 4
        g = (((key >> 5) & 31) << 3) + 4
        b = ((key & 31) << 3) + 4
        best = 0
        bd = 1 << 30
        for i, pr, pg, pb in cands:
            d = 3 * (pr - r) ** 2 + 4 * (pg - g) ** 2 + 2 * (pb - b) ** 2
            if d < bd:
                bd = d
                best = i
        table[key] = best
    return table


def palette_for(rgb):
    own, points = median_cut(rgb, OWN)
    while len(own) < OWN:
        own.append((0, 0, 0))
    fixed = [((c >> 16) & 255, (c >> 8) & 255, c & 255) for c in FIXED]
    full = fixed + own
    # one round of k-means over the picture's colours: each of its own moves to the middle of what it is nearest to
    table = nearest_table(full)
    sums = [[0, 0.0, 0.0, 0.0] for _ in range(256)]
    for r, g, b, n in points:
        k = table[(int(r) >> 3) << 10 | (int(g) >> 3) << 5 | int(b) >> 3]
        s = sums[k]
        s[0] += n
        s[1] += r * n
        s[2] += g * n
        s[3] += b * n
    for i in range(FIRST, 256):
        s = sums[i]
        if s[0]:
            full[i] = (int(s[1] / s[0] + 0.5), int(s[2] / s[0] + 0.5), int(s[3] / s[0] + 0.5))
    # the least used last (232 to 255 are the colours other tools borrow, docs/28 section 94)
    order = sorted(range(FIRST, 256), key=lambda i: -sums[i][0])
    full = full[:FIRST] + [full[i] for i in order]
    return full, nearest_table(full)


def dither_colour(w, h, rgb, full, table):
    """Floyd-Steinberg, back and forth along the rows"""
    out = bytearray(w * h)
    err = [[0.0] * ((w + 2) * 3) for _ in range(2)]
    for y in range(h):
        cur = err[y & 1]
        nxt = err[(y + 1) & 1]
        for i in range(len(nxt)):
            nxt[i] = 0.0
        if y & 1:
            xs = range(w - 1, -1, -1)
            step = -1
        else:
            xs = range(w)
            step = 1
        base = y * w * 3
        for x in xs:
            e = (x + 1) * 3
            r = rgb[base + 3 * x] + cur[e]
            g = rgb[base + 3 * x + 1] + cur[e + 1]
            b = rgb[base + 3 * x + 2] + cur[e + 2]
            ri = 0 if r < 0 else 255 if r > 255 else int(r)
            gi = 0 if g < 0 else 255 if g > 255 else int(g)
            bi = 0 if b < 0 else 255 if b > 255 else int(b)
            k = table[(ri >> 3) << 10 | (gi >> 3) << 5 | bi >> 3]
            out[y * w + x] = k
            pr, pg, pb = full[k]
            er, eg, eb = r - pr, g - pg, b - pb
            f = e + 3 * step
            cur[f] += er * 0.4375
            cur[f + 1] += eg * 0.4375
            cur[f + 2] += eb * 0.4375
            bk = e - 3 * step
            nxt[bk] += er * 0.1875
            nxt[bk + 1] += eg * 0.1875
            nxt[bk + 2] += eb * 0.1875
            nxt[e] += er * 0.3125
            nxt[e + 1] += eg * 0.3125
            nxt[e + 2] += eb * 0.3125
            nxt[f] += er * 0.0625
            nxt[f + 1] += eg * 0.0625
            nxt[f + 2] += eb * 0.0625
    return out


def luma(rgb, i):
    """the eye's brightness, darkened along a curve of 1.5: Atkinson's dither drops a quarter of the error and
    leaves light tones white, and a face lost its features without it (28 December 2026, three curves compared)"""
    v = (0.299 * rgb[i] + 0.587 * rgb[i + 1] + 0.114 * rgb[i + 2]) / 255
    return 255 * v ** 1.5


def dither_bw(w, h, rgb):
    """Atkinson's: an eighth of the error to six neighbours, three quarters of it passed on; 1 is black"""
    row_bytes = ((w + 15) // 16) * 2
    bits = bytearray(row_bytes * h)
    lum = [[0.0] * (w + 4) for _ in range(3)]
    for k in range(min(3, h)):
        for x in range(w):
            i = (k * w + x) * 3
            lum[k][x + 2] = luma(rgb, i)
    for y in range(h):
        a, b, c = lum[y % 3], lum[(y + 1) % 3], lum[(y + 2) % 3]
        for x in range(w):
            old = a[x + 2]
            new = 255.0 if old >= 128 else 0.0
            if new == 0.0:
                bits[y * row_bytes + (x >> 3)] |= 0x80 >> (x & 7)
            e = (old - new) / 8
            a[x + 3] += e
            a[x + 4] += e
            b[x + 1] += e
            b[x + 2] += e
            b[x + 3] += e
            c[x + 2] += e
        if y + 3 < h:                               # the row three down into a's place
            for x in range(w):
                i = ((y + 3) * w + x) * 3
                a[x + 2] = luma(rgb, i)
            a[0] = a[1] = a[w + 2] = a[w + 3] = 0.0
        else:
            for x in range(w + 4):
                a[x] = 0.0
    return row_bytes, bits


def write_pic(path, title, w, h, full, colours, row_bytes, bits):
    head = bytearray(HEADER)
    head[0:4] = b'A68P'
    struct.pack_into('>HHHHHH', head, 4, 1, w, h, row_bytes, FIRST, OWN)
    t = title.encode('ascii', 'replace')[:31]
    head[16] = len(t)
    head[17:17 + len(t)] = t
    struct.pack_into('>H', head, 48, len(set(colours)))
    for i in range(OWN):
        head[64 + 3 * i:67 + 3 * i] = bytes(full[FIRST + i])
    with open(path, 'wb') as f:
        f.write(head)
        f.write(bits)
        f.write(colours)


def read_pic(path):
    data = open(path, 'rb').read()
    if data[:4] != b'A68P':
        raise PicError('%s: not a picture made by mkpic.py' % path)
    version, w, h, row_bytes, first, count = struct.unpack('>HHHHHH', data[4:16])
    title = data[17:17 + data[16]].decode('ascii', 'replace')
    used = struct.unpack('>H', data[48:50])[0]
    full = [((c >> 16) & 255, (c >> 8) & 255, c & 255) for c in FIXED]
    full += [tuple(data[64 + 3 * i:67 + 3 * i]) for i in range(count)]
    bits = data[HEADER:HEADER + row_bytes * h]
    colours = data[HEADER + row_bytes * h:HEADER + row_bytes * h + w * h]
    whole = len(data) == HEADER + row_bytes * h + w * h
    return dict(version=version, w=w, h=h, row_bytes=row_bytes, first=first, count=count, title=title,
                used=used, full=full, bits=bits, colours=colours, whole=whole, size=len(data))


def make(src, out, title=None, want_w=MAX_W, want_h=MAX_H, rgb_in=None):
    if rgb_in is None:
        sw, sh, rgb = read_picture(src)
    else:
        sw, sh, rgb = rgb_in
    w, h = fit(sw, sh, want_w, want_h)
    print('mkpic: %s, %d by %d, made %d by %d for the Lisa' % (os.path.basename(src), sw, sh, w, h))
    small = resize(sw, sh, rgb, w, h)
    full, table = palette_for(small)
    colours = dither_colour(w, h, small, full, table)
    row_bytes, bits = dither_bw(w, h, small)
    if title is None:
        title = os.path.splitext(os.path.basename(src))[0]
    write_pic(out, title, w, h, full, colours, row_bytes, bits)
    print('mkpic: %s: %d colours of 256, %d bytes' % (out, len(set(colours)), os.path.getsize(out)))


def sample_rgb():
    """our own picture: hue across, from white at the top through the full colour to black at the foot, and a
    grey ramp along the bottom"""
    w, h = 720, 540
    rgb = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            hue = x / w * 6
            i = int(hue)
            f = hue - i
            r, g, b = ((1, f, 0), (1 - f, 1, 0), (0, 1, f), (0, 1 - f, 1), (f, 0, 1), (1, 0, 1 - f))[i % 6]
            if y >= h - 60:
                r = g = b = x / (w - 1)
            else:
                t = y / (h - 61)
                if t < 0.5:
                    m = t * 2
                    r, g, b = 1 - m * (1 - r), 1 - m * (1 - g), 1 - m * (1 - b)
                else:
                    m = (1 - t) * 2
                    r, g, b = r * m, g * m, b * m
            o = (y * w + x) * 3
            rgb[o] = int(r * 255 + 0.5)
            rgb[o + 1] = int(g * 255 + 0.5)
            rgb[o + 2] = int(b * 255 + 0.5)
    return w, h, rgb


def show(src, out, bw=False):
    """what the Lisa shows, with each row drawn half as tall again (square pixels), as a PPM"""
    p = read_pic(src)
    w, h = p['w'], p['h']
    rows = []
    for y in range(h):
        line = bytearray(w * 3)
        for x in range(w):
            if bw:
                v = 0 if p['bits'][y * p['row_bytes'] + (x >> 3)] & (0x80 >> (x & 7)) else 255
                line[3 * x:3 * x + 3] = bytes((v, v, v))
            else:
                line[3 * x:3 * x + 3] = bytes(p['full'][p['colours'][y * w + x]])
        rows.append(line)
    oh = h * 3 // 2
    with open(out, 'wb') as f:
        f.write(b'P6\n%d %d\n255\n' % (w, oh))
        for y in range(oh):
            f.write(rows[y * 2 // 3])


def main(argv):
    if len(argv) < 2:
        print(__doc__.split('\n\n')[3])
        return 2
    cmd = argv[1]
    try:
        if (cmd == 'make' and len(argv) >= 4) or (cmd == 'sample' and len(argv) >= 3):
            title = None
            want_w, want_h = (MAX_W, MAX_H) if cmd == 'make' else (600, 280)
            rest = argv[4:] if cmd == 'make' else argv[3:]
            while rest:
                if rest[0] == '--title' and len(rest) > 1 and cmd == 'make':
                    title = rest[1]
                elif rest[0] == '--width' and len(rest) > 1:
                    want_w = int(rest[1])
                elif rest[0] == '--height' and len(rest) > 1:
                    want_h = int(rest[1])
                else:
                    raise PicError('make IN OUT [--title T] [--width W] [--height H], or sample OUT [--width W] [--height H]')
                rest = rest[2:]
            if not (16 <= want_w <= 2048 and 8 <= want_h <= 1536):
                raise PicError('--width is 16 to 2048, --height 8 to 1536')
            if cmd == 'make':
                make(argv[2], argv[3], title, want_w, want_h)
            else:
                make('Colours', argv[2], 'Every Colour', want_w, want_h, sample_rgb())
        elif cmd == 'show' and len(argv) >= 4:
            show(argv[2], argv[3], '--bw' in argv[4:])
        elif cmd == 'check' and len(argv) == 3:
            p = read_pic(argv[2])
            print('%s: "%s", %d by %d, %d colours of 256, %d bytes%s' % (
                argv[2], p['title'], p['w'], p['h'], p['used'], p['size'], '' if p['whole'] else ', CUT SHORT'))
            return 0 if p['whole'] else 1
        else:
            print(__doc__.split('\n\n')[3])
            return 2
    except PicError as e:
        print('mkpic: %s' % e, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
