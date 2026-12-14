#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaarm.py - an ARM image (sdk/native/mkblob.py) as a source file for the Lisa Workshop's assembler, so that a
# Lisa program carries it inside itself and hands it to the Pi (emu68/src/lisa/lisa_board.h, the native call).
#
# Backstory (14 December 2026). The owner asked that Lisa programs reach the Pi's ARM as Macintosh programs do.
# A Macintosh program keeps its ARM half in a resource; a Lisa program has no such thing, and Lisa Pascal cannot
# hold a block of bytes as a constant. The assembler can: the image becomes words of data behind two small
# functions for Pascal,
#
#       FUNCTION ArmImage: LONGINT; EXTERNAL;     { the image's address }
#       FUNCTION ArmBytes: LONGINT; EXTERNAL;     { its length }
#
# and the program gives the two to the load operation.
#
#   lisaarm.py IMAGE OUT.asm [NAME]      NAME (ArmImage unless given, at most eight characters, of which the
#                                        last gives way to B in the second function's name)
import sys


def main(argv):
    if len(argv) not in (3, 4):
        sys.stderr.write('usage: lisaarm.py IMAGE OUT.asm [NAME]\n')
        return 2
    data = open(argv[1], 'rb').read()
    name = (argv[3] if len(argv) == 4 else 'ARMIMAGE').upper()
    if not name.isalnum() or not name[0].isalpha() or len(name) > 8:
        sys.stderr.write('lisaarm.py: the name is a letter and up to seven letters or digits\n')
        return 2
    # four zero bytes stand for "no image": lisa-a68tools.sh writes them where there is no ARM compiler (a Mac,
    # as the owner's first build there showed: this refused them and the build stopped). The program is then
    # told a length of 0, the load is refused, and it goes on without its ARM half.
    none = data == b'\0\0\0\0'
    if data[:4] != b'A68A' and not none:
        sys.stderr.write('lisaarm.py: %s is not an ARM image (mkblob.py makes one)\n' % argv[1])
        return 1
    size = name[:-1] + 'B' if name != 'ARMIMAGE' else 'ARMBYTES'
    length = 0 if none else len(data)
    if length % 2:
        data += b'\0'
    out = ['; SPDX-License-Identifier: MPL-2.0',
           ';',
           '; An ARM image of %d bytes for the native call, made by tools/lisa/lisaarm.py: not to be edited.' % length,
           ';',
           ';       FUNCTION %s: LONGINT; EXTERNAL;      the image\'s address' % name,
           ';       FUNCTION %s: LONGINT; EXTERNAL;      its length' % size,
           ';',
           '        .FUNC   %s,0' % name,
           '        LEA     ARMDATA,A0',
           '        MOVE.L  A0,4(SP)',
           '        RTS']
    for at in range(0, len(data), 16):
        words = ['$%02X%02X' % (data[i], data[i + 1]) for i in range(at, min(at + 16, len(data)), 2)]
        out.append('%-8s.WORD   %s' % ('ARMDATA' if at == 0 else '', ','.join(words)))
    out += ['        .FUNC   %s,0' % size,
            '        MOVE.L  #%d,4(SP)' % length,
            '        RTS',
            '        .END']
    open(argv[2], 'w').write('\n'.join(out) + '\n')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
