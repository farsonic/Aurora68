#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisasoft.py - looks at disks of applications for the Lisa Office System, and writes the lisarun script that
# copies one onto the ProFile through the Office System itself, as a Lisa's owner did: the disk in the drive,
# its window opened, each icon duplicated and the duplicate carried to the hard disk's icon. It is the eyes of
# tools/lisa/lisa-software.sh, which runs the scripts.
#
# Backstory (14 December 2026). The owner pointed at the Internet Archive's collection of Lisa software and
# asked for what makes sense of it to be on the disk image the one-command build makes: the Office System's
# own seven tools, which Office System 3.0 sold on a disk each, and the applications other people wrote for
# it. Apple's tools are protected: the Office System ties each to the Lisa that first copies it, by that
# Lisa's serial number. Nothing here touches that. The tools are copied by Apple's own software running on
# the emulated Lisa, which does what it does on any Lisa, and a disk it refuses is left alone and named.
#
# What is on a disk, and where its icons lie, is read from the desktop's own list on it ({!CATALOG}, the file
# lisadesk.py describes): an entry's kind (24 a tool, 5 a pad of stationery, 3 a folder, 4 a document, 16 the
# pad of empty folders every disk has, 25 the disk itself), the tool's number, the rectangle of the entry's
# window at offset 18 (top, left, bottom, right) and the place of its icon in the window it lies in at offset
# 26 (down, across). The middle of an icon is 24 pixels right of and 18 below that place, counted from the
# window's corner; in a window kept as a list (the disk's entry has 1 in its byte 15) the rows are the names
# in order, 16 pixels apart, the first 23 below the window's top. Those figures were measured on ten disks'
# windows as lisarun drew them, the same day. A document may go on on a second disk (LisaWrite's dictionary
# does): that disk has no tool, and the same document under the same number. The ProFile's own icon is on the
# desktop (kind 29), drawn low in its square: its middle is 24 right of and 42 below its place. The duplicate
# has to be let go on the drawing itself; let go a few pixels above it, it lands on the desktop, which is
# still the disk it came from, and the Office System says no disk may hold two copies of a tool (found the
# hard way: twelve pixels too high worked or failed with the time of day).
#
#   lisasoft.py look FILE...             what each disk is, a line each, tab-separated:
#                                          tool  NUMBER  PAGES  NAME  FILE  MORE   an application's disk (MORE:
#                                                                                  the disk it goes on on, or -)
#                                          left  REASON  FILE                      a Lisa disk that is not one
#                                        files that are no Lisa disks are passed over without a word
#   lisasoft.py script PROFILE FILE [MORE]   the script that copies FILE's contents to the ProFile, to
#                                        standard output; lisa-software.sh gives the names in it their meaning
#   lisasoft.py has PROFILE NUMBER       ends with 0 if tool NUMBER's program is on the ProFile
#   lisasoft.py free PROFILE             the pages (512 bytes) free on the ProFile
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisadesk  # noqa: E402
import lisafs  # noqa: E402

TOOL, PAD, FOLDER, DOCUMENT, EMPTY_FOLDERS, DISK, HARD_DISK = 24, 5, 3, 4, 16, 25, 29
SYSTEM_FILES = ('system.os', 'system.shell', 'lisaguide.shell', 'shell.workshop')
COPY = (607, 160)               # the button that agrees to a protected tool's first copy
NEXT_DISK = (607, 118)          # the button that says the next disk is in the drive


def read_list(data):
    """the entries of a desktop's list, however many pages it has. lisadesk.py's own reader takes one page of
    at most 25 entries, which is what it may safely write; a ProFile with a few applications on it has more"""
    entries = []
    for at in range(lisadesk.HEADER, len(data) - lisadesk.PAGE + 1, lisadesk.PAGE):
        page = data[at:at + lisadesk.PAGE]
        count, mark = struct.unpack('>HH', page[2036:2040])
        if mark != lisadesk.MARK or count > 40:
            continue
        starts = [struct.unpack('>H', page[2034 - 2 * i:2036 - 2 * i])[0] for i in range(count + 1)]
        for i in range(count):
            raw = page[starts[i]:starts[i + 1]]
            if len(raw) < lisadesk.FIXED:
                continue
            size, start = struct.unpack('>HH', raw[4:8])
            if start == lisadesk.FIXED and lisadesk.FIXED + size <= len(raw):
                entries.append(raw)
    if not entries:
        raise lisadesk.DeskError('the desktop\'s list is not laid out as expected')
    return entries


class Entry:
    def __init__(self, raw):
        self.parent, self.name, self.number, self.kind, self.flags, self.tool = lisadesk.describe(raw)
        self.list_view = bool(raw[15] & 1)
        self.window = struct.unpack('>4h', raw[18:26])
        self.down, self.across = struct.unpack('>2h', raw[26:30])


class Disk:
    def __init__(self, path):
        self.path = path
        self.volume = lisafs.LisaVolume(path)
        self.files = self.volume.catalog()
        self.entries = []
        for name, sfile, created, modified, length in self.files:
            if name.lower() == lisadesk.CATALOG.lower():
                self.entries = [Entry(raw) for raw in read_list(self.volume.read_file(sfile, length))]
        self.shown = [e for e in self.entries if e.parent == 1]
        self.tools = [e for e in self.shown if e.kind == TOOL]
        self.pages = sum((f[4] + 511) // 512 + 1 for f in self.files if not f[0].startswith('{!'))

    def has_file(self, name):
        return any(f[0].lower() == name.lower() for f in self.files)

    def system(self):
        return any(self.has_file(name) for name in SYSTEM_FILES)

    def program(self):
        """the tool whose program is on the disk, or None"""
        for e in self.tools:
            if self.has_file('{T%d}obj' % e.tool):
                return e
        return None


def look(paths):
    disks = []
    for path in paths:
        try:
            disks.append(Disk(path))
        except (OSError, ValueError, IndexError, struct.error, lisadesk.DeskError):
            continue
    apps = [d for d in disks if d.program() and not d.system()]
    taken = set()
    seen = {}
    lines = []
    for d in sorted(apps, key=lambda d: (d.program().tool, d.path)):
        tool = d.program()
        if tool.tool in seen:
            lines.append('left\tanother disk of tool %d, %s (the first was taken)\t%s'
                         % (tool.tool, tool.name, d.path))
            continue
        seen[tool.tool] = d
        # a disk without a tool that holds one of this disk's documents under the same number goes on from it
        more = None
        pages = d.pages
        for other in disks:
            if other is d or other.tools or other.system() or other in taken:
                continue
            for e in other.shown:
                if e.kind == DOCUMENT and any(m.kind == DOCUMENT and m.number == e.number and m.name == e.name
                                              for m in d.shown):
                    more = other
            if more:
                taken.add(more)
                pages += more.pages
                break
        lines.append('tool\t%d\t%d\t%s\t%s\t%s' % (tool.tool, pages, tool.name, d.path, more.path if more else '-'))
    for d in disks:
        if d in apps or d in taken:
            continue
        if d.system():
            reason = 'a disk the Lisa starts from ("%s"), not an application to copy' % d.volume.name
        elif not d.entries:
            reason = 'no Office System disk ("%s")' % d.volume.name
        else:
            reason = 'no application on it ("%s")' % d.volume.name
        lines.append('left\t%s\t%s' % (reason, d.path))
    return lines


def places(disk):
    """[(entry, x, y)] for what the disk's window shows, where a person would press to take each, the
    middle of the window's title bar, whether the window is a list, and the names of those whose duplicate
    would not lie wholly in the window"""
    own = [e for e in disk.entries if e.kind == DISK]
    if len(own) != 1:
        raise ValueError('the desktop\'s list on it has no entry for the disk itself')
    top, left, bottom, right = own[0].window
    found = []
    if own[0].list_view:
        for i, e in enumerate(sorted(disk.shown, key=lambda e: e.name.lower())):
            found.append((e, left + 21, top + 23 + 16 * i))
    else:
        for e in disk.shown:
            found.append((e, left + e.across + 24, top + e.down + 18))
    for e, x, y in found:
        if not (left + 4 <= x <= right - 20 and top + 4 <= y <= bottom - 16 and 4 <= x <= 715 and 20 <= y <= 359):
            raise ValueError('"%s" lies outside the part of its window the screen shows' % e.name)
    # A duplicate appears some 20 pixels right of and 17 below what it was made from, its name under it
    # (about 6 pixels a letter). One that would reach under the window's scroll bars makes the Office System
    # move the window's contents to show it, and nothing in the window is then where the list says.
    wide = set()
    if not own[0].list_view:
        for e, x, y in found:
            if x + 20 + max(24, 3 * len(e.name) + 2) > right - 24 or y + 17 + 32 > bottom - 18:
                wide.add(e.name)
    return found, ((left + right) // 2, top - 8), own[0].list_view, wide


def script(profile, path, more):
    hard = [e for e in Disk(profile).entries if e.kind == HARD_DISK and e.parent == 0]
    if len(hard) != 1 or not (0 <= hard[0].across <= 680 and 0 <= hard[0].down <= 310):
        raise ValueError('the ProFile\'s desktop has no icon for the disk itself')
    hard_disk = (hard[0].across + 24, hard[0].down + 42)
    disk = Disk(path)
    tool = disk.program()
    if not tool or disk.system():
        raise ValueError('no application\'s disk')
    items, title, list_view, wide = places(disk)
    items = [item for item in items if item[0].kind != EMPTY_FOLDERS]
    going_on = set()
    if more:
        other = Disk(more)
        going_on = {(e.number, e.name) for e in other.shown if e.kind == DOCUMENT}
    if list_view:
        # down the list: a duplicate is a row of its own under the row it was made from, and a list too long
        # for its window then moves up a row, which may only happen at the last one
        items.sort(key=lambda item: item[2])
        if any((e.number, e.name) in going_on for e, x, y in items[:-1]):
            raise ValueError('a list whose document goes on on a second disk is not handled')
    else:
        # the tool first; then what leaves the window as it is; one whose duplicate makes the window move
        # its contents after those; what goes on on the second disk last (the first disk is out of the drive
        # by then). Two that move the window, or one before a document that goes on, cannot be found again
        # from the list: such a disk is refused here, and left out with that reason by lisa-software.sh.
        items.sort(key=lambda item: ((item[0].number, item[0].name) in going_on, item[0].name in wide,
                                     item[0].kind != TOOL))
        if any(e.name in wide for e, x, y in items[:-1]):
            raise ValueError('its window is too small for the duplicates of more than one of its icons')
    out = [
        '# written by tools/lisa/lisasoft.py for one disk: %d things from its window to the ProFile' % len(items),
        'busy 300',
        'until 0 0 720 14 ${DESKTOP} 600',
        'idle 3 120',
        'quiet 5 300',
        'move 8 356',
        'still 2 60',
        'mark',
        'insert ${DISK} save ${KEPT}',
        'wait 3',
        'quiet 5 200',
        'still 2 60',
        'spot',
        'dclick',
        'wait 3',
        'quiet 4 120',
        'still 2 60',
    ]
    for e, x, y in items:
        second = (e.number, e.name) in going_on
        if second:
            out.append('next ${MORE}')
        out += [
            # the pointer by the corner, so that it is where the script believes; then the window's title bar:
            # after a folder has gone to the ProFile the window is no longer the active one, and a press in
            # it would only make it so
            'home',
            'click %d %d' % title,
            'wait 1',
            'click %d %d' % (x, y),
            'wait 1',
            'menu 100 8 110 98',        # File/Print: Duplicate
            'wait 2',
            'quiet 3 120',
            'blink 30',
            'down',
            'wait 0.5',
            'move %d %d' % hard_disk,
            'wait 1',
            'up',
            'wait 3',
            'idle 3 600',
        ]
        if e.kind == TOOL:
            # Apple's question before a protected tool's first copy; a press on the bare desktop otherwise
            out += ['click %d %d' % COPY, 'wait 3', 'idle 4 900']
        if second:
            out += ['wait 3', 'idle 4 900', 'click %d %d' % NEXT_DISK, 'wait 3', 'idle 4 900']
        out.append('log copied: %s' % e.name.encode('ascii', 'replace').decode('ascii'))
    out += [
        'next',
        'still 2 60',
        'shot ${OUT}/copied.pbm',
        'home',
        'click %d %d' % title,          # the disk's window the active one again, for the menu to mean it
        'wait 1',
        'menu 250 8 280 23',            # Housekeeping: Eject Micro Diskette
        'ejected 120',
        'wait 3',
        'quiet 4 120',
        'power',
        'off 300',
        'end',
    ]
    return out


def has(profile, number):
    return any(f[0].lower() == '{t%d}obj' % number for f in lisafs.LisaVolume(profile).catalog())


def main(argv):
    try:
        if len(argv) >= 3 and argv[1] == 'look':
            for line in look(argv[2:]):
                print(line)
            return 0
        if len(argv) in (4, 5) and argv[1] == 'script':
            print('\n'.join(script(argv[2], argv[3], argv[4] if len(argv) == 5 else None)))
            return 0
        if len(argv) == 4 and argv[1] == 'has' and argv[3].isdigit():
            return 0 if has(argv[2], int(argv[3])) else 1
        if len(argv) == 3 and argv[1] == 'free':
            print(lisafs.LisaVolume(argv[2]).free_count)
            return 0
    except (OSError, ValueError, IndexError, struct.error, lisadesk.DeskError) as error:
        print('lisasoft: %s' % error, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisasoft.py look FILE... | script PROFILE FILE [MORE] | has PROFILE NUMBER |'
                     ' free PROFILE\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
