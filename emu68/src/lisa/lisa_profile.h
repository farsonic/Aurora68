/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_profile.h — a ProFile hard disk on the Lisa's built-in parallel port (docs/28-lisa.md, section 13).
 *
 * Backstory (13 December 2026). Lisa OS installs onto a hard disk, and the Lisa 2/5's is a ProFile on the
 * parallel port VIA ($FCD901; Lisa OS addresses it at $FCD801). Written from the boot ROM's ProFile code
 * (341-0175/0176-H, $FE1F70 to $FE2144) and from Lisa OS's own driver (PROFILEASM and PROFILE in the Lisa OS
 * source, read for the protocol only). Port B: PB0 the cable (0 when a drive is there), PB1 BSY (0 busy, also on
 * CA1), PB2 enable, PB3 direction, PB4 CMD (0 asserted); port A carries the bytes, strobed by CA2 when the Lisa
 * uses register 1. The keyboard VIA's PB7 resets the drive.
 *
 * A transfer: the Lisa asserts CMD; the drive answers with a byte on port A and BSY low; the Lisa reads it,
 * writes $55 back and lets CMD go; the drive raises BSY. The answer says where the drive is: $01 ready for a
 * command, then the six command bytes (command, block high, middle, low, retries, sparing threshold); $02 a
 * read, $03 a write, $04 a write with verify; for a write the Lisa then sends 532 bytes and the drive answers
 * $06. After the last $55 the drive stays busy while it works, then raises BSY and gives four status bytes,
 * and for a read the 20 tag bytes and 512 data bytes. Block $FFFFFF is the drive's identity: its name, size
 * and spare table, from which Lisa OS learns what drive it has.
 *
 * Images: DiskCopy 4.2 with 512 data bytes and 20 tag bytes a block (9,728 blocks for a 5 MB ProFile, 19,456
 * for a 10 MB one). Times are in machine cycles (5.09376 MHz).
 *
 * 14 December 2026: the drive's own pace. The owner, with the processor's speed already his to set, asked for
 * the memory's and the disk's too, "to allow simulation of original Lisa speeds". Until then the drive took
 * half a millisecond a block, which no ProFile did. lisaProfileSetSpeed gives it a mechanism to wait for: the
 * arm moves to the block's cylinder, the disk turns until the block comes under the head, and the block is
 * read or written as it passes. The figures are those of the Seagate ST-506 a 5 MB ProFile is built on, from
 * the performance table of Seagate's ST506/ST412 OEM manual (section 1.2.3): 3,600 turns a minute, 153
 * cylinders, 4 heads, 3 ms from one track to the next, 15 ms for the arm to settle, and with settling 85 ms
 * for an average seek and 205 ms for the longest ("using fast seek algorithm"); and the ProFile's 16 blocks
 * a track, which its size gives (153 cylinders of 4 tracks of 16 are its 9,728 blocks and its spares). What
 * is a model and not a measurement: blocks lie in order round a track and from one head to the next; a seek
 * of n cylinders takes 18 ms and 1.24 ms for each cylinder past the first, a straight line from the
 * manual's one track (3 ms and the settling) to its longest seek, on which a third of the disk takes 80 ms
 * where the manual's average is 85; a write with verify takes one more turn; and the ProFile's own
 * controller, which steps the arm itself, is taken to be as quick as Seagate's table. No ProFile was timed
 * for this.
 */
#ifndef LISA_PROFILE_H
#define LISA_PROFILE_H

#include <stdint.h>

#define LISA_PROFILE_BLOCKS_5MB  9728
#define LISA_PROFILE_BLOCKS_10MB 19456
/* the most Apple's ProFile driver of Lisa OS 3.0 takes at the drive's word: a drive that says more is used as a
   5 MB ProFile (seen 14 December 2026: 30,000 blocks gave a volume of 29,992, 40,000 one of 9,720) */
#define LISA_PROFILE_BLOCKS_MAX  30000
/* and the most a Lisa OS volume holds: its allocation map's length in bytes is a 16-bit signed integer. A
   driver built with tools/lisa/edits/bigdisk.edits takes a drive up to this at its word (the same evening, for
   the owner's "100MB?"). Bigger drives than 15 MB are made in whole megabytes of 2,048 blocks, 16 to 127:
   a multiple of 16 blocks, as Lisa OS undoes the ProFile's interleave within runs of 16 */
#define LISA_PROFILE_BLOCKS_BIG  262136
#define LISA_PROFILE_MB_BIG      127
/* the blocks of a new drive of that many megabytes (5, 10, 15, or 16 to 127); 0 for any other number */
#define LISA_PROFILE_BLOCKS_FOR(mb) \
    ((mb) == 5 ? LISA_PROFILE_BLOCKS_5MB : (mb) == 10 ? LISA_PROFILE_BLOCKS_10MB : \
     (mb) == 15 ? LISA_PROFILE_BLOCKS_MAX : ((mb) >= 16 && (mb) <= LISA_PROFILE_MB_BIG) ? (mb) * 2048u : 0u)
#define LISA_PROFILE_TAG         20

struct LisaProfile {
    uint8_t *data;              /* blocks * 512 */
    uint8_t *tags;              /* blocks * 20 */
    uint32_t blocks;
    uint8_t attached;
    uint8_t changed;            /* a block was written */
    uint8_t phase;              /* where the transfer is (lisa_profile.c) */
    uint8_t bsy;                /* the BSY line: 1 not busy */
    uint8_t cmd_line;           /* CMD as last seen: 1 not asserted */
    uint8_t reset_line;
    uint8_t answer;             /* the byte put on the bus with BSY low */
    uint8_t answering;          /* the answer is on the bus */
    uint8_t after;              /* the phase the $55 leads to */
    uint8_t pending;            /* what happens at `due` */
    uint64_t due;
    uint8_t command[6];
    uint8_t ncommand;
    uint8_t buffer[4 + LISA_PROFILE_TAG + 512];
    uint16_t pos, len;
    uint32_t reads, writes;
    uint32_t speed16;           /* lisaProfileSetSpeed: 16 a ProFile's own pace, 0 no mechanism to wait for */
    uint32_t cylinder;          /* where the arm is */
    void (*written)(void *context, uint32_t block);    /* called after a block is written, or 0 */
    void *written_context;
};

void lisaProfileInit(struct LisaProfile *p);
/* a drive on the cable; data and tags stay the caller's */
void lisaProfileAttach(struct LisaProfile *p, uint8_t *data, uint8_t *tags, uint32_t blocks);
/* finds data and tags in a DiskCopy 4.2 image of whole 532-byte blocks; 0 if it is not one */
int lisaProfileImage(uint8_t *file, uint32_t size, uint8_t **data, uint8_t **tags, uint32_t *blocks);
/* writes a DiskCopy 4.2 header for an empty drive of `blocks` blocks (84 bytes; the checksums are made by
 * lisaSonyDc42Checksums when it is saved) */
void lisaProfileHeader(uint8_t *file, uint32_t blocks);

/* The drive's pace in 16ths of a ProFile's own (32 twice as fast), or 0 for a drive with no mechanism, which
 * takes half a millisecond a block: what it was before 14 December 2026, and what lisaProfileInit leaves. */
void lisaProfileSetSpeed(struct LisaProfile *p, uint32_t speed16);
/* machine cycles the mechanism takes to reach `block` and pass it once, from `now`, with the arm where it is
 * (which it moves); 0 with no mechanism. For the drive itself and its test. */
uint64_t lisaProfileMechanism(struct LisaProfile *p, uint32_t block, uint64_t now, int verify);

/* the port B lines the Lisa drives and port A's pins (the Lisa's reply when CMD rises), and the keyboard VIA's
 * PB7 */
void lisaProfileLines(struct LisaProfile *p, uint8_t port_b, uint8_t port_a, uint64_t now);
void lisaProfileResetLine(struct LisaProfile *p, int level, uint64_t now);
/* a strobed access of port A: the Lisa took the byte on the bus (write 0) or put `byte` there (write 1) */
void lisaProfileStrobe(struct LisaProfile *p, int write, uint8_t byte);
/* the byte the drive puts on port A */
uint8_t lisaProfileBus(const struct LisaProfile *p);
/* port B's PB0 (cable) and PB1 (BSY) as the drive drives them; the rest 1 */
uint8_t lisaProfilePortB(const struct LisaProfile *p);
/* runs what is due by `now`; cycles until the next thing is due, or UINT64_MAX */
void lisaProfileAdvance(struct LisaProfile *p, uint64_t now);
uint64_t lisaProfileNextEvent(const struct LisaProfile *p, uint64_t now);

#endif
