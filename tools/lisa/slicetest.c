/* SPDX-License-Identifier: MPL-2.0
 *
 * slicetest.c - the test of native calls taken in turns (emu68/src/lisa/lisa_board.c, nativeCall;
 * LISA_NATIVE_SLICED), on the host.
 *
 * Backstory (15 December 2026). The owner: "W[e] need to fix using the ARM CPU stopping the 68K". A Lisa program's
 * ARM call used to keep the 68000 from its interrupts for as long as the ARM ran. The Pi's kernel now runs a
 * call in slices and sets it aside between them (psmac_native.c); the board puts the program back on its
 * instruction, the 68000 takes its interrupts, and the instruction's next run goes on with the call. No ARM
 * runs here: a stand-in for the host sets a call aside nine times and ends it the tenth, saying that each slice
 * took 5 ms, and a few 68000 instructions in RAM make the call with the vertical retrace's interrupt on. What is
 * checked: the interrupt is taken in the middle of the call, with D0 and the block as the program left them;
 * the call is gone on with, not made again; the program's block comes back once, at the end, with D0 the
 * status; the ARM's time is the 68000's; the host is told when a call may be set aside; a call from elsewhere
 * and a reset forget the one set aside.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_board.h"
#include "musashi/m68k.h"

static int failures;
static int checks;

static void check(const char *what, long got, long want)
{
    checks++;
    if (got != want) {
        printf("FAILED: %s: %ld, wanted %ld\n", what, got, want);
        failures++;
    }
}

static uint32_t rdLong(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static uint32_t rdWord(const uint8_t *p)
{
    return (uint32_t)p[0] << 8 | p[1];
}

static void wrLong(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void wrWord(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

/* ---------------- the stand-in host ---------------- */

#define SLICES 10
#define SLICE_US 5000u

static int calls, mores, forgets, slice_allowed, slice_refused;
static int left;                        /* slices still to come of the call set aside */
static int retrace_on;                  /* the first slice lets the retrace interrupt in */

static int standIn(struct LisaMachine *m, uint8_t *block)
{
    calls++;
    if (rdWord(block + 4) != 2) {       /* not a CALL */
        wrWord(block + 6, 0);
        return 0;
    }
    if (!m->native_slice) {
        slice_refused++;
        wrLong(block + 44, 0x1234);
        wrWord(block + 6, 0);
        m->native_us = 1000;
        return 0;
    }
    slice_allowed++;
    left = SLICES - 1;
    if (retrace_on) {
        lisaVideoMask(&m->video, 0);
    }
    m->native_us = SLICE_US;
    return LISA_NATIVE_SLICED;
}

static int standInMore(struct LisaMachine *m, uint8_t *block)
{
    if (block == 0) {
        forgets++;
        left = 0;
        return 0;
    }
    mores++;
    m->native_us = SLICE_US;
    if (--left > 0) {
        return LISA_NATIVE_SLICED;
    }
    wrLong(block + 44, 0x5678);         /* the result, and the call's whole time */
    wrLong(block + 48, SLICES * SLICE_US);
    wrWord(block + 6, 0);
    return 0;
}

/* ---------------- 68000 code in RAM ---------------- */

#define CODE 0x1000u
#define HANDLER 0x1800u
#define NBLOCK 0x3000u
#define COUNT 0x3100u                   /* interrupts taken */
#define SEEN_RESULT 0x3104u             /* the block's result_lo when the interrupt came */
#define SEEN_D0 0x3108u                 /* D0's word then */
#define RESULT 0x310au                  /* D0 after the call */

static uint8_t *ram;

static void put(uint32_t at, const uint16_t *code, unsigned n)
{
    for (unsigned i = 0; i < n; i++) {
        wrWord(ram + at + 2 * i, code[i]);
    }
}

/* the call with the block at NBLOCK, interrupts on, then D0 to RESULT and a BRA.S to itself; runs it */
static void callOnce(struct LisaMachine *m, uint64_t cycles)
{
    const uint16_t code[] = {
        0x46fc, 0x2000,                                     /* move.w #$2000,sr */
        0x303c, 0x8000 | LISA_CALL_NATIVE,                  /* move.w #$8010,d0 */
        0x41f8, (uint16_t)NBLOCK,                           /* lea NBLOCK.w,a0 */
        0x71a6,
        0x31c0, (uint16_t)RESULT,                           /* move.w d0,RESULT.w */
        0x60fe                                              /* bra.s * */
    };
    /* level 1's autovector: count, keep result_lo and D0, raise the mask past level 1 in the frame, rte */
    const uint16_t handler[] = {
        0x5278, (uint16_t)COUNT,                            /* addq.w #1,COUNT.w */
        0x21f8, (uint16_t)(NBLOCK + 44), (uint16_t)SEEN_RESULT,     /* move.l NBLOCK+44.w,SEEN_RESULT.w */
        0x31c0, (uint16_t)SEEN_D0,                          /* move.w d0,SEEN_D0.w */
        0x0057, 0x0100,                                     /* ori.w #$0100,(sp) */
        0x4e73                                              /* rte */
    };

    put(CODE, code, sizeof(code) / 2);
    put(HANDLER, handler, sizeof(handler) / 2);
    wrLong(ram + 0x64, HANDLER);
    memset(ram + NBLOCK, 0, LISA_NATIVE_BLOCK);
    wrLong(ram + NBLOCK, 0x4136384eu);
    wrWord(ram + NBLOCK + 4, 2);
    wrLong(ram + NBLOCK + 8, 0x0101);
    memset(ram + COUNT, 0, 16);
    m68k_set_reg(M68K_REG_SR, 0x2700);
    m68k_set_reg(M68K_REG_SP, 0x8000);                      /* a stack for the interrupt's frame */
    m68k_set_reg(M68K_REG_PC, CODE);
    lisaRun(m, cycles);
}

int main(void)
{
    static uint8_t rom[16384];
    struct LisaMachine *m = calloc(1, sizeof(*m));
    struct LisaSegment *s;
    uint64_t before;

    ram = calloc(1, LISA_RAM_MAX);
    if (m == 0 || ram == 0) {
        return 1;
    }
    lisaInit(m, ram, rom, 0, 0);
    lisaReset(m);
    m->mmu.setup = 0;
    s = &m->mmu.segment[0][0];
    s->base = 0;
    s->wrap = 0x1fffff;
    s->first_page = 0;
    s->last_page = 255;
    s->kind = LISA_SEG_RAM_RW;
    s->writable = 1;
    m->native = standIn;
    m->host_native = 1;

    /* a host that cannot go on with a call is never let set one aside */
    lisaVideoMask(&m->video, 1);
    callOnce(m, LISA_CPU_HZ / 100);
    check("no native_more: the call is not set aside", slice_refused, 1);
    check("its answer", (long)rdLong(ram + NBLOCK + 44), 0x1234);
    check("D0 the status", (long)rdWord(ram + RESULT), 0);
    check("the program ran on", (long)m68k_get_reg(NULL, M68K_REG_PC), CODE + 18);

    /* in slices, the retrace's interrupt let in at the first */
    m->native_more = standInMore;
    retrace_on = 1;
    before = m->cycles;
    callOnce(m, LISA_CPU_HZ / 10);
    check("set aside: the host was told it may", slice_allowed, 1);
    check("one call made", calls, 2);
    check("gone on with nine times", mores, SLICES - 1);
    check("nothing forgotten", forgets, 0);
    check("the interrupt was taken", (long)rdWord(ram + COUNT), 1);
    check("in the middle: the block not yet back", (long)rdLong(ram + SEEN_RESULT), 0);
    check("D0 as the program left it", (long)rdWord(ram + SEEN_D0), 0x8000 | LISA_CALL_NATIVE);
    check("the answer at the end", (long)rdLong(ram + NBLOCK + 44), 0x5678);
    check("the call's whole time in the block", (long)rdLong(ram + NBLOCK + 48), SLICES * SLICE_US);
    check("D0 the status at the end", (long)rdWord(ram + RESULT), 0);
    check("the program ran on", (long)m68k_get_reg(NULL, M68K_REG_PC), CODE + 18);
    check("nothing left set aside", m->native_parked, 0);
    check("the slices counted", (long)m->native_slices, SLICES - 1);
    check("the ARM's 50 ms are the Lisa's", m->cycles - before >= (uint64_t)LISA_CPU_HZ * 50 / 1000, 1);
    check("the run was a tenth of a second", m->cycles - before < (uint64_t)LISA_CPU_HZ / 10 + 2000, 1);

    /* a call from elsewhere while one is set aside: that one is forgotten */
    retrace_on = 0;
    lisaVideoMask(&m->video, 1);
    callOnce(m, 200);
    check("set aside after the first slice", m->native_parked, 1);
    m68k_set_reg(M68K_REG_A0, NBLOCK + 0x40);
    memcpy(ram + NBLOCK + 0x40, ram + NBLOCK, LISA_NATIVE_BLOCK);
    lisaRun(m, 200);
    check("a call from elsewhere forgets it", forgets, 1);
    check("and is set aside itself", m->native_parked, 1);

    /* and a reset forgets it */
    lisaReset(m);
    check("a reset forgets it", forgets, 2);
    check("nothing set aside after the reset", m->native_parked, 0);

    printf("%d checks, %d failed\n", checks, failures);
    return failures != 0;
}
