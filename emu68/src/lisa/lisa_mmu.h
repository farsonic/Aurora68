/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_mmu.h — the Apple Lisa's memory management unit, as a model any 68000 core can put on its bus
 * (docs/28-lisa.md, section 6).
 *
 * Backstory (13 December 2026). The owner asked whether Aurora68 should have an Apple Lisa mode, for the original
 * Lisa's ROMs rather than the Macintosh XL's, then for a design note on a branch of its own and the MMU's design to be
 * got under way. The MMU is the part of the Lisa nothing in Aurora68 already has: every access the 68000 makes goes
 * through it, and its segments start on 512-byte boundaries, which the ARM's 4 KiB pages cannot follow (the design
 * note, section 6.4). So it is written first, as plain C with no kernel calls, tested on the host
 * (tools/lisa_mmu_test.c), before any CPU core or board is chosen.
 *
 * What it follows. The Lisa Hardware Reference Manual of July 1981 ("The Memory Management Unit" to "Loading the MMU
 * Registers") for the design; where that preliminary manual and the machine Apple shipped could differ, LisaFPGA's
 * CPU_board.sv (a re-creation from the schematics) and MAME's lisammu.cpp (BSD-3-Clause) were read as well, and where
 * those two differ the schematic reading is followed and the note says so. No code was taken from either.
 *
 * The model.
 *  - 128 segments of 128 KiB (logical A23-A17), each 256 pages of 512 bytes (A16-A9); four contexts of 128 segment
 *    origin (SOR) and segment limit (SLR) registers, 12 bits each.
 *  - Physical = (SOR << 9) + (logical & $1FFFF), 21 bits (2 MiB): the hardware's adder drops its carry.
 *  - The limit: page + SLIM (+1 for a stack segment) carries out of 8 bits on a page beyond a normal segment, and
 *    fails to carry on a page below a stack segment.
 *  - The control bits (SLR 11-8): $4 read-only stack, $5 read-only, $6 read/write stack, $7 read/write, $9 I/O space,
 *    $F special I/O (the boot ROM and the MMU's own registers); anything else is not present (a bus error).
 *  - Supervisor accesses use context 0, user accesses the context SEG1 and SEG2 select; MMU register accesses always
 *    the SEG bits.
 *  - SETUP (set at reset): an address with bit 14 clear is special I/O, decoded from the logical address (bits 16-15:
 *    00 the ROM, 01 the MMU registers, bit 3 picking the origin (1) or the limit (0)); bit 14 set is translated as usual.
 *
 * The wide mode (14 December 2026) is not the Lisa's: no Lisa had more than 2 MiB, and this is what Aurora68 adds so
 * that a Lisa OS built from source with the memory rules (docs/29-lisa-source.md, section 5) can have more. A latch
 * beside the others ($E0E0 off, $E0E2 on; off at reset) changes three things while it is on, and nothing while off:
 *  - an origin written keeps all 16 bits, and that segment's physical address is (SOR << 9) + offset in 25 bits
 *    (32 MiB). An origin written with the latch off stays a 12-bit one wrapping at 2 MiB while the latch is on:
 *    the boot ROM's and the boot loader's segments go on working after the kernel switches the latch on.
 *    Lisa OS's own routine writes the whole 16-bit word and does its sums in 16 bits, so it needs no change.
 *  - an address whose top byte is exactly $01 is decoded in context 0, the kernel's: $01000000-$01FFFFFF are
 *    segments 128 to 255, with their own registers ($01xx8000 and $01xx8008 in setup mode). Any other top byte
 *    is ignored as the 68000's 24 address lines ignore it (Lisa programs run at $A0xxxxxx), and so is every top
 *    byte of an access in a program's context, $01 too (lisaMmuAddressFor has why).
 *  - the split, a page number written at $E0E4 (two bytes, high first; 4096 when the latch goes on) says where a
 *    wide origin's page numbers let the added memory in. Lisa OS wants its free memory in one piece between what
 *    the boot loader put at the bottom of memory and what it put at the top (the kernel's resident code, the
 *    stack, the screen), so the kernel names the first page of that top part as the split. A wide origin's pages
 *    below the split are the first 2 MiB's own; the next ones, as many as there is added memory, are the added
 *    memory; and those after are the first 2 MiB's pages from the split on. A 12-bit origin and the video
 *    address latch know nothing of it.
 * Switching the latch off (the write, a reset, or the boot ROM coming back over low memory) makes every origin a
 * 12-bit one again and forgets the split. A wide origin in the top part first goes back to the page of the first
 * 2 MiB it showed, so the kernel's own code and stack stay where they are: Lisa OS's system error goes to the
 * boot ROM, which draws the error on the screen through the first 2 MiB as it knows them, and the kernel
 * switches the latch off just before it jumps there. (Found on 14 December 2026 by provoking a system error
 * with the latch on: the ROM drew its picture into the added memory, and the screen stood still.)
 *
 * Past 15 MiB (later on 14 December 2026): a kernel built with the first memory rules stopped at 15 MiB, because
 * Lisa OS kept page numbers in 16 signed bits and the window on physical memory was the 128 segments of $01xxxxxx.
 * For a kernel whose page numbers are 32 bits (tools/lisa/edits/mem128.edits) the wide mode has four more parts,
 * none of which a kernel that does not ask for them sees:
 *  - the size as a word at $E0E6, in 128 KiB segments (1024 for 128 MiB). The byte a read of the latch gives
 *    stops at 120, and until a kernel takes more the split lets in the first 13 MiB of the added memory only:
 *    a 15 MiB kernel runs as it did on a machine with any more. A kernel takes a size by writing the word back
 *    (17 to the machine's own, with the latch on), before it writes its split and its origins.
 *  - an origin's bits 16 and up, one entry for each of the 4 x 128 segments of a Lisa, at $E400 (two bytes each,
 *    the context's 128 after one another as Lisa OS's own table of segments has them). An origin written in the
 *    wide mode takes them from there at that moment, so the kernel writes the entry and then has its routine
 *    for the MMU registers, which stays the boot loader's, write the 16 bits it knows. That routine gives a
 *    stack segment's origin as origin + length - 128 KiB summed in 16 bits; where that sum borrowed (the 16 bits
 *    written plus the first page the limit allows carry), the entry counts one less. Origins are kept to 19 bits
 *    of pages (256 MiB), whose wrap also serves a sum that borrowed with nothing above it.
 *  - a window on all of memory without registers: once a size is taken, $01000000 up to the size taken is, in
 *    context 0 and outside setup mode, the memory itself by page number, the split applied. 128 segments of
 *    16 MiB could not show more, and Lisa OS reaches a free region's header, moves segments and runs its
 *    drivers through this window. Elsewhere, and past its end, addresses decode as before.
 *  - switching the latch off also forgets the size taken, the window and the entries.
 */
#ifndef LISA_MMU_H
#define LISA_MMU_H

#include <stdint.h>

/* where a translated access goes */
enum LisaTarget {
    LISA_BUS_ERROR = 0,     /* not present, beyond the limit, or a write to a read-only segment */
    LISA_TO_RAM,            /* main memory: the physical address */
    LISA_TO_IO,             /* I/O space: the physical address */
    LISA_TO_ROM,            /* special I/O, the boot ROM: the offset in the ROM (0-$3FFF) */
    LISA_TO_MMU_REGISTER,   /* special I/O, an SOR or SLR: give the logical address to lisaMmuRegisterRead/Write */
    LISA_TO_NOTHING         /* special I/O with bit 16 set: nothing is decoded there */
};

/* what a segment's control bits make of it */
enum LisaSegmentKind {
    LISA_SEG_ABSENT = 0,
    LISA_SEG_RAM_RO_STACK,
    LISA_SEG_RAM_RO,
    LISA_SEG_RAM_RW_STACK,
    LISA_SEG_RAM_RW,
    LISA_SEG_IO,
    LISA_SEG_SPECIAL
};

/* one segment as the translation uses it, recomputed whenever its SOR or SLR is written */
struct LisaSegment {
    uint32_t base;          /* physical address of the segment's page 0: (SOR & $FFF) << 9, or SOR << 9 (wide) */
    uint32_t wrap;          /* the physical address is kept to these bits: $1FFFFF, or $1FFFFFF (wide) */
    uint8_t first_page;     /* the pages first_page..last_page may be used (always some: a limit never empties a */
    uint8_t last_page;      /* segment, the smallest has one page) */
    uint8_t kind;           /* enum LisaSegmentKind */
    uint8_t writable;
};

#define LISA_SEGMENTS 256   /* 128 the Lisa's, and 128 more behind the wide mode's top byte $01 */
#define LISA_SPLIT_NONE 4096    /* the split at 2 MiB: the added memory follows the Lisa's own */
#define LISA_BASE_BYTES 0x200000u       /* the Lisa's own 2 MiB, which the added memory follows in the RAM */
#define LISA_WIDE_WRAP 0x0fffffffu      /* a wide origin's physical address is kept to these bits (256 MiB) */
#define LISA_OLD_SEGMENTS 120           /* the most the size byte says, and what the split lets in untold: 15 MiB */
#define LISA_WINDOW 0x01000000u         /* where the window on all of memory begins */
#define LISA_HIGH_ENTRIES 512           /* the entries at $E400: 4 contexts of 128 segments */

struct LisaMmu {
    uint16_t sor[4][LISA_SEGMENTS];
    uint16_t slr[4][LISA_SEGMENTS];
    struct LisaSegment segment[4][LISA_SEGMENTS];
    uint8_t sor_wide[4][LISA_SEGMENTS];     /* 1: this origin was written in the wide mode, and is 16 bits and more */
    uint8_t sor_top[4][LISA_SEGMENTS];      /* such an origin's bits 16 to 18, as taken when it was written */
    uint8_t high[LISA_HIGH_ENTRIES];        /* the entries at $E400: bits 16 up for the next origin written */
    uint8_t seg_bits;       /* SEG1 in bit 0, SEG2 in bit 1: the user context */
    uint8_t setup;          /* the SETUP latch: 1 from reset until the boot ROM clears it */
    uint8_t wide;           /* the wide mode's latch: 0 from reset until a kernel built for it sets it */
    uint16_t split;         /* the wide mode's split, in pages */
    uint8_t size_high;      /* the high byte of a size being written at $E0E6 */
    uint32_t extra;         /* the memory past 2 MiB, in bytes */
    uint32_t taken;         /* what of it the split lets in: 13 MiB at most until a kernel takes a size */
    uint32_t window;        /* the window's length in bytes; 0 until a kernel takes a size */
    uint32_t below;         /* a larger screen's bytes seen in segment 124 (lisaMmuSetBelow); 0 for none */
    uint32_t below_ram;     /* and where in the RAM they begin */
};

void lisaMmuInit(struct LisaMmu *mmu);      /* power on: registers clear (not present), context 0, SETUP set */
void lisaMmuReset(struct LisaMmu *mmu);     /* the 68000's RESET line: SETUP set and SEG1, SEG2 clear; registers kept
                                               (the wide mode off) */

/* the system control latches in I/O space ($E008-$E013: SEG1, SEG2, SETUP; $E0E0-$E0E3: the wide mode), set or
   cleared by any access at their address; 1 if the address was one of them */
int lisaMmuControlAccess(struct LisaMmu *mmu, uint32_t io_address);

/* 16 December 2026: Aurora68's larger screen when one segment cannot map it (lisa_board.h, lisaSetDesktop). Its
   block (the 512 bytes Lisa OS keeps below a screen, the screen, a page after it) ends at $FC0000, where the I/O
   space begins: segment 125 maps the last 128 KiB, and the first `bytes` are seen at the top of segment 124, in
   every context, on the pages that lie past that segment's own limit (Lisa OS keeps its shared libraries' data
   there, 14 KiB of it). ram is where those bytes begin in the RAM. 0, 0 for none, as at lisaMmuInit and reset */
void lisaMmuSetBelow(struct LisaMmu *mmu, uint32_t bytes, uint32_t ram);
/* the wide mode's latch, for the board: the boot ROM's overlay switches it off (lisa_board.c) */
void lisaMmuSetWide(struct LisaMmu *mmu, int on);
/* the memory past 2 MiB, in bytes (0 at lisaMmuInit), a multiple of 128 KiB */
void lisaMmuSetExtra(struct LisaMmu *mmu, uint32_t bytes);
/* the split's two bytes at $E0E4 and $E0E5; a write counts only while the latch is on */
uint8_t lisaMmuSplitRead(const struct LisaMmu *mmu, int low_byte);
void lisaMmuSplitWrite(struct LisaMmu *mmu, int low_byte, uint8_t value);
/* the size's two bytes at $E0E6 and $E0E7, in 128 KiB segments; a write of the low byte takes the size written
   (the latch on, more than 2 MiB, no more than there is) and opens the window */
uint8_t lisaMmuSizeRead(const struct LisaMmu *mmu, int low_byte);
void lisaMmuSizeWrite(struct LisaMmu *mmu, int low_byte, uint8_t value);
/* the byte a read of the latch gives: the size in 128 KiB segments, 120 at most */
uint8_t lisaMmuSizeByte(const struct LisaMmu *mmu);
/* the origins' high bits at $E400-$E7FF: offset is 0 to 1023, the odd bytes hold the bits; a write counts only
   while the latch is on */
uint8_t lisaMmuHighRead(const struct LisaMmu *mmu, uint32_t offset);
void lisaMmuHighWrite(struct LisaMmu *mmu, uint32_t offset, uint8_t value);

/* an address outside the window: 24 bits, or 25 with bit 24 set for the wide mode's $01xxxxxx */
static inline uint32_t lisaMmuFold(const struct LisaMmu *mmu, uint32_t logical)
{
    return (mmu->wide && (logical >> 24) == 1) ? (logical & 0x1ffffff) : (logical & 0xffffff);
}

/* the address as the MMU decodes it: whole inside the window on all of memory, else as lisaMmuFold has it */
static inline uint32_t lisaMmuAddress(const struct LisaMmu *mmu, uint32_t logical)
{
    return logical - LISA_WINDOW < mmu->window ? logical : lisaMmuFold(mmu, logical);
}

/* the context an access uses: 0 for the supervisor, else the one the SEG bits select */
static inline int lisaMmuContext(const struct LisaMmu *mmu, int supervisor)
{
    return supervisor ? 0 : mmu->seg_bits;
}

/* the address of one access as the MMU decodes it. The top byte counts in context 0 only, where the kernel has its
 * window: a program in a context of its own gets the 68000's 24 address lines whatever it has put in the top byte,
 * as on any Lisa. (14 December 2026: the Pascal class library keeps a number in the top byte of the pointers in a
 * class's table, 1 among them; a program written with the Toolkit, Lisa Calendar, followed one to $01F7D100, the
 * wide mode took it for segment 251, and the bus error ended in system error 10201.) */
static inline uint32_t lisaMmuAddressFor(const struct LisaMmu *mmu, uint32_t logical, int supervisor)
{
    return lisaMmuContext(mmu, supervisor) != 0 ? (logical & 0xffffff) : lisaMmuAddress(mmu, logical);
}

/* translates one access (any 32-bit address: lisaMmuAddressFor is applied); *out gets the address for the target (see
   enum LisaTarget), which for LISA_TO_MMU_REGISTER and LISA_TO_NOTHING is the address as decoded */
enum LisaTarget lisaMmuTranslate(const struct LisaMmu *mmu, uint32_t logical, int write, int supervisor,
                                 uint32_t *out);

/* the MMU registers, at a logical address lisaMmuTranslate sent to LISA_TO_MMU_REGISTER. A read gives the 12 bits with
   the video state ROM's serial number bit in bit 15 (a 16-bit origin reads back whole); a write takes the bytes
   mask selects ($FF00, $00FF or $FFFF) */
uint16_t lisaMmuRegisterRead(const struct LisaMmu *mmu, uint32_t logical, int serial_bit);
void lisaMmuRegisterWrite(struct LisaMmu *mmu, uint32_t logical, uint16_t value, uint16_t mask);

#endif
