/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_sony.h — the Lisa 2/5's 3.5-inch Sony drive (400 KB, single-sided GCR) and the disk in it.
 *
 * Backstory (13 December 2026). The Lisa 2/5's floppy controller drives the Sony exactly as the Macintosh's IWM
 * does, through the 6504 disk ROM (341-0290-B): the four stepper phase lines are the drive's CA0, CA1, CA2 and
 * LSTRB, the head select line is SEL. CA2-CA0 and SEL choose one of sixteen status bits ("sense"), which the
 * drive puts on its write-protect line, where the state machine shifts it into bit 7 of its register; a rising
 * LSTRB writes CA2 into one of eight controls (step direction, step, motor, eject, clear disk-changed). The
 * register numbers here are SEL CA2 CA1 CA0, as in MAME's mac_floppy_device (read for the numbering, BSD-3).
 *
 * The drive regulates its own speed (five zones of sixteen tracks, 12 down to 8 sectors, 407 to 613 rpm) and
 * the bit cell is 2 us, 8 clocks of the 4 MHz state machine. A track is made from the image when the head gets
 * there: self-sync bytes, then per sector an address field (D5 AA 96, track, sector, side, format, checksum,
 * DE AA) and a data field (D5 AA AD, sector, the 12 tag bytes and 512 data bytes nibblised 6-and-2 with their
 * three running checksums, DE AA), sectors 2:1 interleaved. Writes go into the track's bits and are decoded back
 * into the image when the head leaves the track or the motor stops.
 *
 * Images: DiskCopy 4.2 (84-byte header, data, then 12 tag bytes a sector) or bare 409,600 bytes (tags zero).
 *
 * Later the same day: the drive is an 800 KB double-sided one, as Lisa OS 3 and the disk ROM both support (the
 * ROM reads the SIDES status and writes format $22), because one of the Office System 3 disks is 800 KB. It
 * reads 400 KB disks as such a drive does. SEL picks the side to read or write, as on the Macintosh. An 800 KB
 * image holds each track's side 0, then its side 1 (the Macintosh's order; Lisa OS numbers its blocks its own
 * way, side 0 from the outside in and side 1 from the inside out, and asks for side, track and sector).
 * Times are in state machine clocks (4 MHz, the floppy controller's own clock).
 *
 * 14 December 2026: `written` tells the machine's owner which block of the image a decoded track changed, so
 * that the Pi's kernel can send just those sectors of the image file back to the card (psmac_lisa.c).
 */
#ifndef LISA_SONY_H
#define LISA_SONY_H

#include <stdint.h>

#define LISA_SONY_SECTORS     800              /* a side */
#define LISA_SONY_TRACKS      80
#define LISA_SONY_TRACK_BITS  73728            /* the longest track (407 rpm), rounded up */
#define LISA_SONY_CELL        8                /* state machine clocks per bit cell */

struct LisaSony {
    uint8_t *data;              /* sides * LISA_SONY_SECTORS * 512, the caller's */
    uint8_t *tags;              /* sides * LISA_SONY_SECTORS * 12, the caller's, or 0 */
    uint8_t sides;              /* the disk's: 1 (400 KB) or 2 (800 KB) */
    uint8_t inserted;
    uint8_t wprot;
    uint8_t changed;            /* the image was written since lisaSonyTakeChanged */
    uint8_t motor;              /* 1: spinning */
    uint8_t dir;                /* 0: steps go to higher tracks */
    uint8_t track;
    uint8_t dskchg;             /* 1: a disk went in (the "disk switched" status), until cleared */
    uint8_t lines;              /* CA0 CA1 CA2 LSTRB in bits 0-3 */
    uint8_t sel;
    uint8_t one_side;           /* 1: the drive is a single-sided 400 KB one (a Lisa 2/5's, 2/10's); 0: double */
    uint8_t track_dirty;        /* the cached track's bits were written */
    int16_t cached;             /* the track in bits[], -1 none */
    uint8_t cached_head;        /* and its side */
    uint32_t nbits;             /* its length */
    uint64_t motor_since;       /* when the motor was switched on */
    uint64_t ejected_at;
    /* a block of the image (data, and tags if it has them) was changed by a decoded track; 0: nobody asks */
    void (*written)(void *context, uint32_t block);
    void *written_context;
    uint32_t bits[LISA_SONY_TRACK_BITS / 32];
};

void lisaSonyInit(struct LisaSony *s);
/* a disk goes in: data and tags as lisaSonyImage found them, sides as it returned */
void lisaSonyInsert(struct LisaSony *s, uint8_t *data, uint8_t *tags, int sides, int writable);
void lisaSonyEject(struct LisaSony *s);
/* finds data and tags in an image file (DiskCopy 4.2, or bare, of 400 or 800 KB); returns the disk's sides, 0 if
 * it is none of these */
int lisaSonyImage(uint8_t *file, uint32_t size, uint8_t **data, uint8_t **tags);
/* rewrites a DiskCopy 4.2 header's checksums after the data or tags changed */
void lisaSonyDc42Checksums(uint8_t *file);

/* the lines from the controller: CA0-CA2 and LSTRB (bits 0-3), SEL */
void lisaSonyLines(struct LisaSony *s, uint8_t lines, int sel, uint64_t now);
/* the sense line (on the write-protect input) */
int lisaSonySense(struct LisaSony *s, uint64_t now);
/* the bit under the head in cell `cell` (now / LISA_SONY_CELL); 0 with no disk or the motor off */
int lisaSonyBit(struct LisaSony *s, uint64_t cell);
/* the controller writes `bit` (1: a flux change) into cell `cell` */
void lisaSonyWriteBit(struct LisaSony *s, uint64_t cell, int bit);
/* decode a written track back into the image */
void lisaSonyFlush(struct LisaSony *s);

/* host-independent helpers, also for the tests */
int lisaSonySectorsOnTrack(int track);
int lisaSonyFirstSector(int track);
void lisaSonyEncodeSector(const uint8_t tag[12], const uint8_t data[512], uint8_t out[703]);
int lisaSonyDecodeSector(const uint8_t in[703], uint8_t tag[12], uint8_t data[512]);

#endif
