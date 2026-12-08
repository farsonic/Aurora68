/* SPDX-License-Identifier: MPL-2.0
 *
 * memcost_test.c - the 68k instruction costs of mac.accel= (emu68/src/psmac/psmac_memcost.c, docs/08 item 187) on the
 * host. Built twice by memcost_test.sh: with -DSE_CONT_Q8=256 -DMEMCOST_EXACT (no video on the bus) every 68000 time
 * must be Motorola's (MC68000 user's manual, section 8), and as the kernel builds it the cards must keep to the period's
 * ratios.
 */
#include <stdio.h>
#include <stdint.h>
#include "psmac_memcost.h"

static int fails, checks;

static void check(int ok, const char *what)
{
    checks++;
    if (!ok) {
        fails++;
        printf("FAIL %s\n", what);
    }
}

#ifdef MEMCOST_EXACT
/* the 68000 at its own clock, no wait states: clocks, as the manual gives them (a branch halfway, see the file) */
static const struct { uint16_t w[3]; uint8_t words, lo, hi; const char *name; } t000[] = {
    { { 0x3200 }, 1, 4, 4, "move.w d0,d1" },
    { { 0x2200 }, 1, 4, 4, "move.l d0,d1" },
    { { 0x3010 }, 1, 8, 8, "move.w (a0),d0" },
    { { 0x2018 }, 1, 12, 12, "move.l (a0)+,d0" },
    { { 0x2020 }, 1, 14, 14, "move.l -(a0),d0" },
    { { 0x22c0 }, 1, 12, 12, "move.l d0,(a1)+" },
    { { 0x2100 }, 1, 12, 12, "move.l d0,-(a0)" },
    { { 0x22d8 }, 1, 20, 20, "move.l (a0)+,(a1)+" },
    { { 0x202e, 8 }, 2, 16, 16, "move.l 8(a6),d0" },
    { { 0x2030, 0x1000 }, 2, 18, 18, "move.l 0(a0,d1.w),d0" },
    { { 0x3f00 }, 1, 8, 8, "move.w d0,-(sp)" },
    { { 0xd041 }, 1, 4, 4, "add.w d1,d0" },
    { { 0xd081 }, 1, 8, 8, "add.l d1,d0" },
    { { 0xd090 }, 1, 14, 14, "add.l (a0),d0" },
    { { 0xd150 }, 1, 12, 12, "add.w d0,(a0)" },
    { { 0xd190 }, 1, 20, 20, "add.l d0,(a0)" },
    { { 0x0680, 0, 1 }, 3, 16, 16, "addi.l #1,d0" },
    { { 0x0c80, 0, 1 }, 3, 14, 14, "cmpi.l #1,d0" },
    { { 0x5240 }, 1, 4, 4, "addq.w #1,d0" },
    { { 0x5280 }, 1, 8, 8, "addq.l #1,d0" },
    { { 0xb041 }, 1, 4, 4, "cmp.w d1,d0" },
    { { 0xb081 }, 1, 6, 6, "cmp.l d1,d0" },
    { { 0xb090 }, 1, 14, 14, "cmp.l (a0),d0" },
    { { 0x4280 }, 1, 6, 6, "clr.l d0" },
    { { 0x4290 }, 1, 20, 20, "clr.l (a0)" },
    { { 0x4a40 }, 1, 4, 4, "tst.w d0" },
    { { 0x4a80 }, 1, 4, 4, "tst.l d0" },
    { { 0x4a90 }, 1, 12, 12, "tst.l (a0)" },
    { { 0x7000 }, 1, 4, 4, "moveq #0,d0" },
    { { 0x43e8, 12 }, 2, 8, 8, "lea 12(a0),a1" },
    { { 0x6008 }, 1, 10, 10, "bra.s" },
    { { 0x6000, 8 }, 2, 10, 10, "bra.w" },
    { { 0x6708 }, 1, 8, 10, "beq.s" },
    { { 0x6700, 8 }, 2, 10, 12, "beq.w" },
    { { 0x6108 }, 1, 18, 18, "bsr.s" },
    { { 0x6100, 8 }, 2, 18, 18, "bsr.w" },
    { { 0x51c8, 0xfffe }, 2, 10, 14, "dbf d0" },
    { { 0x4e90 }, 1, 16, 16, "jsr (a0)" },
    { { 0x4ea8, 8 }, 2, 18, 18, "jsr 8(a0)" },
    { { 0x4eb9, 1, 0 }, 3, 20, 20, "jsr abs.l" },
    { { 0x4ed0 }, 1, 8, 8, "jmp (a0)" },
    { { 0x4ef9, 1, 0 }, 3, 12, 12, "jmp abs.l" },
    { { 0x4e75 }, 1, 16, 16, "rts" },
    { { 0x4e56, 0xfff8 }, 2, 16, 16, "link a6,#-8" },
    { { 0x4e5e }, 1, 12, 12, "unlk a6" },
    { { 0x48e7, 0x1f38 }, 2, 72, 72, "movem.l d3-d7/a2-a4,-(sp)" },
    { { 0x4cdf, 0x1cf8 }, 2, 76, 76, "movem.l (sp)+,d3-d7/a2-a4" },
    { { 0xe548 }, 1, 10, 10, "lsl.w #2,d0" },
    { { 0xe588 }, 1, 12, 12, "lsl.l #2,d0" },
    { { 0xe1d0 }, 1, 12, 12, "asl.w (a0)" },
    { { 0x0240, 0xff }, 2, 8, 8, "andi.w #$ff,d0" },
    { { 0x48c0 }, 1, 4, 4, "ext.l d0" },
    { { 0x4840 }, 1, 4, 4, "swap d0" },
    { { 0xa9a0 }, 1, 34, 34, "_GetResource (line A)" },
    { { 0x4e41 }, 1, 34, 34, "trap #1" },
    { { 0xc0c1 }, 1, 38, 70, "mulu.w d1,d0" },
    { { 0x80c1 }, 1, 76, 140, "divu.w d1,d0" },
};
#endif

int main(void)
{
    char what[96];
#ifdef MEMCOST_EXACT
    psmac_memcost_card(0, 8000, 0, 0);
    for (unsigned i = 0; i < sizeof t000 / sizeof t000[0]; i++) {
        uint32_t q8 = psmac_memcost_clocks_q8(t000[i].w, t000[i].words);
        uint32_t c = (q8 + 128u) / 256u;
        snprintf(what, sizeof what, "68000 %s: %u clocks, the manual %u-%u", t000[i].name, c, t000[i].lo, t000[i].hi);
        check(q8 % 256u == 0 && c >= t000[i].lo && c <= t000[i].hi, what);
    }
#else
    /* the cards, on the mix: clocks an instruction and the ratios to the SE */
    struct { const char *name; int cpu; uint32_t khz, mem; double lo, hi; } c[] = {
        { "se", 0, 7834, 0, 0.55, 0.70 },               /* million instructions a second */
        { "performer", 3, 16000, 0, 2.8, 3.5 },         /* times the SE: 68kMLA, Speedometer CPU 3.3 */
        { "bolle", 3, 25000, 0, 3.3, 4.5 },
        { "transwarp", 3, 25000, 20, 5.5, 8.0 },
        { "vandal", 3, 50000, 28, 9.0, 14.0 },
        { "se30", 3, 15667, 20, 3.8, 4.6 },             /* the usual figure: about 4 */
    };
    double se = 0;
    for (unsigned i = 0; i < sizeof c / sizeof c[0]; i++) {
        psmac_memcost_card(c[i].cpu, c[i].khz, 1, c[i].mem);
        double clocks = psmac_memcost_mix_q8() / 256.0;
        double mips = c[i].khz / 1000.0 / clocks;
        double v = i == 0 ? mips : mips / se;
        if (i == 0) {
            se = mips;
        }
        printf("%-10s %5.2f clocks an instruction, %5.2f MIPS, %5.2f times the SE\n", c[i].name, clocks, mips,
               mips / se);
        snprintf(what, sizeof what, "%s: %.2f, wanted %.2f-%.2f", c[i].name, v, c[i].lo, c[i].hi);
        check(v >= c[i].lo && v <= c[i].hi, what);
    }

    /* memory costs most on the SE's RAM: a copy loop's share against the SE/30's */
    static const uint16_t copy[1] = { 0x22d8 }, add[1] = { 0xd081 };
    psmac_memcost_card(3, 16000, 1, 0);
    double se_ram = (double)psmac_memcost_clocks_q8(copy, 1) / psmac_memcost_clocks_q8(add, 1);
    psmac_memcost_card(3, 16000, 1, 20);
    double own = (double)psmac_memcost_clocks_q8(copy, 1) / psmac_memcost_clocks_q8(add, 1);
    snprintf(what, sizeof what, "a copy against an add: %.2f on the SE's RAM, %.2f on its own", se_ram, own);
    check(se_ram > own * 1.3, what);
    /* and the faster card waits more of its clocks for the SE's bus */
    psmac_memcost_card(3, 25000, 1, 0);
    uint32_t at25 = psmac_memcost_clocks_q8(copy, 1);
    psmac_memcost_card(3, 16000, 1, 0);
    check(at25 > psmac_memcost_clocks_q8(copy, 1), "a copy costs a 25 MHz card more of its clocks than a 16 MHz one");

    /* the 68882: costed when present, an F-line exception when not; a transcendental one dearer than an add */
    static const uint16_t fadd[2] = { 0xf200, 0x0022 }, fsin[2] = { 0xf200, 0x000e };
    psmac_memcost_card(3, 16000, 1, 20);
    check(psmac_memcost_clocks_q8(fsin, 2) > 4 * psmac_memcost_clocks_q8(fadd, 2), "FSIN costs more than FADD");
    psmac_memcost_card(3, 16000, 0, 20);
    check(psmac_memcost_clocks_q8(fsin, 2) == psmac_memcost_clocks_q8(fadd, 2), "no 68882: both the exception");

    /* quarter clocks, at least one, and a bad length taken as one word */
    static const uint16_t nop[1] = { 0x4e71 };
    check(psmac_memcost_insn(nop, 1) >= 1, "a NOP costs something");
    check(psmac_memcost_insn(nop, 0) == psmac_memcost_insn(nop, 1), "length 0 taken as 1");
#endif
    printf("memcost_test: %d checks, %d failed\n", checks, fails);
    return fails != 0;
}
