#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# mkstations.py - the station list of Aurora68 Radio, the Lisa's internet radio (tools/lisa/a68radio), as the file
# the tool reads from the disk beside it ({T79}stations).
#
# Backstory (28 December 2026). The owner asked "Can we port our Mac Audio player to the lisa with internet radio".
# The Macintosh's Aurora68 Play keeps its stations in a text file, "Aurora68 Play Stations", with one station a line
# (Name = http://host[:port]/path), [Group] and [Group/Sub] headings for the Radio menu's submenus and # notes, and
# writes the built-in list there when the file is missing (play/core/stations.c, docs/09 "Internet radio in
# Aurora68 Play"). The Lisa has no TeachText to change such a file with, so the list is made on the PC and put on
# the disk by the build (build-lisa-os.sh --stations FILE): the same format, in the Lisa's characters (which are
# Mac OS Roman's, tools/lisa/lisatext.py), with a Return at the end of each line. Without a file of the owner's the
# list is the Macintosh's built-in one, read out of play/core/stations.c here, so that both machines play the same
# forty stations and a station added there comes to the Lisa with the next build.
#
#   mkstations.py make OUT [--from FILE]   the list (the built-in one, or FILE, UTF-8 or Mac Roman) as OUT
#   mkstations.py check FILE               what the tool will make of FILE: its groups and stations
#
# The tool reads at most MAX_BYTES of the file and keeps MAX_STATIONS stations in MAX_GROUPS groups; make refuses a
# list it would cut short.
import os
import sys

MAX_BYTES = 6144        # a68radio.pas: stText
MAX_STATIONS = 128      # maxSta, as Aurora68 Play's own limit
MAX_GROUPS = 24         # maxGrp: the Stations menu's items
HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.join(HERE, '..', '..', 'play', 'core', 'stations.c')


class ListError(Exception):
    pass


def c_literal(source):
    """The bytes of stations_builtin[], the C string in play/core/stations.c (its pieces joined, escapes undone)."""
    at = source.find('stations_builtin[] =')
    if at < 0:
        raise ListError('play/core/stations.c has no stations_builtin[]')
    end = source.find('stations_builtin_len', at)     # the ";" inside the text ("Group's;") is not its end
    out = bytearray()
    i = at
    while i < end:
        if source[i] != '"':
            i += 1
            continue
        i += 1
        while source[i] != '"':
            c = source[i]
            if c != '\\':
                out += c.encode('latin-1')
                i += 1
                continue
            e = source[i + 1]
            i += 2
            if e == 'x':                    # C's hex escape takes every hex digit after it
                j = i
                while j < len(source) and source[j] in '0123456789abcdefABCDEF':
                    j += 1
                out.append(int(source[i:j], 16) & 0xFF)
                i = j
            else:
                out += {'r': b'\r', 'n': b'\n', 't': b'\t', '"': b'"', '\\': b'\\', "'": b"'", '0': b'\0'}[e]
        i += 1
    return bytes(out)


def from_host(data):
    """A host file's text in the Lisa's characters: UTF-8 if it is UTF-8, else taken as Mac Roman already."""
    try:
        text = data.decode('utf-8')
    except UnicodeDecodeError:
        return data
    return text.encode('mac_roman', errors='replace')


def lines_of(data):
    return data.replace(b'\r\n', b'\r').replace(b'\n', b'\r').split(b'\r')


def parse(data):
    """[(group name, [(station, url)])] as the tool reads them: stations above the first heading in "Stations"."""
    groups = []
    current = None
    for raw in lines_of(data):
        line = raw.strip(b' \t')
        if not line or line[:1] in (b'#', b';'):
            continue
        if line[:1] == b'[' and line[-1:] == b']':
            name = line[1:-1].strip().replace(b'/', b': ')
            current = None
            if name:
                current = (name, [])
                groups.append(current)
            continue
        eq = line.find(b'=')
        if eq <= 0:
            continue
        name, url = line[:eq].strip(), line[eq + 1:].strip()
        if not url.lower().startswith(b'http://'):
            continue
        if current is None:
            current = (b'Stations', [])
            groups.append(current)
        current[1].append((name, url))
    return [g for g in groups if g[1]]


def check(data):
    if len(data) > MAX_BYTES:
        raise ListError('%d bytes: Aurora68 Radio reads %d at most' % (len(data), MAX_BYTES))
    groups = parse(data)
    n = sum(len(g[1]) for g in groups)
    if not groups:
        raise ListError('no stations: one a line, Name = http://host/path')
    if len(groups) > MAX_GROUPS:
        raise ListError('%d groups: Aurora68 Radio shows %d at most' % (len(groups), MAX_GROUPS))
    if n > MAX_STATIONS:
        raise ListError('%d stations: Aurora68 Radio keeps %d at most' % (n, MAX_STATIONS))
    for g, sts in groups:
        for name, url in sts:
            if len(name) > 40 or len(url) > 200:
                raise ListError('%s: a name of 40 characters or an address of 200 at most' % name.decode('mac_roman'))
    return groups, n


def main(argv):
    if len(argv) >= 2 and argv[0] == 'make':
        out = argv[1]
        if len(argv) == 4 and argv[2] == '--from':
            with open(argv[3], 'rb') as f:
                data = from_host(f.read())
        elif len(argv) == 2:
            with open(CORE, encoding='latin-1') as f:
                data = c_literal(f.read())
        else:
            return usage()
        data = b'\r'.join(lines_of(data)).rstrip(b'\r') + b'\r'
        groups, n = check(data)
        with open(out, 'wb') as f:
            f.write(data)
        print('mkstations: %s, %d stations in %d groups, %d bytes' % (out, n, len(groups), len(data)))
        return 0
    if len(argv) == 2 and argv[0] == 'check':
        with open(argv[1], 'rb') as f:
            groups, n = check(f.read())
        for g, sts in groups:
            print('%s (%d)' % (g.decode('mac_roman'), len(sts)))
            for name, url in sts:
                print('    %s = %s' % (name.decode('mac_roman'), url.decode('latin-1')))
        print('mkstations: %d stations in %d groups' % (n, len(groups)))
        return 0
    return usage()


def usage():
    sys.stderr.write('usage: mkstations.py make OUT [--from FILE] | check FILE\n')
    return 2


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except (ListError, OSError) as e:
        sys.stderr.write('mkstations: %s\n' % e)
        sys.exit(1)
