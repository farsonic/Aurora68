#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisatext.py - converts between a host's text files and the Lisa Workshop's .TEXT files, the second piece of the
# one-command build (docs/29-lisa-source.md, section 3).
#
# Backstory (14 December 2026). Written for this project from what the Workshop's own sample files show (the
# .TEXT files on its ninth disk); nothing here is taken from Apple's source, LisaEm or the community build. A
# .TEXT file, like the UCSD Pascal text files it descends from, is:
#  - a 1,024-byte header, which the Workshop's editor fills with its own state; a zero header is what a new
#    file starts with;
#  - pages of 1,024 bytes, each holding whole lines and padded with NULs; no line crosses a page;
#  - each line ends with a carriage return; its leading spaces may be packed as DLE ($10) and a byte of 32 plus
#    their count.
# Characters above 127 are the Lisa's, which match Mac OS Roman; a host file is read as UTF-8 and written back
# the same way. A tab is kept as a tab.
#
#   lisatext.py to-lisa IN OUT          a host text file to a .TEXT file
#   lisatext.py to-lisa --bytes IN OUT  the same for a file already in the Lisa's own characters, one byte each,
#                                       as the Lisa OS source release has them (its last byte, $FF, is dropped)
#   lisatext.py from-lisa IN OUT        a .TEXT file to a host text file
#   lisatext.py check FILE...           each .TEXT file read and written again: the same lines, and how many
#                                       came out byte for byte the same
import sys

HEADER = 1024
PAGE = 1024
DLE = 0x10
CR = 0x0D
MAX_INDENT = 255 - 32


class TextError(Exception):
    pass


def from_lisa(data):
    """The lines of a .TEXT file, as str, without line ends."""
    if len(data) < HEADER or len(data) % PAGE:
        raise TextError('not a .TEXT file: %d bytes, not a header and whole 1,024-byte pages' % len(data))
    lines = []
    for start in range(HEADER, len(data), PAGE):
        page = data[start:start + PAGE]
        i = 0
        line = bytearray()
        while i < PAGE and page[i] != 0:
            c = page[i]
            if c == DLE and i + 1 < PAGE:
                line += b' ' * max(page[i + 1] - 32, 0)
                i += 2
                continue
            if c == CR:
                lines.append(line.decode('mac_roman'))
                line = bytearray()
            else:
                line.append(c)
            i += 1
        if line:
            raise TextError('a line runs off the end of page %d' % ((start - HEADER) // PAGE))
    return lines


def encode_line(line, pack=True):
    raw = line.encode('mac_roman')
    if CR in raw or 0 in raw:
        raise TextError('a line holds a carriage return or a NUL')
    indent = len(raw) - len(raw.lstrip(b' '))
    if pack and indent >= 2:
        n = min(indent, MAX_INDENT)
        return bytes([DLE, 32 + n]) + raw[n:] + bytes([CR])
    return raw + bytes([CR])


def to_lisa(lines, header=None, pack=True):
    """A .TEXT file from lines of str (no line ends)."""
    out = bytearray(header if header is not None else bytes(HEADER))
    if len(out) != HEADER:
        raise TextError('the header must be 1,024 bytes')
    page = bytearray()
    for number, line in enumerate(lines, 1):
        coded = encode_line(line, pack)
        if len(coded) > PAGE - 1:
            raise TextError('line %d is %d bytes; a .TEXT line holds at most %d' % (number, len(coded), PAGE - 1))
        if len(page) + len(coded) > PAGE - 1:
            out += page + bytes(PAGE - len(page))
            page = bytearray()
        page += coded
    if page or len(out) == HEADER:
        out += page + bytes(PAGE - len(page))
    return bytes(out)


def host_lines(text):
    text = text.replace('\r\n', '\n').replace('\r', '\n')
    lines = text.split('\n')
    if lines and lines[-1] == '':
        lines.pop()
    return lines


def main(argv):
    if len(argv) == 5 and argv[1] == 'to-lisa' and argv[2] == '--bytes':
        with open(argv[3], 'rb') as f:
            data = f.read()
        if data.endswith(b'\xff'):
            data = data[:-1]
        with open(argv[4], 'wb') as f:
            f.write(to_lisa(host_lines(data.decode('mac_roman'))))
        return 0
    if len(argv) == 4 and argv[1] == 'to-lisa':
        with open(argv[2], encoding='utf-8') as f:
            lines = host_lines(f.read())
        with open(argv[3], 'wb') as f:
            f.write(to_lisa(lines))
        return 0
    if len(argv) == 4 and argv[1] == 'from-lisa':
        with open(argv[2], 'rb') as f:
            lines = from_lisa(f.read())
        with open(argv[3], 'w', encoding='utf-8') as f:
            f.write(''.join(line + '\n' for line in lines))
        return 0
    if len(argv) >= 3 and argv[1] == 'check':
        failed = same = 0
        for path in argv[2:]:
            with open(path, 'rb') as f:
                data = f.read()
            try:
                lines = from_lisa(data)
                again = to_lisa(lines, header=data[:HEADER])
                if from_lisa(again) != lines:
                    raise TextError('the lines changed when written again')
            except TextError as e:
                print('%s: %s' % (path, e))
                failed += 1
                continue
            if again == data:
                same += 1
            else:
                print('%s: the same %d lines, laid out differently (%d bytes, was %d)' %
                      (path, len(lines), len(again), len(data)))
        print('%d files: %d failed, %d the same byte for byte' % (len(argv) - 2, failed, same))
        return 1 if failed else 0
    sys.stderr.write(__doc__ if __doc__ else 'usage: lisatext.py to-lisa|from-lisa IN OUT, or check FILE...\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
