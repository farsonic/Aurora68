#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""mksnd.py - sounds for Aurora68 Sound (tool 78, tools/lisa/a68snd) and the Lisa's sound card.

Backstory (28 December 2026). The owner asked "Can we create a sound card for the Lisa so we can play audio", then
"Could adapt the one for the SE we have?" and "This would need to be seen as an expansion card". The card
(emu68/src/lisa/lisa_board.h, level 15, LISA_CALL_SOUND) sits in one of the Lisa's slots and hands what a Lisa
program gives it to the Pi, which decodes it on its own core as the SE's sound card decodes Aurora68 Play's
streams (emu68/src/psmac/psmac_audio.c and psmac_codec.h): MPEG audio (MP3), FLAC, Ogg Vorbis and PCM. The Lisa
does none of the decoding; it only reads the file and passes its bytes on. This tool prepares a file for that, on
the PC, so that the Lisa program needs to know nothing of the formats: a header of 512 bytes says what the bytes
are, and the bytes after it are the ones the card is to be given, in order:

  - WAV (RIFF, PCM or WAVE_FORMAT_EXTENSIBLE PCM; 8, 16 or 24 bits): the samples of its data chunk;
  - AIFF and AIFF-C (not compressed, or 'sowt'): the samples of its SSND chunk;
  - MP3 (MPEG audio, layers I to III): the frames, without an ID3v2 tag at the start or an ID3v1 tag at the end;
  - FLAC: "fLaC" and the STREAMINFO block alone, marked the last, then the frames (as psmac_codec.h asks: the
    other blocks, a cover picture of megabytes among them, are left out);
  - Ogg Vorbis: the whole file.

Apple Lossless (.m4a) is not taken: its packets are found from tables in its MP4 container, which the Mac's player
reads itself; convert it to FLAC. The title is the file's own (ID3 TIT2, a FLAC or Vorbis TITLE comment) or its
name, cut to 31 characters of plain ASCII.

PCM is played as it is stored, so a CD-quality WAV is 176 KB a second for the Lisa to read from its disk; MP3,
FLAC and Ogg are smaller and are the better choice for music.

  mksnd.py make IN OUT [--title T]   one sound
  mksnd.py sample OUT                a sound of our own: a short chime (22,050 Hz, mono, 16 bits)
  mksnd.py check IN                  the header, and whether the file is whole

The file ('A68S', version 1, big-endian like the Lisa):
  0  'A68S'                 16  rate, in Hz (a long; 0: the decoder finds it)
  4  version (1)            20  the bytes after the header (a long)
  6  format: 1 MPEG         24  the length in milliseconds (a long; 0 not known)
     2 PCM, 3 FLAC, 4 Ogg   28  title, a Pascal string in 32 bytes
  8  channels               60  0 to the end of the header
 10  bits a sample (PCM)   512  the bytes for the card
 12  flags: 1 little-endian samples, 2 unsigned 8-bit samples (PCM)
 14  0
"""

import math
import os
import struct
import sys

MAGIC = b'A68S'
VERSION = 1
HEADER = 512
MPEG, PCM, FLAC, OGG = 1, 2, 3, 4
LE, UNSIGNED = 1, 2
FORMATS = {MPEG: 'MPEG audio', PCM: 'PCM', FLAC: 'FLAC', OGG: 'Ogg Vorbis'}


class SndError(Exception):
    pass


def plain(text):
    out = ''.join(c if 32 <= ord(c) < 127 else '?' for c in text).strip()
    return out[:31]


# ---------------------------------------------------------------- the formats

def read_wav(data):
    if len(data) < 12 or data[0:4] != b'RIFF' or data[8:12] != b'WAVE':
        return None
    fmt = None
    pcm = None
    p = 12
    while p + 8 <= len(data):
        cid, size = data[p:p + 4], struct.unpack('<I', data[p + 4:p + 8])[0]
        body = data[p + 8:p + 8 + size]
        if cid == b'fmt ':
            fmt = body
        elif cid == b'data':
            pcm = body
        p += 8 + size + (size & 1)
    if fmt is None or pcm is None or len(fmt) < 16:
        raise SndError('a WAV file without its fmt or data chunk')
    tag, channels, rate, _, _, bits = struct.unpack('<HHIIHH', fmt[:16])
    if tag == 0xfffe and len(fmt) >= 26:
        tag = struct.unpack('<H', fmt[24:26])[0]       # WAVE_FORMAT_EXTENSIBLE: the sub-format's first word
    if tag != 1:
        raise SndError('a WAV file that is not PCM (format %d): save it as PCM, or as MP3 or FLAC' % tag)
    if bits not in (8, 16, 24):
        raise SndError('a WAV file of %d bits a sample: 8, 16 or 24 are played' % bits)
    frame = channels * bits // 8
    pcm = pcm[:len(pcm) - len(pcm) % frame]
    flags = LE | (UNSIGNED if bits == 8 else 0)
    ms = len(pcm) // frame * 1000 // rate if rate else 0
    return dict(format=PCM, channels=channels, bits=bits, flags=flags, rate=rate, ms=ms, body=pcm)


def extended(b):
    """an IEEE 754 80-bit extended number (AIFF's sample rate)"""
    exp, mant = struct.unpack('>HQ', b[:10])
    if mant == 0:
        return 0
    sign = -1 if exp & 0x8000 else 1
    return sign * mant * 2.0 ** ((exp & 0x7fff) - 16383 - 63)


def read_aiff(data):
    if len(data) < 12 or data[0:4] != b'FORM' or data[8:12] not in (b'AIFF', b'AIFC'):
        return None
    aifc = data[8:12] == b'AIFC'
    comm = None
    ssnd = None
    name = None
    p = 12
    while p + 8 <= len(data):
        cid, size = data[p:p + 4], struct.unpack('>I', data[p + 4:p + 8])[0]
        body = data[p + 8:p + 8 + size]
        if cid == b'COMM':
            comm = body
        elif cid == b'SSND':
            ssnd = body
        elif cid == b'NAME':
            name = body.decode('latin-1', 'replace')
        p += 8 + size + (size & 1)
    if comm is None or ssnd is None or len(comm) < 18 or len(ssnd) < 8:
        raise SndError('an AIFF file without its COMM or SSND chunk')
    channels, frames, bits = struct.unpack('>hIh', comm[:8])
    rate = int(round(extended(comm[8:18])))
    flags = 0
    if aifc and len(comm) >= 22:
        kind = comm[18:22]
        if kind == b'sowt':
            flags = LE
        elif kind not in (b'NONE', b'twos'):
            raise SndError("a compressed AIFF-C file ('%s'): save it as plain AIFF, or as MP3 or FLAC"
                           % kind.decode('latin-1'))
    if bits not in (8, 16, 24):
        raise SndError('an AIFF file of %d bits a sample: 8, 16 or 24 are played' % bits)
    offset = struct.unpack('>I', ssnd[:4])[0]
    frame = channels * bits // 8
    pcm = ssnd[8 + offset:8 + offset + frames * frame]
    ms = len(pcm) // frame * 1000 // rate if rate else 0
    r = dict(format=PCM, channels=channels, bits=bits, flags=flags, rate=rate, ms=ms, body=pcm)
    if name:
        r['title'] = name
    return r


MPEG_RATES = {3: (44100, 48000, 32000), 2: (22050, 24000, 16000), 0: (11025, 12000, 8000)}
MPEG_KBPS = {
    (3, 1): (0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448),
    (3, 2): (0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384),
    (3, 3): (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320),
    (2, 1): (0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256),
    (2, 2): (0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160),
}


def mpeg_header(b):
    """an MPEG audio frame header's version, layer, rate, channels and kbit/s, or None"""
    if len(b) < 4 or b[0] != 0xff or (b[1] & 0xe0) != 0xe0:
        return None
    version = (b[1] >> 3) & 3
    layer = 4 - ((b[1] >> 1) & 3)
    rate_i = (b[2] >> 2) & 3
    kbps_i = b[2] >> 4
    if version == 1 or layer == 4 or rate_i == 3 or kbps_i in (0, 15):
        return None
    table = MPEG_KBPS[(3, layer)] if version == 3 else MPEG_KBPS[(2, 1 if layer == 1 else 2)]
    return dict(version=version, layer=layer, rate=MPEG_RATES[version][rate_i],
                channels=1 if (b[3] >> 6) == 3 else 2, kbps=table[kbps_i])


def id3_title(tag):
    """TIT2 from an ID3v2.3 or 2.4 tag's frames"""
    major = tag[3]
    p = 10
    while p + 10 <= len(tag):
        fid = tag[p:p + 4]
        if fid[0] == 0:
            break
        size = struct.unpack('>I', tag[p + 4:p + 8])[0]
        if major == 4:
            size = (size & 0x7f) | (size >> 8 & 0x7f) << 7 | (size >> 16 & 0x7f) << 14 | (size >> 24 & 0x7f) << 21
        body = tag[p + 10:p + 10 + size]
        if fid == b'TIT2' and body:
            enc, text = body[0], body[1:]
            codec = {0: 'latin-1', 1: 'utf-16', 2: 'utf-16-be', 3: 'utf-8'}.get(enc, 'latin-1')
            return text.decode(codec, 'replace').rstrip('\x00')
        p += 10 + size
    return None


def read_mp3(data):
    start = 0
    title = None
    if data[:3] == b'ID3' and len(data) >= 10:
        size = (data[6] & 0x7f) << 21 | (data[7] & 0x7f) << 14 | (data[8] & 0x7f) << 7 | (data[9] & 0x7f)
        start = 10 + size + (10 if data[5] & 0x10 else 0)
        if data[3] in (3, 4):
            title = id3_title(data[:start])
    end = len(data)
    if end - start >= 128 and data[end - 128:end - 125] == b'TAG':
        if not title:
            title = data[end - 125:end - 95].decode('latin-1', 'replace').rstrip('\x00 ')
        end -= 128
    first = None
    for p in range(start, min(end, start + 65536) - 3):
        first = mpeg_header(data[p:p + 4])
        if first:
            start = p
            break
    if not first:
        return None
    body = data[start:end]
    ms = len(body) * 8 // first['kbps'] if first['kbps'] else 0    # a constant rate's; a variable one has a Xing
    spf = 384 if first['layer'] == 1 else 1152 if first['layer'] == 2 or first['version'] == 3 else 576
    for tag in (b'Xing', b'Info'):
        k = body.find(tag, 4, 64)
        if k > 0 and len(body) >= k + 12 and body[k + 7] & 1:
            ms = struct.unpack('>I', body[k + 8:k + 12])[0] * spf * 1000 // first['rate']
            break
    r = dict(format=MPEG, channels=first['channels'], bits=0, flags=0, rate=first['rate'], ms=ms, body=body)
    if title:
        r['title'] = title
    return r


def vorbis_title(comment):
    """TITLE= from a Vorbis comment block (FLAC's, or an Ogg's second header without its framing)"""
    try:
        n = struct.unpack('<I', comment[:4])[0]
        p = 4 + n
        count = struct.unpack('<I', comment[p:p + 4])[0]
        p += 4
        for _ in range(count):
            m = struct.unpack('<I', comment[p:p + 4])[0]
            entry = comment[p + 4:p + 4 + m].decode('utf-8', 'replace')
            p += 4 + m
            if entry[:6].upper() == 'TITLE=':
                return entry[6:]
    except (struct.error, IndexError):
        pass
    return None


def read_flac(data):
    if data[:4] != b'fLaC':
        return None
    p = 4
    info = None
    title = None
    last = False
    while not last and p + 4 <= len(data):
        last = bool(data[p] & 0x80)
        kind = data[p] & 0x7f
        size = int.from_bytes(data[p + 1:p + 4], 'big')
        body = data[p + 4:p + 4 + size]
        if kind == 0:
            info = body
        elif kind == 4:
            title = vorbis_title(body)
        p += 4 + size
    if info is None or len(info) < 18:
        raise SndError('a FLAC file without its STREAMINFO block')
    bits = int.from_bytes(info[10:18], 'big')
    rate = bits >> 44
    channels = ((bits >> 41) & 7) + 1
    sample_bits = ((bits >> 36) & 31) + 1
    samples = bits & ((1 << 36) - 1)
    ms = samples * 1000 // rate if rate else 0
    body = b'fLaC' + bytes([0x80]) + len(info).to_bytes(3, 'big') + info + data[p:]
    r = dict(format=FLAC, channels=channels, bits=sample_bits, flags=0, rate=rate, ms=ms, body=body)
    if title:
        r['title'] = title
    return r


def read_ogg(data):
    if data[:4] != b'OggS':
        return None
    p = 0
    rate = 0
    channels = 0
    title = None
    last_granule = 0
    packets = b''
    seen = 0
    while p + 27 <= len(data) and data[p:p + 4] == b'OggS':
        granule = struct.unpack('<q', data[p + 6:p + 14])[0]
        nseg = data[p + 26]
        lace = data[p + 27:p + 27 + nseg]
        size = sum(lace)
        body = data[p + 27 + nseg:p + 27 + nseg + size]
        if seen < 3:
            packets += body
            seen += 1
        if granule > 0:
            last_granule = granule
        p += 27 + nseg + size
    k = packets.find(b'\x01vorbis')
    if k < 0:
        raise SndError('an Ogg file that is not Vorbis (Opus and others are not played)')
    channels = packets[k + 11]
    rate = struct.unpack('<I', packets[k + 12:k + 16])[0]
    c = packets.find(b'\x03vorbis')
    if c >= 0:
        title = vorbis_title(packets[c + 7:])
    ms = last_granule * 1000 // rate if rate else 0
    r = dict(format=OGG, channels=channels, bits=0, flags=0, rate=rate, ms=ms, body=data)
    if title:
        r['title'] = title
    return r


def read_sound(path):
    with open(path, 'rb') as f:
        data = f.read()
    if data[4:8] == b'ftyp':
        raise SndError('an MP4 or .m4a file: convert it to FLAC (ffmpeg -i IN.m4a OUT.flac), or to MP3')
    for reader in (read_wav, read_aiff, read_flac, read_ogg, read_mp3):
        r = reader(data)
        if r is not None:
            if not r.get('title'):
                r['title'] = os.path.splitext(os.path.basename(path))[0]
            return r
    raise SndError('not a sound file this tool reads (WAV, AIFF, MP3, FLAC or Ogg Vorbis)')


# ---------------------------------------------------------------- the file

def pack(r, title=None):
    t = plain(title if title else r['title']).encode('ascii')
    head = bytearray(HEADER)
    head[0:4] = MAGIC
    struct.pack_into('>HHHHHH', head, 4, VERSION, r['format'], r['channels'], r['bits'], r['flags'], 0)
    struct.pack_into('>III', head, 16, r['rate'], len(r['body']), r['ms'])
    head[28] = len(t)
    head[29:29 + len(t)] = t
    return bytes(head) + r['body']


def unpack(data):
    if len(data) < HEADER or data[:4] != MAGIC:
        raise SndError('not an Aurora68 sound file')
    version, fmt, channels, bits, flags, _ = struct.unpack('>HHHHHH', data[4:16])
    rate, n, ms = struct.unpack('>III', data[16:28])
    title = data[29:29 + min(data[28], 31)].decode('ascii', 'replace')
    return dict(version=version, format=fmt, channels=channels, bits=bits, flags=flags, rate=rate, bytes=n, ms=ms,
                title=title, whole=len(data) == HEADER + n)


# ---------------------------------------------------------------- a sound of our own

def sample():
    """a chime of our own: a bell's notes rising over four chords, then one held, 22,050 Hz, mono, 16 bits"""
    rate = 22050
    beat = 0.25
    tune = [(60, 64, 67, 72), (57, 60, 64, 69), (53, 57, 60, 65), (55, 59, 62, 67)]
    notes = []
    t = 0.0
    for chord in tune:
        for n in chord:
            notes.append((t, n, 1.2, 0.30))
            t += beat
    for n in (60, 64, 67, 72, 76):
        notes.append((t, n, 3.0, 0.22))
    length = t + 3.2
    out = [0.0] * int(length * rate)
    partials = ((1.0, 1.0, 1.0), (2.0, 0.45, 1.6), (3.01, 0.22, 2.4), (4.17, 0.12, 3.5), (5.43, 0.06, 4.6))
    for start, midi, ring, level in notes:
        f = 440.0 * 2 ** ((midi - 69) / 12)
        s0 = int(start * rate)
        span = int(ring * rate)
        for i in range(span):
            if s0 + i >= len(out):
                break
            x = i / rate
            attack = min(1.0, x / 0.004)
            v = 0.0
            for mult, amp, decay in partials:
                v += amp * math.exp(-x * decay * 1.8 / ring) * math.sin(2 * math.pi * f * mult * x)
            out[s0 + i] += level * attack * v
    peak = max(abs(v) for v in out) or 1.0
    pcm = bytearray()
    for v in out:
        pcm += struct.pack('>h', int(v / peak * 26000))
    return dict(format=PCM, channels=1, bits=16, flags=0, rate=rate, ms=len(out) * 1000 // rate, body=bytes(pcm),
                title='Aurora68 Chime')


# ---------------------------------------------------------------- the command

def main(argv):
    if len(argv) >= 3 and argv[0] == 'make':
        title = None
        if '--title' in argv:
            k = argv.index('--title')
            title = argv[k + 1]
            del argv[k:k + 2]
        r = read_sound(argv[1])
        data = pack(r, title)
        with open(argv[2], 'wb') as f:
            f.write(data)
        print('%s: %s, %d Hz, %d channel%s, %d bytes, %d.%d s, "%s"' % (argv[2], FORMATS[r['format']], r['rate'],
              r['channels'], 's' if r['channels'] != 1 else '', len(r['body']), r['ms'] // 1000, r['ms'] // 100 % 10,
              plain(title if title else r['title'])))
        return 0
    if len(argv) == 2 and argv[0] == 'sample':
        r = sample()
        with open(argv[1], 'wb') as f:
            f.write(pack(r))
        print('%s: the sample, %d bytes, %d.%d s' % (argv[1], len(r['body']), r['ms'] // 1000, r['ms'] // 100 % 10))
        return 0
    if len(argv) == 2 and argv[0] == 'check':
        with open(argv[1], 'rb') as f:
            h = unpack(f.read())
        print('%s: version %d, %s, %d Hz, %d channels, %d bits, flags %d, %d bytes, %d ms, "%s"%s' % (argv[1],
              h['version'], FORMATS.get(h['format'], '?'), h['rate'], h['channels'], h['bits'], h['flags'], h['bytes'],
              h['ms'], h['title'], '' if h['whole'] else ': NOT WHOLE'))
        return 0 if h['whole'] else 1
    print(__doc__.split('\n\n')[-2], file=sys.stderr)
    return 2


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except (SndError, OSError) as e:
        print('mksnd: %s' % e, file=sys.stderr)
        sys.exit(1)
