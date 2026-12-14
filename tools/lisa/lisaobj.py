#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaobj.py - looks at Lisa object files (the Workshop's .OBJ files and linked programs such as SYSTEM.OS) for
# the one-command build (docs/28-lisa.md, section 19).
#
# Backstory (14 December 2026). Written for this project when the first SYSTEM.OS linked from the source release
# would not boot. An object file is a run of blocks, each starting with a type byte and a three-byte length that
# counts the four header bytes. The boot loader skips an anonymous linker record ($9E), a version block ($99) and
# a pack table ($A1), and wants the jump table ($98) next; each code block ($85) then names, in its first long
# word, the logical address its segment was linked for, and the loader maps the segment through the MMU segment
# that address falls in (128 KB each). The kernel's code must sit in MMU segments 17 and up. A plain link fails
# both ways: the Workshop 3.0 linker puts an "OS data" block ($B2) before the jump table, and it numbers segments
# from 1. Its options -O (no OS data record) and +F (link for domain 0) give what the loader wants; `check` tells
# a linked SYSTEM.OS that has both apart from one that has not, before a run of the emulator is spent on it.
# Nothing here is taken from Apple's files.
#
#   lisaobj.py blocks FILE       each block's offset, type and length
#   lisaobj.py segments FILE     each code segment's name, MMU segment and length
#   lisaobj.py check FILE        exit 0 if FILE is a SYSTEM.OS the boot loader takes, else say why
#   lisaobj.py jumps FILE        the number of jump table entries, and a mark of which segment each one enters
#   lisaobj.py chseg FILE OUT SEGMENT   FILE with every module that names no segment put in SEGMENT
#
# The last two came that evening (docs/28-lisa.md, section 22). Apple's build gave each assembled file a segment
# with the Workshop's ChangeSeg utility; the source release's assembly files name none, and a kernel linked
# without that step has its routines, and so the entries of its jump table, in another order than the kernels
# Apple shipped. A module block ($80) holds the module's name and its segment's, eight characters each; chseg
# writes the segment where it is blank. `jumps` prints the count and a mark (a hash of the segment names in entry
# order) so that a build can say whether its table is laid out like Apple's without holding a copy of Apple's.
import hashlib
import sys

VERSION = 0x99
ANONYMOUS = 0x9E
PACK_TABLE = 0xA1
JUMP_TABLE = 0x98
NAME = 0x80
CODE = 0x85
MMU_SEGMENT = 0x20000
FIRST_OS_MMU = 17


def blocks(data):
    at = 0
    while at + 4 <= len(data):
        kind = data[at]
        size = int.from_bytes(data[at + 1:at + 4], 'big')
        if size < 4 or at + size > len(data):
            break
        yield at, kind, size
        at += size


def segments(data):
    """(segment name, MMU segment, length) for each code block, in file order."""
    out, name = [], ''
    for at, kind, size in blocks(data):
        if kind == NAME and size >= 20:
            name = data[at + 12:at + 20].decode('latin-1').rstrip()
        elif kind == CODE and size >= 8:
            address = int.from_bytes(data[at + 4:at + 8], 'big')
            out.append((name, address // MMU_SEGMENT, size))
    return out


def check(data):
    """None if the boot loader takes data as SYSTEM.OS, else the reason it would not."""
    kinds = [kind for _, kind, _ in blocks(data)]
    i = 0
    for skip in (ANONYMOUS, VERSION, PACK_TABLE):
        if i < len(kinds) and kinds[i] == skip:
            i += 1
    if i >= len(kinds) or kinds[i] != JUMP_TABLE:
        found = '$%02X' % kinds[i] if i < len(kinds) else 'the end of the file'
        return 'the jump table is not where the loader looks (%s instead): link with the option -O' % found
    segs = segments(data)
    if not segs:
        return 'no code segments'
    low = min(mmu for _, mmu, _ in segs)
    if low < FIRST_OS_MMU:
        return 'code linked for MMU segment %d, below %d: link with the option +F' % (low, FIRST_OS_MMU)
    return None


def jumps(data):
    """The segment name each entry of a linked program's jump table jumps into, in the table's order.

    The table is the tail of the jump table block: six bytes an entry, a JMP ($4EF9) and its address."""
    name_of, name, table = {}, '', None
    for at, kind, size in blocks(data):
        if kind == NAME and size >= 20:
            name = data[at + 12:at + 20].decode('latin-1').rstrip()
        elif kind == CODE and size >= 8:
            name_of[int.from_bytes(data[at + 4:at + 8], 'big') // MMU_SEGMENT] = name or '(blank)'
        elif kind == JUMP_TABLE and table is None:
            table = data[at:at + size]
    out = []
    while table and len(table) >= 6 * (len(out) + 1) and table[-6 * (len(out) + 1):][:2] == b'\x4e\xf9':
        entry = table[-6 * (len(out) + 1):][2:6]
        out.append(name_of.get(int.from_bytes(entry, 'big') // MMU_SEGMENT, '?'))
    out.reverse()
    return out


def chseg(data, name):
    """data with every module that names no segment moved to segment name; the number of modules moved."""
    out, moved = bytearray(data), 0
    for at, kind, size in blocks(data):
        if kind == NAME and size >= 20 and not data[at + 12:at + 20].strip():
            out[at + 12:at + 20] = name.encode('latin-1')[:8].ljust(8)
            moved += 1
    return bytes(out), moved


def main(argv):
    if len(argv) == 5 and argv[1] == 'chseg':
        with open(argv[2], 'rb') as f:
            data = f.read()
        data, moved = chseg(data, argv[4])
        if not moved:
            print('lisaobj: %s: no module without a segment name' % argv[2], file=sys.stderr)
            return 1
        with open(argv[3], 'wb') as f:
            f.write(data)
        return 0
    if len(argv) == 3 and argv[1] in ('blocks', 'segments', 'check', 'jumps'):
        with open(argv[2], 'rb') as f:
            data = f.read()
        if argv[1] == 'jumps':
            names = jumps(data)
            print('%d %s' % (len(names), hashlib.sha256(','.join(names).encode()).hexdigest()[:16]))
        elif argv[1] == 'blocks':
            for at, kind, size in blocks(data):
                print('%8d  $%02X  %d' % (at, kind, size))
        elif argv[1] == 'segments':
            for name, mmu, size in segments(data):
                print('%-8s  %3d  %d' % (name or '(blank)', mmu, size))
        else:
            why = check(data)
            if why:
                print('lisaobj: %s: %s' % (argv[2], why), file=sys.stderr)
                return 1
            segs = segments(data)
            print('lisaobj: %s: %d code segments in MMU segments %d to %d, %d bytes' %
                  (argv[2], len(segs), min(s[1] for s in segs), max(s[1] for s in segs), len(data)))
        return 0
    sys.stderr.write('usage: lisaobj.py blocks|segments|check|jumps FILE | chseg FILE OUT SEGMENT\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
