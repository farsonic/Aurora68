#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""
pigate.py BEFORE.elf AFTER.elf

The rule of the native build (docs/native/01-plan.md): no hosted commit changes the Pi kernel. Build the psmac
kernel before and after the change (the same build directory, so paths in assertions agree) and compare the two
Emu68.elf files with this. Two things differ between any two builds of the same tree and are allowed: the GNU
build ID (the .note.gnu.build-id section, or the note itself where the linker script put it in .text) and the build
time (__TIME__, a string "HH:MM:SS"), and the version stamp of the commit the build directory was configured at (the
date and git hash). Anything else in an allocated section is a change to the Pi kernel, and the
script names the symbol it lies in.

Build both from clean with the same SOURCE_DATE_EPOCH (GCC takes __DATE__ and __TIME__ from it): files compiled in
different seconds otherwise give __TIME__ strings that the linker merges or not, and everything after them moves.
`cmake --build --clean-first` also removes include/ppc_rom.h without relinking the PowerPC ROM that writes it: move
ppc_rom-prefix/src/ppc_rom-build/ppc_rom aside and build the target ppc_rom first.

Only standard-library Python; reads the ELF itself (64-bit, either byte order).
"""
import re
import struct
import sys


def sections(data):
    e = '>' if data[5] == 2 else '<'
    shoff, = struct.unpack_from(e + 'Q', data, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from(e + 'HHH', data, 0x3a)
    raw = [struct.unpack_from(e + 'IIQQQQIIQQ', data, shoff + i * shentsize) for i in range(shnum)]
    strtab = raw[shstrndx]
    names = data[strtab[4]:strtab[4] + strtab[5]]
    out = []
    for s in raw:
        name = names[s[0]:names.index(b'\0', s[0])].decode()
        out.append({'name': name, 'type': s[1], 'flags': s[2], 'addr': s[3], 'off': s[4], 'size': s[5],
                    'link': s[6], 'entsize': s[9]})
    return e, out


def symbols(data, e, secs):
    syms = []
    for s in secs:
        if s['type'] != 2:          # SHT_SYMTAB
            continue
        strs = secs[s['link']]
        for i in range(s['size'] // 24):
            st_name, info, other, shndx, value, size = struct.unpack_from(e + 'IBBHQQ', data, s['off'] + i * 24)
            if st_name and size:
                n = data[strs['off'] + st_name:data.index(b'\0', strs['off'] + st_name)].decode()
                syms.append((value, size, n))
    return sorted(syms)


VERSION_STAMPS = [
    re.compile(rb'\([0-3][0-9]\.[01][0-9]\.[0-9]{4}\) git:[0-9a-f]{7,40}(,dirty)?\0*'),
    re.compile(rb'(?<=version\0)[0-9a-f]{40}\0'),
    re.compile(rb'(?<=SCSI    )[0-9a-f]{7}\0'),
]


def where(syms, addr):
    for value, size, n in syms:
        if value <= addr < value + size:
            return '%s+0x%x' % (n, addr - value)
    return 'no symbol'


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    a, b = (open(p, 'rb').read() for p in sys.argv[1:])
    ea, sa = sections(a)
    eb, sb = sections(b)
    syms = symbols(b, eb, sb)
    bad = 0
    alloc_a = {s['name']: s for s in sa if s['flags'] & 2 and s['type'] != 8}     # SHF_ALLOC, not NOBITS
    alloc_b = {s['name']: s for s in sb if s['flags'] & 2 and s['type'] != 8}
    for name in sorted(set(alloc_a) | set(alloc_b)):
        if name == '.note.gnu.build-id':
            continue
        x, y = alloc_a.get(name), alloc_b.get(name)
        if not x or not y or x['size'] != y['size'] or x['addr'] != y['addr']:
            print('CHANGED %s: section added, removed, moved or resized' % name)
            bad += 1
            continue
        da = a[x['off']:x['off'] + x['size']]
        db = b[y['off']:y['off'] + y['size']]
        if da == db:
            continue
        diffs = [i for i in range(len(da)) if da[i] != db[i]]
        allowed = set()
        # the build ID's note may sit inside another section (Emu68's linker script puts it in .text): namesz 4,
        # descsz 20, type 3 (NT_GNU_BUILD_ID), "GNU\0", then the 20 bytes
        note = struct.pack(eb + 'III', 4, 20, 3) + b'GNU\0'
        for m in re.finditer(re.escape(note), db):
            if da[m.start():m.end()] == note:
                allowed.update(range(m.end(), m.end() + 20))
        for m in re.finditer(rb'(?<![0-9:])[0-2][0-9]:[0-5][0-9]:[0-5][0-9]\0', db):
            if re.fullmatch(rb'[0-2][0-9]:[0-5][0-9]:[0-5][0-9]\0', da[m.start():m.end()]):
                allowed.update(range(m.start(), m.end()))
        # the version stamp, from the commit the build was configured at: "(DD.MM.YYYY) git:HASH[,dirty]" and its
        # zero padding ($VER, the PowerPC ROM's), the device tree's 40-digit "version", the SCSI revision field
        for pat in VERSION_STAMPS:
            for m in pat.finditer(db):
                ma = pat.match(da, m.start())
                if ma:
                    allowed.update(range(m.start(), max(m.end(), ma.end())))
        rest = [i for i in diffs if i not in allowed]
        if rest:
            bad += 1
            seen = []
            for i in rest:
                w = where(syms, y['addr'] + i).split('+')[0]
                if w not in seen:
                    seen.append(w)
            print('CHANGED %s: %d bytes, in %s' % (name, len(rest), ', '.join(seen[:20])))
        else:
            print('same    %s (apart from the build time and ID)' % name)
    print('Pi kernel unchanged' if not bad else 'Pi kernel CHANGED')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
