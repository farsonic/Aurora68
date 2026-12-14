#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# mkprofile.py - an empty ProFile for the Lisa mode: a DiskCopy 4.2 image of 532-byte blocks (512 bytes of data
# and 20 of tags), all zero, which Lisa OS's installer initialises.
#
# Backstory (13 December 2026). The kernel's Lisa mode reads its ProFile from the SD card and writes Lisa OS's
# blocks back into the same file, but it cannot make a 5 MB file on the card itself, so the package carries an
# empty one made by this script (the same header as lisa_profile.c's lisaProfileHeader). It holds nothing of
# Apple's. The DiskCopy checksums are left at zero; the kernel does not look at them.
#
# usage: mkprofile.py OUT [5|10|15|16..127]   (megabytes: 9,728, 19,456 or 30,000 blocks; 30,000 is the most
# Lisa OS 3.0 uses. 16 to 127 are whole megabytes of 2,048 blocks, for a Lisa OS whose ProFile driver was built
# with tools/lisa/edits/bigdisk.edits: added the evening of 14 December 2026, for a disk of 100 MB.)

import struct
import sys


SIZES = {"5": 9728, "10": 19456, "15": 30000}
SIZES.update((str(mb), mb * 2048) for mb in range(16, 128))


def main():
    if len(sys.argv) < 2 or (len(sys.argv) > 2 and sys.argv[2] not in SIZES):
        sys.exit("usage: mkprofile.py OUT [5|10|15|16..127]")
    megabytes = sys.argv[2] if len(sys.argv) > 2 else "5"
    blocks = SIZES[megabytes]
    name = b"ProFile"
    header = bytearray(84)
    header[0] = len(name)
    header[1:1 + len(name)] = name
    struct.pack_into(">II", header, 64, blocks * 512, blocks * 20)
    header[80] = 0xFF           # not a floppy format
    header[81] = 0x24
    header[82] = 0x01
    header[83] = 0x00
    with open(sys.argv[1], "wb") as out:
        out.write(header)
        out.truncate(84 + blocks * 532)
    print("%s: an empty %s MB ProFile, %d blocks" % (sys.argv[1], megabytes, blocks))


if __name__ == "__main__":
    main()
