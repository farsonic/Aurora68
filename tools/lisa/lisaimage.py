#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaimage.py - a ProFile image of Aurora68's as the file today's stand-ins for a ProFile on a real Lisa take,
# and back (docs/30-lisa-patches.md, section 7).
#
# Backstory (14 December 2026). The owner: "Would be good if people could use our build on a real Lisa." The
# build's result is a hard disk image, and a real Lisa of today mostly has, where its ProFile was, a small
# board that plays one from a memory card. Two of them are open and say what file they want: Cameo/Aphid
# (its README: a file profile.image, 5,175,296 bytes for a 5 MB drive) and ESProFile with its forerunner
# ArduinoFile (profile.image at the card's root; its notes say Cameo/Aphid's images work as they are). Both keep
# the drive's blocks one after another as the Lisa sends and gets them: 532 bytes each, the 20 tag bytes and
# then the 512 data bytes, block n at byte n * 532, no header, in the order of the drive's own block numbers.
# Aurora68's image is the same blocks in the same order in a DiskCopy 4.2 file: an 84-byte header, all the data,
# then all the tags (emu68/src/lisa/lisa_profile.c). So the change is a re-ordering and nothing else, and this
# does it both ways. The interleave, which is the Lisa OS driver's doing and not the drive's, is in neither
# file. (LisaEm's own .dc42 ProFile images are in the other order, the driver's, and are not what this
# reads or writes.)
#
# Not tried on any of those boards or on a Lisa: there was none to try it on. What was checked is that a file
# goes there and back unchanged and that the sizes are the ones their documents give. Other stand-ins keep the
# drive in a form of their own on the card (X/ProFile) or move it over a serial line with a header and the
# driver's order (BLU): not written here, for want of a way to check either.
#
#   lisaimage.py info FILE              what FILE is: its kind, its blocks, its megabytes
#   lisaimage.py to-image IN.dc42 OUT   Aurora68's image as a profile.image
#   lisaimage.py from-image IN OUT.dc42 a profile.image as Aurora68's image (for lisarun --profile, or the Pi)
#
# The image is the owner's own disk, with Apple's system on it: it is for the owner's own Lisa.
import os
import struct
import sys

sys.dont_write_bytecode = True
BLOCK, TAG, DATA, HEADER = 532, 20, 512, 84


def fail(text):
    sys.exit('lisaimage: ' + text)


def read_dc42(path):
    """(data, tags, blocks) of a DiskCopy 4.2 ProFile image."""
    with open(path, 'rb') as f:
        raw = f.read()
    if len(raw) < HEADER:
        fail('%s is too short to be a DiskCopy 4.2 image' % path)
    dsize, tsize = struct.unpack_from('>II', raw, 64)
    if raw[82] != 1 or raw[83] != 0 or raw[0] > 63:
        fail('%s is not a DiskCopy 4.2 image' % path)
    if dsize == 0 or dsize % DATA or tsize != dsize // DATA * TAG:
        fail('%s is not a ProFile image: %d data bytes and %d tag bytes, where 20 tag bytes go with every 512'
             % (path, dsize, tsize))
    if len(raw) < HEADER + dsize + tsize:
        fail('%s is cut short: %d bytes of %d' % (path, len(raw), HEADER + dsize + tsize))
    blocks = dsize // DATA
    return raw[HEADER:HEADER + dsize], raw[HEADER + dsize:HEADER + dsize + tsize], blocks


def checksum(data):
    """DiskCopy 4.2's: a sum of big-endian words, rotated right a bit after each."""
    total = 0
    for (word,) in struct.iter_unpack('>H', bytes(data[:len(data) & ~1])):
        total = (total + word) & 0xFFFFFFFF
        total = (total >> 1) | ((total & 1) << 31)
    return total


def dc42_header(blocks, data, tags):
    """the header emu68/src/lisa/lisa_profile.c's lisaProfileHeader writes, with the two checksums
    tools/lisa/lisaput.py adds (the tags' leaves the first twelve bytes out, as DiskCopy's does)."""
    name = b'ProFile'
    header = bytearray(HEADER)
    header[0] = len(name)
    header[1:1 + len(name)] = name
    struct.pack_into('>II', header, 64, blocks * DATA, blocks * TAG)
    header[80] = 0xFF
    header[81] = 0x24
    header[82] = 0x01
    struct.pack_into('>II', header, 72, checksum(data), checksum(tags[12:]))
    return bytes(header)


def kind(path):
    size = os.path.getsize(path)
    with open(path, 'rb') as f:
        head = f.read(HEADER)
    if len(head) == HEADER and head[82] == 1 and head[83] == 0 and head[0] <= 63:
        dsize, tsize = struct.unpack_from('>II', head, 64)
        if dsize and dsize % DATA == 0 and tsize == dsize // DATA * TAG and size >= HEADER + dsize + tsize:
            return 'dc42', dsize // DATA
    if size and size % BLOCK == 0:
        return 'image', size // BLOCK
    return None, 0


def megabytes(blocks):
    return '%.1f MB' % (blocks * DATA / 1048576.0)


def cmd_info(path):
    what, blocks = kind(path)
    if what == 'dc42':
        print('%s: Aurora68\'s ProFile image (DiskCopy 4.2), %d blocks, %s' % (path, blocks, megabytes(blocks)))
    elif what == 'image':
        print('%s: %d blocks of 532 bytes with no header, %s: a profile.image, if it is a ProFile at all'
              % (path, blocks, megabytes(blocks)))
    else:
        print('%s: neither kind of ProFile image' % path)
        return 1
    return 0


def cmd_to_image(src, dst):
    data, tags, blocks = read_dc42(src)
    out = bytearray(blocks * BLOCK)
    for n in range(blocks):
        out[n * BLOCK:n * BLOCK + TAG] = tags[n * TAG:(n + 1) * TAG]
        out[n * BLOCK + TAG:(n + 1) * BLOCK] = data[n * DATA:(n + 1) * DATA]
    with open(dst, 'wb') as f:
        f.write(out)
    print('%s: %d blocks, %d bytes (%s): tags then data, block after block' % (dst, blocks, len(out),
                                                                           megabytes(blocks)))
    if blocks > 30000:
        # 14 December 2026: drives past Apple's driver's 30,000 blocks (tools/lisa/edits/bigdisk.edits)
        print('lisaimage: note: %d blocks is more than Apple\'s ProFile driver takes (30,000): the system on '
              'this image has the driver built with the bigdisk patch, and the board must report %d blocks '
              'in the drive\'s identity block (see what the board\'s own notes say of sizes it can play)'
              % (blocks, blocks))
    elif blocks not in (9728, 19456):
        print('lisaimage: note: not a 5 MB (9,728 blocks) or 10 MB (19,456) drive; see what the board\'s own '
              'notes say of other sizes')
    return 0


def cmd_from_image(src, dst):
    with open(src, 'rb') as f:
        raw = f.read()
    if not raw or len(raw) % BLOCK:
        fail('%s is %d bytes, not a whole number of 532-byte blocks' % (src, len(raw)))
    if kind(src)[0] == 'dc42':
        fail('%s is a DiskCopy 4.2 image already' % src)
    blocks = len(raw) // BLOCK
    data = bytearray(blocks * DATA)
    tags = bytearray(blocks * TAG)
    for n in range(blocks):
        tags[n * TAG:(n + 1) * TAG] = raw[n * BLOCK:n * BLOCK + TAG]
        data[n * DATA:(n + 1) * DATA] = raw[n * BLOCK + TAG:(n + 1) * BLOCK]
    with open(dst, 'wb') as f:
        f.write(dc42_header(blocks, data, tags))
        f.write(data)
        f.write(tags)
    print('%s: %d blocks (%s) as a DiskCopy 4.2 image' % (dst, blocks, megabytes(blocks)))
    return 0


def main(argv):
    if len(argv) == 3 and argv[1] == 'info':
        return cmd_info(argv[2])
    if len(argv) == 4 and argv[1] == 'to-image':
        return cmd_to_image(argv[2], argv[3])
    if len(argv) == 4 and argv[1] == 'from-image':
        return cmd_from_image(argv[2], argv[3])
    sys.stderr.write('usage: lisaimage.py info FILE | to-image IN.dc42 OUT | from-image IN OUT.dc42\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
