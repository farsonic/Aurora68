#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisadesk.py - reads the Lisa Office System desktop's list of what is on a disk, and adds a tool to it, so that
# a program put on a ProFile image by lisaput.py shows as an icon in the disk's window (docs/28-lisa.md,
# section 26).
#
# Backstory (14 December 2026). The owner asked for a Lisa application showing the CPU and the memory and
# setting the CPU's speed, and then for it to be on the start-up disk. A program file alone is invisible to the
# Office System: the desktop shows what its own list names, a small database file on each disk called
# {!CATALOG}. Apple's installer has the desktop rebuild that list at the next start, and that works for a tool
# of ours too, but the rebuilt entry is a tool that makes documents, with a pad of stationery beside it. So
# this writes the entry itself, as a tool without documents, which is what the Clock and the Calculator are.
#
# The layout was worked out from the file on installed disks, before and after the desktop had added entries
# of its own, and from what the Desktop Manager's source says each field of an entry means; nothing of Apple's
# is copied here. The file is 512 bytes of header and then pages of 2,048 bytes. In the header, the long at 16
# counts the entries and the long at 52 is the next number an entry will be given. A page holds the entries one
# after another from its start; its last words, read backwards from byte 2038, are a mark ($9999), the count,
# where each entry starts, and where the last one ends. An entry is 56 bytes and then its name:
#    0 the number of what it is in (1 the disk)    4 the name's length, and where it starts (56)
#    8 its own number                             12 its kind (24 a tool, 5 a stationery pad, 19 the Clock)
#   14 two bytes of state                         16 two bytes of flags ($0200: a tool without documents)
#   18 its window's rectangle                     26 its icon's place ($7FFF twice: not placed yet)
#   30 when it was made, 34 changed               38 its size in blocks
#   42 the tool's number                          46 three fields left as the desktop's own entries have them
#   52 zero, and where the name ends
# Entries are kept in the order of what they are in, then their names. Only a list of one page is written (a
# disk with a few dozen entries); a longer one is refused.
#
#   lisadesk.py IMAGE                        the entries, one a line
#   lisadesk.py IMAGE OUT --tool N NAME      IMAGE with tool N's entry added under NAME, as OUT: a tool without
#                                            documents, in the disk's window, where the desktop next finds room.
#                                            The tool's program must be on the volume as {TN}obj (lisaput.py),
#                                            and gets the desktop's label; an entry or a pad already there for
#                                            tool N is replaced
#   ... --window LEFT,TOP,RIGHT,BOTTOM      and its window first opens there (40,10 to 640,290 otherwise; a
#                                            program made for the whole screen, such as a game, wants 0,31,720,364)
#
# 15 December 2026: --window, for a game the owner was sent, whose window has to fill the screen.
import os
import struct
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisaput  # noqa: E402

CATALOG = '{!CATALOG}'
HEADER = 512
PAGE = 2048
FIXED = 56
MARK = 0x9999
TOOL, PAD = 24, 5
NO_DOCUMENTS = 0x0200
NOT_SET = 0x80000000


class DeskError(Exception):
    pass


def read_entries(data):
    if len(data) != HEADER + PAGE:
        raise DeskError('the desktop\'s list is %d bytes long: only a list of one page (%d bytes) is handled'
                        % (len(data), HEADER + PAGE))
    page = data[HEADER:]
    count, mark = struct.unpack('>HH', page[2036:2040])
    if mark != MARK or struct.unpack('>I', data[16:20])[0] != count or count > 25:
        raise DeskError('the desktop\'s list is not laid out as expected')
    starts = [struct.unpack('>H', page[2034 - 2 * i:2036 - 2 * i])[0] for i in range(count + 1)]
    entries = []
    for i in range(count):
        entry = page[starts[i]:starts[i + 1]]
        size, at = struct.unpack('>HH', entry[4:8])
        if len(entry) < FIXED or at != FIXED or FIXED + size > len(entry):
            raise DeskError('entry %d of the desktop\'s list is not laid out as expected' % i)
        entries.append(entry)
    return entries


def describe(entry):
    parent, size, at, own, kind = struct.unpack('>IHHIH', entry[:14])
    flags = struct.unpack('>H', entry[16:18])[0]
    tool = struct.unpack('>I', entry[42:46])[0]
    return parent, entry[at:at + size].decode('mac_roman'), own, kind, flags, tool


def order(entry):
    parent, name, own, kind, flags, tool = describe(entry)
    return parent, name.lower().encode('mac_roman'), own


def write_entries(data, entries, next_number):
    body = b''.join(entries)
    table_at = 2036 - 2 * (len(entries) + 1)
    if len(body) > table_at:
        raise DeskError('the desktop\'s list has no room for another entry on its one page')
    page = bytearray(b'\xff' * PAGE)
    page[:len(body)] = body
    at = 0
    for i, entry in enumerate(entries):
        struct.pack_into('>H', page, 2034 - 2 * i, at)
        at += len(entry)
    struct.pack_into('>H', page, 2034 - 2 * len(entries), at)
    struct.pack_into('>HH', page, 2036, len(entries), MARK)
    page[2040:] = data[HEADER + 2040:]
    header = bytearray(data[:HEADER])
    struct.pack_into('>I', header, 16, len(entries))
    struct.pack_into('>I', header, 52, next_number)
    return bytes(header) + bytes(page)


def add_tool(vol, number, title, window=lisaput.WINDOW):
    files = vol.catalog()
    prefix = '{t%d}' % number
    mine = [f for f in files if f[0].lower().startswith(prefix)]
    program = [f for f in mine if f[0].lower() == prefix + 'obj']
    if not program:
        raise DeskError('the volume has no {T%d}obj: put the tool\'s program there first (lisaput.py)' % number)
    listed = [f for f in files if f[0].lower() == CATALOG.lower()]
    if not listed:
        raise DeskError('the volume has no %s: it is not an Office System disk that has been started' % CATALOG)
    data = vol.read_file(listed[0][1], listed[0][4])
    entries = read_entries(data)
    kept = [e for e in entries if not (describe(e)[3] in (TOOL, PAD) and describe(e)[5] == number)]
    raw = title.encode('mac_roman')
    if not 0 < len(raw) < 64:
        raise DeskError('a tool\'s name has 1 to 63 characters')
    next_number = struct.unpack('>I', data[52:56])[0]
    blocks = sum((f[4] + 511) // 512 + 1 for f in mine)
    entry = struct.pack('>IHHIHBBH4h2hIIIIHIHH', 1, len(raw), FIXED, next_number, TOOL, 0x80, 0, NO_DOCUMENTS,
                        *window, 0x7fff, 0x7fff, program[0][2] & 0xffffffff, NOT_SET, blocks, number,
                        0x8000, NOT_SET, 0, FIXED + len(raw))
    entry += raw + (b'\xff' if len(raw) & 1 else b'')
    kept.append(entry)
    kept.sort(key=order)
    vol.overwrite(listed[0][0], write_entries(data, kept, next_number + 1))
    vol.set_tool_label(program[0][0], title, window)
    return len(entries) - (len(kept) - 1)


def parse_window(text):
    """LEFT,TOP,RIGHT,BOTTOM, as the Lisa's own tools give a window, into the order an entry keeps it."""
    try:
        left, top, right, bottom = (int(v) for v in text.split(','))
    except ValueError:
        raise DeskError('a window is LEFT,TOP,RIGHT,BOTTOM, four whole numbers') from None
    if not (0 <= left < right <= 32767 and 0 <= top < bottom <= 32767):
        raise DeskError('a window\'s right and bottom are past its left and top')
    return top, left, bottom, right


def main(argv):
    try:
        if len(argv) == 2:
            vol = lisaput.Volume(argv[1])
            listed = [f for f in vol.catalog() if f[0].lower() == CATALOG.lower()]
            if not listed:
                raise DeskError('the volume has no %s' % CATALOG)
            for entry in read_entries(vol.read_file(listed[0][1], listed[0][4])):
                parent, name, own, kind, flags, tool = describe(entry)
                print('in %-3d number %-4d kind %-3d flags %04x tool %-10s %s'
                      % (parent, own, kind, flags, '-' if tool == NOT_SET else tool, name))
            return 0
        window = lisaput.WINDOW
        if len(argv) == 8 and argv[6] == '--window':
            window = parse_window(argv[7])
            argv = argv[:6]
        if len(argv) == 6 and argv[3] == '--tool' and argv[4].isdigit():
            vol = lisaput.Volume(argv[1])
            gone = add_tool(vol, int(argv[4]), argv[5], window)
            vol.save(argv[2])
            print('tool %s is in the desktop\'s list as "%s"%s' % (argv[4], argv[5],
                  ' (%d older entries for it replaced)' % gone if gone else ''))
            return 0
    except (DeskError, lisaput.PutError, OSError) as e:
        print('lisadesk: %s' % e, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisadesk.py IMAGE | lisadesk.py IMAGE OUT --tool N NAME [--window LEFT,TOP,RIGHT,BOTTOM]\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
