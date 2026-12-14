#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisafs.py - reads the Lisa's file system (Lisa OS 3, the Workshop's version 17 volumes) from a DiskCopy 4.2
# image of a floppy (12-byte tags) or a ProFile (20-byte tags), as the first piece of the one-command build
# (docs/29-lisa-source.md, section 3).
#
# Backstory (14 December 2026). Written for this project from what the volumes themselves show, checked against
# the record layouts in Lisa OS's own source, which may be read but not passed on; nothing here is copied from it,
# nor from LisaEm (GPL-3) or the community build (no licence). What it knows:
#  - every block carries a tag; the file id is at tag bytes 4-5 (signed: positive for a file's data pages, 1 for
#    the volume's MDDF, -n for file n's hint page, $AAAA and $BBBB for the boot blocks); the page of the file is at
#    bytes 6-7 on a floppy and 12-13 on a ProFile;
#  - the MDDF (the volume's master record) holds the volume name, the first block of the file system, the counts
#    and the catalog's s-file number and root page;
#  - a tag also links each page to the file's previous and next pages by their page numbers on the volume (two
#    bytes on a floppy, three on a ProFile), which tells each block's page; a floppy's pages follow one another
#    from the volume's first block, a ProFile's are spread by its driver's interleave, learnt here from the links;
#  - the catalog is a B-tree of 2,048-byte nodes (four pages). A node lists its records' offsets from its end
#    backwards, after a count of records; a file's record is a 36-byte key (length, parent, a 32-byte name) and
#    a type byte of 3, its s-file number, dates in seconds from 1901 and its length in bytes.
# A file is read here by gathering the blocks tagged with its s-file number in page order and cutting them to its
# length: simple, and independent of the file maps. Only pages the volume's allocation bitmap (one bit a page, the
# lowest bit first) marks in use count: a deleted file's pages keep their tags until they are used again, and a
# later file may get the same s-file number (found on 14 December 2026, when an object made again read back as
# an older one's pages). Writing is tools/lisa/lisaput.py.
#
#   lisafs.py IMAGE                 the volume and its files
#   lisafs.py IMAGE get NAME OUT    one file's data
#   lisafs.py IMAGE getall DIR      every file, names made safe for the host
import datetime
import os
import struct
import sys


class LisaVolume:
    def __init__(self, path):
        with open(path, 'rb') as f:
            image = f.read()
        if len(image) < 84 or image[82:84] != b'\x01\x00':
            raise ValueError('%s: not a DiskCopy 4.2 image' % path)
        data_size, tag_size = struct.unpack('>II', image[64:72])
        self.blocks = data_size // 512
        self.tag_bytes = tag_size // self.blocks if self.blocks else 0
        if self.tag_bytes not in (12, 20):
            raise ValueError('%s: %d-byte tags; a Lisa volume has 12 (floppy) or 20 (ProFile)' % (path, self.tag_bytes))
        self.data = image[84:84 + data_size]
        self.tags = image[84 + data_size:84 + data_size + tag_size]
        self.page_at = 6 if self.tag_bytes == 12 else 12
        self.mddf_block = None
        for b in range(self.blocks):
            if self.file_id(b) == 1 and self.page(b) == 0:
                self.mddf_block = b
                break
        if self.mddf_block is None:
            raise ValueError('%s: no MDDF (not a Lisa file system, or not initialised)' % path)
        self.read_mddf()
        self.map_pages()

    def block(self, b):
        return self.data[b * 512:(b + 1) * 512]

    def tag(self, b):
        return self.tags[b * self.tag_bytes:(b + 1) * self.tag_bytes]

    def file_id(self, b):
        return struct.unpack('>h', self.tag(b)[4:6])[0]

    def page(self, b):
        return struct.unpack('>H', self.tag(b)[self.page_at:self.page_at + 2])[0]

    def links(self, b):
        t = self.tag(b)
        if self.tag_bytes == 12:
            fwd, back = struct.unpack('>HH', t[8:12])
            fwd, back = fwd & 0x7ff, back & 0x7ff
            none = 0x7ff
        else:
            fwd = int.from_bytes(t[14:17], 'big')
            back = int.from_bytes(t[17:20], 'big')
            none = 0xffffff
        return (None if fwd == none else fwd), (None if back == none else back)

    def map_pages(self):
        """Each block's page on the volume, from its neighbours' links, and the page-to-block map."""
        self.page_block = {0: self.mddf_block}
        known = {}
        for b in range(self.blocks):
            if self.file_id(b) in (0, -21846, -17477):      # free, and the boot blocks: not in the file system
                continue
            fwd, back = self.links(b)
            if back is not None:
                known[b] = back + 1
            elif fwd is not None:
                known[b] = fwd - 1
        if self.tag_bytes == 12:
            for b in range(self.blocks):
                self.page_block[b - self.first_block] = b
            return
        # a ProFile: logical block = page + base, and within each run of 16 the driver moves the low four bits.
        # base and the 16 moves are learnt from the blocks whose page the links give.
        best = None
        for base in range(0, 64):
            moves = {}
            good = 0
            for b, p in known.items():
                logical = p + base
                if logical >> 4 != b >> 4:
                    continue
                if moves.setdefault(logical & 15, b & 15) == b & 15:
                    good += 1
            if best is None or good > best[0]:
                best = (good, base, moves)
        good, base, moves = best
        for p in range(self.block_count):
            logical = p + base
            if (logical & 15) in moves and (logical & ~15) + moves[logical & 15] < self.blocks:
                self.page_block[p] = (logical & ~15) + moves[logical & 15]
        self.interleave = (base, [moves.get(i) for i in range(16)], good, len(known))

    def page_data(self, p):
        b = self.page_block.get(p)
        return self.block(b) if b is not None else b'\0' * 512

    def read_mddf(self):
        m = self.block(self.mddf_block)
        word = lambda o: struct.unpack('>H', m[o:o + 2])[0]
        long = lambda o: struct.unpack('>I', m[o:o + 4])[0]
        self.fs_version = word(0)
        self.name = m[13:13 + min(m[12], 32)].decode('mac_roman')
        self.created = long(88)
        self.first_block = long(108)
        self.block_count = long(120)
        self.block_size = word(124)
        self.data_size = word(126)
        self.file_count = word(176)
        self.free_count = long(186)
        self.root_sfile = word(190)
        self.root_page = long(302)
        self.tree_depth = word(306)
        self.bitmap_page = long(136)
        self.bitmap_bits = long(140)
        self.bitmap_pages = word(146)

    def page_in_use(self, p):
        """From the allocation bitmap; True where the volume has none that can be read."""
        if not hasattr(self, 'used'):
            ok = 0 < self.bitmap_pages < 64 and 0 < self.bitmap_bits <= self.bitmap_pages * 4096
            self.used = (b''.join(self.page_data(self.bitmap_page + i) for i in range(self.bitmap_pages))
                         if ok else None)
        if self.used is None or p >= self.bitmap_bits:
            return True
        return bool(self.used[p >> 3] >> (p & 7) & 1)

    def catalog(self):
        """The file records of every catalog leaf: (name, s-file, created, modified, length)."""
        block_page = {b: p for p, b in self.page_block.items()}
        starts = sorted(block_page[b] for b in range(self.blocks)
                        if self.file_id(b) == self.root_sfile and self.page(b) % 4 == 0 and b in block_page)
        files = []
        for first in starts:
            node = b''.join(self.page_data(first + i) for i in range(4))
            count = struct.unpack('>H', node[2036:2038])[0]
            if node[2046] != 0 or count > 200:
                continue                    # an index node, or not a node
            for i in range(count):
                at = struct.unpack('>H', node[2034 - 2 * i:2036 - 2 * i])[0]
                if at + 64 > 2034 or node[at] != 0x24:
                    continue
                name = node[at + 3:at + 35].split(b'\0')[0].decode('mac_roman')
                record = node[at + 36:at + 64]
                if record[0] != 3 or not name:
                    continue
                sfile, created, modified, length = struct.unpack('>HIII', record[2:16])
                files.append((name, sfile, created, modified, length))
        return sorted(files, key=lambda f: f[0].lower())

    def read_file(self, sfile, length):
        block_page = {b: p for p, b in self.page_block.items()}
        pages = {}
        for b in range(self.blocks):
            if self.file_id(b) == sfile and (b not in block_page or self.page_in_use(block_page[b])):
                pages[self.page(b)] = self.block(b)
        out = b''.join(pages.get(p, b'\0' * 512) for p in range(max(pages) + 1)) if pages else b''
        return out[:length]


def lisa_date(seconds):
    if seconds == 0 or seconds & 0x80000000 and seconds == 0x80000000:
        return '-'
    return (datetime.datetime(1901, 1, 1) + datetime.timedelta(seconds=seconds)).strftime('%Y-%m-%d %H:%M')


def safe_name(name):
    return ''.join(c if c.isalnum() or c in '.-_{}!$' else '_' for c in name) or '_'


def main(argv):
    if len(argv) < 2:
        print(__doc__ if __doc__ else 'lisafs.py IMAGE [get NAME OUT | getall DIR]')
        return 2
    vol = LisaVolume(argv[1])
    files = vol.catalog()
    if len(argv) == 2:
        print('volume "%s": file system version %d, %d blocks of %d (data %d) from block %d, MDDF at block %d' %
              (vol.name, vol.fs_version, vol.block_count, vol.block_size, vol.data_size, vol.first_block,
               vol.mddf_block))
        print('created %s; %d files, %d pages free; catalog s-file %d, root page %d, depth %d' %
              (lisa_date(vol.created), vol.file_count, vol.free_count, vol.root_sfile, vol.root_page,
               vol.tree_depth))
        for name, sfile, created, modified, length in files:
            print('%9d  %s  %4d  %s' % (length, lisa_date(modified), sfile, name))
        return 0
    if argv[2] == 'get' and len(argv) == 5:
        for name, sfile, created, modified, length in files:
            if name.lower() == argv[3].lower():
                with open(argv[4], 'wb') as f:
                    f.write(vol.read_file(sfile, length))
                return 0
        print('lisafs: no file "%s" on "%s"' % (argv[3], vol.name), file=sys.stderr)
        return 1
    if argv[2] == 'getall' and len(argv) == 4:
        os.makedirs(argv[3], exist_ok=True)
        for name, sfile, created, modified, length in files:
            with open(os.path.join(argv[3], safe_name(name)), 'wb') as f:
                f.write(vol.read_file(sfile, length))
        print('%d files to %s' % (len(files), argv[3]))
        return 0
    print('lisafs.py IMAGE [get NAME OUT | getall DIR]', file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
