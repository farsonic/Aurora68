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
# usage: mkprofile.py OUT [5|10]      (megabytes: 9,728 or 19,456 blocks)

import struct
import sys


def main():
    if len(sys.argv) < 2 or (len(sys.argv) > 2 and sys.argv[2] not in ("5", "10")):
        sys.exit("usage: mkprofile.py OUT [5|10]")
    blocks = 19456 if len(sys.argv) > 2 and sys.argv[2] == "10" else 9728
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
    print("%s: an empty %s MB ProFile, %d blocks" % (sys.argv[1], "10" if blocks == 19456 else "5", blocks))


if __name__ == "__main__":
    main()
