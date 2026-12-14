/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_mmu.c — the Apple Lisa's memory management unit (lisa_mmu.h; docs/28-lisa.md, section 6).
 *
 * Backstory (13 December 2026): written first of the Lisa mode, before its CPU core or its board, because every
 * access goes through it and nothing in Aurora68 does what it does; lisa_mmu.h says what it follows. Plain C99 with no
 * kernel calls, so tools/lisa_mmu_test.c runs it on the host.
 */
#include "lisa_mmu.h"

#include <string.h>

/* control bits (SLR 11-8, active low on the board: _MEM, _IO, _RO, _STK) to what the segment is */
static const uint8_t kind_of_control[16] = {
    LISA_SEG_ABSENT, LISA_SEG_ABSENT, LISA_SEG_ABSENT, LISA_SEG_ABSENT,             /* $0-$3: unpredictable */
    LISA_SEG_RAM_RO_STACK, LISA_SEG_RAM_RO, LISA_SEG_RAM_RW_STACK, LISA_SEG_RAM_RW, /* $4-$7 */
    LISA_SEG_ABSENT, LISA_SEG_IO, LISA_SEG_ABSENT, LISA_SEG_ABSENT,                 /* $9: I/O space */
    LISA_SEG_ABSENT, LISA_SEG_ABSENT, LISA_SEG_ABSENT, LISA_SEG_SPECIAL             /* $C: not present; $F special */
};

static void computeSegment(struct LisaMmu *mmu, int context, int number)
{
    struct LisaSegment *s = &mmu->segment[context][number];
    uint16_t slr = mmu->slr[context][number] & 0xfff;
    uint8_t slim = slr & 0xff;

    if (mmu->sor_wide[context][number]) {
        s->base = (uint32_t)mmu->sor[context][number] << 9;
        s->wrap = 0x1ffffff;
    } else {
        s->base = (uint32_t)(mmu->sor[context][number] & 0xfff) << 9;
        s->wrap = 0x1fffff;
    }
    s->kind = kind_of_control[slr >> 8];
    s->writable = (s->kind == LISA_SEG_RAM_RW || s->kind == LISA_SEG_RAM_RW_STACK || s->kind == LISA_SEG_IO
                   || s->kind == LISA_SEG_SPECIAL);
    if (s->kind == LISA_SEG_RAM_RO_STACK || s->kind == LISA_SEG_RAM_RW_STACK) {
        /* page + SLIM + 1 must carry: page >= 255 - SLIM */
        s->first_page = (uint8_t)(255 - slim);
        s->last_page = 255;
    } else {
        /* page + SLIM must not carry: page <= 255 - SLIM */
        s->first_page = 0;
        s->last_page = (uint8_t)(255 - slim);
    }
}

void lisaMmuInit(struct LisaMmu *mmu)
{
    int c, n;

    memset(mmu, 0, sizeof(*mmu));
    mmu->split = LISA_SPLIT_NONE;
    for (c = 0; c < 4; c++) {
        for (n = 0; n < LISA_SEGMENTS; n++) {
            computeSegment(mmu, c, n);
        }
    }
    lisaMmuReset(mmu);
}

void lisaMmuReset(struct LisaMmu *mmu)
{
    mmu->setup = 1;
    mmu->seg_bits = 0;
    /* what follows a reset is the boot ROM, which knows 12-bit origins only */
    lisaMmuSetWide(mmu, 0);
}

void lisaMmuSetWide(struct LisaMmu *mmu, int on)
{
    uint32_t added, top;
    int c, n;

    if (on) {
        mmu->wide = 1;
        return;
    }
    if (!mmu->wide) {
        return;
    }
    added = mmu->extra >> 9;
    top = mmu->split + added;       /* the first page number of the top part */
    mmu->wide = 0;
    mmu->split = LISA_SPLIT_NONE;
    for (c = 0; c < 4; c++) {
        for (n = 0; n < LISA_SEGMENTS; n++) {
            if (mmu->sor_wide[c][n]) {
                /* a segment of the top part goes back to the page of the first 2 MiB it showed: the code that
                   switches the latch off for the boot ROM is in one, and its stack in another */
                if (mmu->sor[c][n] >= top) {
                    mmu->sor[c][n] = (uint16_t)(mmu->sor[c][n] - added);
                }
                mmu->sor_wide[c][n] = 0;
                mmu->sor[c][n] &= 0xfff;
                computeSegment(mmu, c, n);
            }
        }
    }
}

void lisaMmuSetExtra(struct LisaMmu *mmu, uint32_t bytes)
{
    mmu->extra = bytes;
}

uint8_t lisaMmuSplitRead(const struct LisaMmu *mmu, int low_byte)
{
    return (uint8_t)(low_byte ? mmu->split : mmu->split >> 8);
}

void lisaMmuSplitWrite(struct LisaMmu *mmu, int low_byte, uint8_t value)
{
    uint16_t v = low_byte ? (uint16_t)((mmu->split & 0xff00) | value) : (uint16_t)((mmu->split & 0x00ff) | value << 8);

    if (mmu->wide) {
        mmu->split = v > LISA_SPLIT_NONE ? LISA_SPLIT_NONE : v;
    }
}

int lisaMmuControlAccess(struct LisaMmu *mmu, uint32_t io_address)
{
    switch (io_address & 0xfffe) {
        case 0xe008:
            mmu->seg_bits &= ~1;
            return 1;
        case 0xe00a:
            mmu->seg_bits |= 1;
            return 1;
        case 0xe00c:
            mmu->seg_bits &= ~2;
            return 1;
        case 0xe00e:
            mmu->seg_bits |= 2;
            return 1;
        case 0xe010:
            mmu->setup = 1;
            return 1;
        case 0xe012:
            mmu->setup = 0;
            return 1;
        case 0xe0e0:
            lisaMmuSetWide(mmu, 0);
            return 1;
        case 0xe0e2:
            lisaMmuSetWide(mmu, 1);
            return 1;
        default:
            return 0;
    }
}

/* special I/O is decoded from the logical address, not the translated one (bits 16-15 into a 2-to-4 decoder) */
static enum LisaTarget special(uint32_t logical, uint32_t *out)
{
    switch ((logical >> 15) & 3) {
        case 0:
            *out = logical & 0x3fff;
            return LISA_TO_ROM;
        case 1:
            *out = logical;
            return LISA_TO_MMU_REGISTER;
        default:
            *out = logical;
            return LISA_TO_NOTHING;
    }
}

enum LisaTarget lisaMmuTranslate(const struct LisaMmu *mmu, uint32_t logical, int write, int supervisor,
                                 uint32_t *out)
{
    const struct LisaSegment *s;
    uint8_t page;

    logical = lisaMmuAddress(mmu, logical);
    if (mmu->setup && !(logical & 0x4000)) {
        return special(logical, out);
    }
    s = &mmu->segment[lisaMmuContext(mmu, supervisor)][logical >> 17];
    page = (uint8_t)(logical >> 9);
    switch (s->kind) {
        case LISA_SEG_SPECIAL:
            /* no limit: the special cycle's latch does not look at the limit check */
            return special(logical, out);
        case LISA_SEG_ABSENT:
            return LISA_BUS_ERROR;
        default:
            break;
    }
    if (page < s->first_page || page > s->last_page || (write && !s->writable)) {
        return LISA_BUS_ERROR;
    }
    *out = (s->base + (logical & 0x1ffff)) & s->wrap;
    if (s->kind == LISA_SEG_IO) {
        return LISA_TO_IO;
    }
    if (s->wrap != 0x1fffff) {
        /* a wide origin counts pages with the added memory let in at the split (lisa_mmu.h) */
        uint32_t split = (uint32_t)mmu->split << 9;

        if (*out >= split) {
            *out = *out - split < mmu->extra ? 0x200000 + (*out - split) : *out - mmu->extra;
        }
    }
    return LISA_TO_RAM;
}

uint16_t lisaMmuRegisterRead(const struct LisaMmu *mmu, uint32_t logical, int serial_bit)
{
    int number = (int)(lisaMmuAddress(mmu, logical) >> 17);
    uint16_t v = (logical & 8) ? mmu->sor[mmu->seg_bits][number] : mmu->slr[mmu->seg_bits][number];

    if ((logical & 8) && mmu->sor_wide[mmu->seg_bits][number]) {
        return v;
    }
    return (uint16_t)((v & 0xfff) | (serial_bit ? 0x8000 : 0));
}

void lisaMmuRegisterWrite(struct LisaMmu *mmu, uint32_t logical, uint16_t value, uint16_t mask)
{
    int number = (int)(lisaMmuAddress(mmu, logical) >> 17);
    uint16_t *r = (logical & 8) ? &mmu->sor[mmu->seg_bits][number] : &mmu->slr[mmu->seg_bits][number];

    *r = (uint16_t)((*r & ~mask) | (value & mask));
    if (logical & 8) {
        mmu->sor_wide[mmu->seg_bits][number] = mmu->wide;
    }
    if (!(logical & 8) || !mmu->wide) {
        *r &= 0xfff;
    }
    computeSegment(mmu, mmu->seg_bits, number);
}
