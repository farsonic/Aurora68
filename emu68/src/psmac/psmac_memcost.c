/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_memcost.c - what one 68k instruction costs on a period card, memory included (mac.accel=, docs/08 item 187).
 *
 * Backstory (8 December 2026). The owner asked: "How can we account for our ram and disk speed being a lot faster than
 * period". The cards' pacing (psmac_accel.c) counted instructions at a fixed rate: a 68030 one in four clocks, the SE's
 * 68000 one in ten, whatever the instruction did. Under Emu68 the Mac's memory is the Pi's, and a block copy cost the
 * same as a loop of register adds. On the cards it did not. A 68030 running from the SE's own RAM waits for the SE's
 * 16-bit bus at 7.83 MHz, the screen and the sound taking their share of it: a longword that misses the 68030's
 * 256-byte caches costs a 16 MHz card some twenty of its clocks, a 25 MHz one some thirty. A card with its own 32-bit
 * RAM waits a few clocks. And the 68000 takes four clocks for each word it reads or writes, instructions included.
 *
 * So when a card is chosen the translator (M68k_Translator.c) adds up this file's cost of each instruction it
 * translates and the block counts that instead of its instructions: quarter clocks of the card. The cost is decided
 * from the instruction's words alone, when it is translated: how many words it has, what it reads and writes and in
 * what sizes, and what it does inside.
 *
 *  - The 68000 (the stock SE): four clocks for each word on the bus, its own words and its data's, times 1.15 for
 *    the bus cycles the SE's video and sound take; plus what the instruction does inside (Motorola's MC68000
 *    timing tables: a long register add 8 clocks, a taken branch 10, MULU about 54, DIVU about 120, a shift 6 + 2
 *    a bit).
 *  - The 68030: its time with every access in its caches (Motorola's MC68030 "cache case" times, rounded: a register
 *    add 2, a taken branch 6, an RTS 9, MULU.W 28, DIVU.W 44), then the memory: one fetch in sixteen misses the
 *    instruction cache, three data reads in ten miss the data cache, and every write goes to memory (its data cache
 *    is write-through). On the SE's RAM each 16-bit word costs 651 ns (four SE clocks, times 1.15 for the video, and
 *    half a clock to fall into step with the SE's bus), and a write 5/16 of that, as the card's glue takes it and lets
 *    the 68030 go on; on a card's own RAM each access costs the card's clocks for it, a write one clock less (struct
 *    psmac_accel_card's mem, psmac_accel.c).
 *  - A 68882 instruction costs the coprocessor's time at the card's clock (MC68881/68882 user's manual, rounded:
 *    FADD 50, FMUL 70, FDIV 100, FSQRT 110, the transcendental ones 400 to 500), plus its operand's memory.
 *
 * The hit rates and the averages are the calibration's: on the mix of instructions in mix[] below, typical of compiled
 * Mac applications (moves, frame accesses, tests and branches, a few Toolbox traps), the SE comes to 12.4 clocks an
 * instruction (0.63 million a second), a 16 MHz 68030 on the SE's RAM to 3.1 times that (a 68kMLA report puts the
 * Performer's Speedometer CPU rating at 3.3 times an SE's), and the SE/30 to 4.1 times (the usual figure is about
 * 4). The 68030 cards with their own RAM come to 5 to 7 clocks an instruction, the ones on the SE's RAM to 8 to 11
 * (the faster the card, the more of its clocks an SE bus cycle takes). Code that copies memory now pays for it on
 * the cards that ran from the SE's RAM, and code that stays in registers and caches runs nearly at the card's full
 * clock. tools/memcost_test.c checks the times against Motorola's tables and the ratios against those figures.
 *
 * Nothing here knows the address an instruction touches: the screen, which is on the SE's board, costs a card with its
 * own RAM the same as its own memory. A conditional branch is costed halfway between taken and not taken.
 */
#include <stdint.h>
#include "psmac_memcost.h"

/* what the decoder finds in one instruction */
struct acc {
    uint32_t words;                         /* the instruction's own 16-bit words */
    uint32_t rd_n, rd_w;                    /* data reads: accesses, and 16-bit words on a 16-bit bus */
    uint32_t wr_n, wr_w;                    /* data writes */
    uint32_t i000;                          /* the 68000's clocks beyond its bus cycles */
    uint32_t c030;                          /* the 68030's clocks with everything in its caches */
    uint32_t fpu;                           /* a 68882's clocks, the coprocessor's own */
    int fline;                              /* an F-line instruction (traps without a 68882) */
};

/* the card the costs are for (psmac_memcost_card) */
static int m_cpu = 3;
static int m_fpu = 1;
static uint32_t m_word_q8 = 0;              /* the SE's RAM: card clocks for one 16-bit word, 1/256 */
static uint32_t m_acc_q8 = 0;               /* the card's own RAM: card clocks for one access, 1/256 (0: the SE's) */

#ifndef SE_CONT_Q8
#define SE_CONT_Q8 294u                     /* the SE's bus cycles stretched by its video and sound: 1.15 */
#endif
#ifndef SE_WORD_NS
#define SE_WORD_NS 651u                     /* one 16-bit access on the SE's bus, as a card waits for it */
#endif
#ifndef I_MISS_Q8
#define I_MISS_Q8 16u                       /* 1/16 of the fetches miss the instruction cache */
#endif
#ifndef D_MISS_Q8
#define D_MISS_Q8 77u                       /* 3/10 of the data reads miss the data cache */
#endif
#ifndef SE_WRITE_Q8
#define SE_WRITE_Q8 80u                     /* a write to the SE's RAM, posted by the card's glue: 5/16 of its time */
#endif
#ifndef WRITE_OVERLAP_Q8
#define WRITE_OVERLAP_Q8 256u               /* a write overlaps a clock of the next instruction */
#endif

static uint32_t size_bytes(uint32_t s)      /* the usual size field, bits 7-6: 0 byte, 1 word, 2 long */
{
    return s == 0 ? 1u : s == 1 ? 2u : 4u;
}

static void rd(struct acc *a, uint32_t bytes, uint32_t times)
{
    a->rd_n += times * (bytes > 4 ? (bytes + 3) / 4 : 1u);
    a->rd_w += times * ((bytes + 1) / 2);
}

static void wr(struct acc *a, uint32_t bytes, uint32_t times)
{
    a->wr_n += times * (bytes > 4 ? (bytes + 3) / 4 : 1u);
    a->wr_w += times * ((bytes + 1) / 2);
}

/* an effective address: 1 when it is memory; its address calculation's extra clocks on both processors */
static int ea_mem(uint32_t mode, uint32_t reg, struct acc *a)
{
    switch (mode) {
    case 0:
    case 1:
        return 0;
    case 2:
    case 3:
        a->c030 += 1;
        return 1;
    case 4:
        a->i000 += 2;
        a->c030 += 2;
        return 1;
    case 5:
        a->c030 += 2;
        return 1;
    case 6:
        a->i000 += 2;
        a->c030 += 4;
        return 1;
    default:
        if (reg == 4) {
            return 0;                       /* #immediate: its words are the instruction's */
        }
        if (reg == 3) {
            a->i000 += 2;
            a->c030 += 4;
        } else {
            a->c030 += 2;
        }
        return 1;
    }
}

static uint32_t popcount16(uint32_t v)
{
    uint32_t n = 0;
    for (; v; v &= v - 1) {
        n++;
    }
    return n;
}

static void exception(struct acc *a, uint32_t total000)
{
    /* the 68000 writes the PC and the SR (three words) and reads the vector (two); the 68030 a four-word frame */
    wr(a, 2, 3);
    rd(a, 4, 1);
    a->i000 += total000 > 4u * (a->words + 5u) ? total000 - 4u * (a->words + 5u) : 0u;    /* the refetch too */
    a->c030 += 20;
}

/* an operation on <ea>: to_ea, the result goes back to it (written, if writes); the 68000's extra clocks for a long
   operation on a register (long_reg) or from memory into a register (long_mem) */
static void alu(struct acc *a, uint32_t op, uint32_t bytes, int to_ea, int writes, uint32_t long_reg,
                uint32_t long_mem)
{
    int mem = ea_mem((op >> 3) & 7, op & 7, a);
    if (mem) {
        rd(a, bytes, 1);
        if (to_ea && writes) {
            wr(a, bytes, 1);
        }
        a->c030 += to_ea && writes ? 3 : 2;
        if (bytes == 4 && !to_ea) {
            a->i000 += long_mem;
        }
    } else {
        a->c030 += 2;
        if (bytes == 4) {
            a->i000 += long_reg;
        }
    }
}

static void fpu_op(struct acc *a, const uint16_t *op)
{
    uint32_t w = op[1];
    uint32_t opclass = w >> 13;
    uint32_t ea = op[0] & 0x3f;
    static const uint8_t spec_bytes[8] = { 4, 4, 12, 12, 2, 8, 1, 12 };
    a->fline = 1;
    if ((op[0] & 0x0e00) != 0x0200) {
        a->fpu = 30;                        /* not the 68882 (a PMMU instruction, cpSAVE) */
        return;
    }
    if ((op[0] & 0x01c0) != 0) {            /* FBcc, FScc, FDBcc, FTRAPcc, FSAVE, FRESTORE */
        a->fpu = (op[0] & 0x0180) == 0x0080 ? 8 : 30;
        return;
    }
    if (opclass == 0 || opclass == 2) {
        if (opclass == 2 && ea_mem(ea >> 3, ea & 7, a)) {
            rd(a, spec_bytes[(w >> 10) & 7], 1);
        }
        uint32_t m = w & 0x7f;
        if (m == 0x00 || m == 0x18 || m == 0x1a || m == 0x38 || m == 0x3a) {
            a->fpu = 25;                    /* FMOVE, FABS, FNEG, FCMP, FTST */
        } else if (m == 0x22 || m == 0x28 || m == 0x26) {
            a->fpu = 50;
        } else if (m == 0x23 || m == 0x27) {
            a->fpu = 70;
        } else if (m == 0x20 || m == 0x24) {
            a->fpu = 100;
        } else if (m == 0x04 || m == 0x01 || m == 0x03 || m == 0x1e || m == 0x1f || m == 0x21 || m == 0x25) {
            a->fpu = 110;
        } else {
            a->fpu = 450;                   /* FSIN, FETOX, FLOGN and the like */
        }
        return;
    }
    if (opclass == 3) {                     /* FMOVE to memory */
        if (ea_mem(ea >> 3, ea & 7, a)) {
            wr(a, spec_bytes[(w >> 10) & 7], 1);
        }
        a->fpu = 30;
        return;
    }
    if (opclass == 6 || opclass == 7) {     /* FMOVEM of data registers */
        uint32_t n = popcount16(w & 0xff);
        if (opclass == 6) {
            rd(a, 12, n);
        } else {
            wr(a, 12, n);
        }
        (void)ea_mem(ea >> 3, ea & 7, a);
        a->fpu = 20 + 10 * n;
        return;
    }
    /* FMOVE(M) of the control registers */
    if (ea_mem(ea >> 3, ea & 7, a)) {
        if (opclass == 4) {
            rd(a, 4, 1);
        } else {
            wr(a, 4, 1);
        }
    }
    a->fpu = 25;
}

static void decode(const uint16_t *p, uint32_t words, struct acc *a)
{
    uint32_t op = p[0];
    uint32_t mode = (op >> 3) & 7, reg = op & 7, sz = (op >> 6) & 3;
    *a = (struct acc){ 0 };
    a->words = words ? words : 1;

    switch (op >> 12) {
    case 0x0:
        if ((op & 0x0138) == 0x0108) {      /* MOVEP */
            uint32_t n = op & 0x40 ? 4 : 2;
            if (op & 0x80) {
                wr(a, 1, n);
            } else {
                rd(a, 1, n);
            }
            a->c030 += 2 * n;
            return;
        }
        if ((op & 0x0100) || (op & 0x0f00) == 0x0800) {   /* BTST, BCHG, BCLR, BSET */
            if (ea_mem(mode, reg, a)) {
                rd(a, 1, 1);
                if ((op & 0xc0) != 0) {
                    wr(a, 1, 1);
                }
                a->c030 += 4;
            } else {
                a->i000 += 4;
                a->c030 += 3;
            }
            return;
        }
        if ((op & 0x3f) == 0x3c) {          /* to CCR or SR */
            a->i000 += 12;
            a->c030 += 8;
            return;
        }
        if (sz == 3) {                      /* CMP2, CHK2, CAS: the 68020's */
            if (ea_mem(mode, reg, a)) {
                rd(a, 4, 2);
            }
            a->c030 += 12;
            return;
        }
        alu(a, op, size_bytes(sz), 1, (op & 0x0f00) != 0x0c00, (op & 0x0f00) == 0x0c00 ? 2 : 4, 0);
        return;
    case 0x1:
    case 0x2:
    case 0x3: {
        uint32_t bytes = (op >> 12) == 1 ? 1u : (op >> 12) == 3 ? 2u : 4u;
        int src = ea_mem(mode, reg, a);
        uint32_t dmode = (op >> 6) & 7, dreg = (op >> 9) & 7;
        if (src) {
            rd(a, bytes, 1);
        }
        int dst = ea_mem(dmode, dreg, a);
        if (dst) {
            wr(a, bytes, 1);
            if (dmode == 4) {
                a->i000 -= 2;               /* MOVE to -(An) costs what MOVE to (An) does */
            }
        }
        a->c030 += src && dst ? 3 : src || dst ? 2 : 2;
        return;
    }
    case 0x4:
        if (op == 0x4e71) {                 /* NOP */
            a->c030 += 2;
            return;
        }
        if (op == 0x4e75) {                 /* RTS */
            rd(a, 4, 1);
            a->i000 += 4;
            a->c030 += 9;
            return;
        }
        if (op == 0x4e73 || op == 0x4e77) { /* RTE, RTR */
            rd(a, 2, 4);
            a->i000 += 4;
            a->c030 += 18;
            return;
        }
        if (op == 0x4e72 || op == 0x4e70) { /* STOP, RESET */
            a->c030 += 4;
            return;
        }
        if ((op & 0xfff0) == 0x4e40 || op == 0x4e76 || op == 0x4afc) {   /* TRAP, TRAPV, ILLEGAL */
            exception(a, 34);
            return;
        }
        if ((op & 0xfff8) == 0x4e50) {      /* LINK */
            wr(a, 4, 1);
            a->i000 += 0;
            a->c030 += 5;
            return;
        }
        if ((op & 0xfff8) == 0x4e58) {      /* UNLK */
            rd(a, 4, 1);
            a->c030 += 6;
            return;
        }
        if ((op & 0xfff0) == 0x4e60 || (op & 0xfffe) == 0x4e7a) {         /* MOVE USP, MOVEC */
            a->c030 += 6;
            a->i000 += 2;
            return;
        }
        if ((op & 0xffc0) == 0x4e80 || (op & 0xffc0) == 0x4ec0) {     /* JSR, JMP: (An) 16 and 8, abs.l 20 and 12 */
            (void)ea_mem(mode, reg, a);
            if (!(op & 0x40)) {
                wr(a, 4, 1);
            }
            a->i000 = words >= 3 ? 0 : words == 2 ? 2 : 4;
            a->c030 += op & 0x40 ? 5 : 7;
            return;
        }
        if ((op & 0xfff8) == 0x4840 || (op & 0xfff8) == 0x4848) {         /* SWAP, BKPT */
            a->c030 += 2;
            return;
        }
        if ((op & 0xffc0) == 0x4840) {      /* PEA */
            (void)ea_mem(mode, reg, a);
            wr(a, 4, 1);
            a->c030 += 5;
            return;
        }
        if ((op & 0xfeb8) == 0x4880) {      /* EXT, EXTB */
            a->c030 += 2;
            return;
        }
        if ((op & 0xfb80) == 0x4880) {      /* MOVEM */
            uint32_t n = words > 1 ? popcount16(p[1]) : 0;
            uint32_t bytes = op & 0x40 ? 4u : 2u;
            (void)ea_mem(mode, reg, a);
            if (mode == 4) {
                a->i000 -= 2;               /* MOVEM to -(An): 8 + 4n clocks, as to (An) */
            }
            if (op & 0x0400) {
                rd(a, bytes, n);
                rd(a, 2, 1);                /* the 68000 reads one word more */
                a->rd_n -= 1;
            } else {
                wr(a, bytes, n);
            }
            a->c030 += 6 + 2 * n;
            return;
        }
        if ((op & 0xf1c0) == 0x41c0) {      /* LEA */
            if (mode == 6 || (mode == 7 && reg == 3)) {
                a->i000 += 2;
            }
            a->c030 += mode == 6 || (mode == 7 && reg == 3) ? 4 : 2;
            return;
        }
        if ((op & 0xf140) == 0x4100) {      /* CHK */
            if (ea_mem(mode, reg, a)) {
                rd(a, op & 0x80 ? 2u : 4u, 1);
            }
            a->i000 += 6;
            a->c030 += 6;
            return;
        }
        if ((op & 0xff80) == 0x4c00) {      /* MULU.L, DIVU.L and the signed ones */
            if (ea_mem(mode, reg, a)) {
                rd(a, 4, 1);
            }
            a->i000 += op & 0x40 ? 140 : 70;
            a->c030 += op & 0x40 ? 84 : 44;
            return;
        }
        if ((op & 0xffc0) == 0x4ac0) {      /* TAS */
            if (ea_mem(mode, reg, a)) {
                rd(a, 1, 1);
                wr(a, 1, 1);
            }
            a->c030 += 6;
            return;
        }
        if ((op & 0xff00) == 0x4a00) {      /* TST */
            alu(a, op, size_bytes(sz), 0, 0, 0, 0);
            return;
        }
        if ((op & 0xf9c0) == 0x40c0) {      /* MOVE from SR, to CCR, to SR */
            if (ea_mem(mode, reg, a)) {
                if (op & 0x0400) {
                    rd(a, 2, 1);
                } else {
                    wr(a, 2, 1);
                }
            }
            a->i000 += 8;
            a->c030 += 6;
            return;
        }
        if ((op & 0xffc0) == 0x4800) {      /* NBCD */
            if (ea_mem(mode, reg, a)) {
                rd(a, 1, 1);
                wr(a, 1, 1);
            }
            a->i000 += 2;
            a->c030 += 6;
            return;
        }
        /* NEGX, CLR, NEG, NOT: read, change, write (the 68000's CLR reads too) */
        alu(a, op, size_bytes(sz), 1, 1, 2, 0);
        return;
    case 0x5:
        if (sz == 3) {
            if (mode == 1) {                /* DBcc: halfway between looping and falling through */
                a->i000 += 2;
                a->c030 += 6;
                return;
            }
            if (ea_mem(mode, reg, a)) {     /* Scc */
                rd(a, 1, 1);
                wr(a, 1, 1);
            } else {
                a->i000 += 1;
            }
            a->c030 += 4;
            return;
        }
        if (mode == 1) {                    /* ADDQ, SUBQ to an address register */
            a->i000 += 4;
            a->c030 += 2;
            return;
        }
        alu(a, op, size_bytes(sz), 1, 1, 4, 0);
        return;
    case 0x6:
        if ((op & 0x0f00) == 0x0100) {      /* BSR: 18 */
            wr(a, 4, 1);
            a->i000 += words == 1 ? 6 : 2;
            a->c030 += 7;
            return;
        }
        if ((op & 0x0f00) == 0) {           /* BRA: 10 */
            a->i000 += words == 1 ? 6 : 2;
            a->c030 += 6;
            return;
        }
        a->i000 += words == 1 ? 5 : 3;      /* Bcc: 10 taken, 8 (12 with a word's displacement) not */
        a->c030 += 5;
        return;
    case 0x7:                               /* MOVEQ */
        a->c030 += 2;
        return;
    case 0x8:
    case 0xc:
        if (sz == 3) {                      /* DIVU, DIVS, MULU, MULS (word) */
            if (ea_mem(mode, reg, a)) {
                rd(a, 2, 1);
            }
            if ((op >> 12) == 0x8) {
                a->i000 += op & 0x100 ? 120 : 110;
                a->c030 += op & 0x100 ? 56 : 44;
            } else {
                a->i000 += 50;
                a->c030 += 28;
            }
            return;
        }
        if ((op & 0x1f0) == 0x100 || ((op >> 12) == 0xc && (op & 0x130) == 0x100)) {
            if ((op & 0x1f0) == 0x100 && mode == 1) {   /* SBCD, ABCD -(Ay),-(Ax) */
                rd(a, 1, 2);
                wr(a, 1, 1);
                a->i000 += 2;
            } else {                        /* register forms, EXG */
                a->i000 += 2;
            }
            a->c030 += 4;
            return;
        }
        alu(a, op, size_bytes(sz), (op & 0x100) != 0, 1, 4, 2);
        return;
    case 0x9:
    case 0xd:
        if (sz == 3) {                      /* SUBA, ADDA */
            uint32_t bytes = op & 0x100 ? 4u : 2u;
            if (ea_mem(mode, reg, a)) {
                rd(a, bytes, 1);
                a->i000 += 2;
            } else {
                a->i000 += 4;
            }
            a->c030 += 2;
            return;
        }
        if ((op & 0x130) == 0x100) {        /* SUBX, ADDX */
            if (mode == 1) {
                rd(a, size_bytes(sz), 2);
                wr(a, size_bytes(sz), 1);
                a->i000 += 2;
                a->c030 += 6;
            } else {
                a->i000 += sz == 2 ? 4 : 0;
                a->c030 += 2;
            }
            return;
        }
        alu(a, op, size_bytes(sz), (op & 0x100) != 0, 1, 4, 2);
        return;
    case 0xb:
        if (sz == 3) {                      /* CMPA */
            uint32_t bytes = op & 0x100 ? 4u : 2u;
            if (ea_mem(mode, reg, a)) {
                rd(a, bytes, 1);
            }
            a->i000 += 2;
            a->c030 += 2;
            return;
        }
        if ((op & 0x100) && mode == 1) {    /* CMPM (Ay)+,(Ax)+ */
            rd(a, size_bytes(sz), 2);
            a->c030 += 4;
            return;
        }
        if (op & 0x100) {                   /* EOR Dn,<ea> */
            alu(a, op, size_bytes(sz), 1, 1, 4, 0);
            return;
        }
        alu(a, op, size_bytes(sz), 0, 0, 2, 2);     /* CMP */
        return;
    case 0xa:                               /* a Toolbox or OS trap: the 68000's line-A exception */
        exception(a, 34);
        return;
    case 0xe:
        if (sz == 3) {
            if (op & 0x0800) {              /* the 68020's bit fields */
                if (ea_mem(mode, reg, a)) {
                    rd(a, 4, 1);
                    if ((op & 0x0700) >= 0x0200 && (op & 0x0700) != 0x0300 && (op & 0x0700) != 0x0500) {
                        wr(a, 4, 1);
                    }
                }
                a->c030 += 10;
                return;
            }
            if (ea_mem(mode, reg, a)) {     /* a shift of a word in memory, by one */
                rd(a, 2, 1);
                wr(a, 2, 1);
            }
            a->c030 += 5;
            return;
        }
        {
            /* a shift or rotate of a register: 6 + 2n clocks on the 68000 (8 + 2n long); the 68030's barrel shifter */
            uint32_t n = op & 0x20 ? 4u : (((op >> 9) & 7) ? (op >> 9) & 7 : 8u);
            a->i000 += 2 + 2 * n + (sz == 2 ? 2 : 0);
            a->c030 += 4;
        }
        return;
    case 0xf:
        if (words > 1) {
            fpu_op(a, p);
        } else {
            a->fline = 1;
            a->fpu = 30;
        }
        return;
    }
}

/* ---- the card ---- */

void psmac_memcost_card(int cpu, uint32_t khz, int fpu, uint32_t mem_q2)
{
    m_cpu = cpu;
    m_fpu = fpu;
    /* SE_WORD_NS in the card's clocks, 1/256: ns * kHz / 1e6 */
    m_word_q8 = (uint32_t)(((uint64_t)SE_WORD_NS * khz * 256u + 500000u) / 1000000u);
    m_acc_q8 = mem_q2 * 64u;
}

/* memory time in card clocks/256 for accesses (n) of words (w) */
static uint32_t mem_q8(uint32_t n, uint32_t w)
{
    return m_acc_q8 ? n * m_acc_q8 : w * m_word_q8;
}

/* clocks/256 of the card for one instruction */
static uint32_t cost_q8(const struct acc *a)
{
    if (m_cpu == 0) {
        if (a->fline && !m_fpu) {
            /* no coprocessor: the F-line exception */
            return 4u * (a->words + 5u + 2u) * SE_CONT_Q8 + 2u * 256u;
        }
        uint32_t bus = 4u * (a->words + a->rd_w + a->wr_w);
        uint32_t q = bus * SE_CONT_Q8 + a->i000 * 256u;
        return q + (a->fline ? a->fpu * 256u : 0u);
    }
    if (a->fline && !m_fpu) {
        /* the F-line exception: a four-word frame written, the vector read */
        return 20u * 256u + mem_q8(2, 4) + mem_q8(1, 2) * D_MISS_Q8 / 256u + mem_q8(1, 2) * I_MISS_Q8 / 256u;
    }
    /* half a longword fetched for each word: the 68030 fetches longwords, and the next instruction has the rest */
    uint32_t q = a->c030 * 256u + (a->fline ? a->fpu * 256u : 0u);
    q += (m_acc_q8 ? a->words * m_acc_q8 / 2u : a->words * m_word_q8) * I_MISS_Q8 / 256u;
    q += mem_q8(a->rd_n, a->rd_w) * D_MISS_Q8 / 256u;
    uint32_t w = m_acc_q8 ? mem_q8(a->wr_n, a->wr_w) : mem_q8(a->wr_n, a->wr_w) * SE_WRITE_Q8 / 256u;
    uint32_t overlap = a->wr_n * WRITE_OVERLAP_Q8;
    q += w > overlap ? w - overlap : 0u;
    return q;
}

uint32_t psmac_memcost_insn(const uint16_t *op, uint32_t words)
{
    struct acc a;
    decode(op, words, &a);
    uint32_t q = (cost_q8(&a) + 32u) / 64u;     /* to quarter clocks */
    return q ? q : 1u;
}

uint32_t psmac_memcost_clocks_q8(const uint16_t *op, uint32_t words)
{
    struct acc a;
    decode(op, words, &a);
    return cost_q8(&a);
}

/* ---- the mix ---- */

/* Instructions typical of a compiled Mac application, the weight of each in a thousand executed: frame accesses
   through A6, moves, tests and branches, loops, calls, a Toolbox trap in a hundred. */
static const struct { uint16_t w[3]; uint8_t words; uint8_t weight; } mix[] = {
    { { 0x2200 }, 1, 50 },                  /* move.l d0,d1 */
    { { 0x3010 }, 1, 45 },                  /* move.w (a0),d0 */
    { { 0x2018 }, 1, 35 },                  /* move.l (a0)+,d0 */
    { { 0x22c0 }, 1, 25 },                  /* move.l d0,(a1)+ */
    { { 0x2080 }, 1, 20 },                  /* move.l d0,(a0) */
    { { 0x12d8 }, 1, 15 },                  /* move.b (a0)+,(a1)+ */
    { { 0x202e, 0x0008 }, 2, 55 },          /* move.l 8(a6),d0 */
    { { 0x2d40, 0xfffc }, 2, 35 },          /* move.l d0,-4(a6) */
    { { 0x206e, 0x0008 }, 2, 35 },          /* movea.l 8(a6),a0 */
    { { 0x3f00 }, 1, 35 },                  /* move.w d0,-(sp) */
    { { 0x2f00 }, 1, 20 },                  /* move.l d0,-(sp) */
    { { 0x201f }, 1, 15 },                  /* move.l (sp)+,d0 */
    { { 0x43e8, 0x000c }, 2, 25 },          /* lea 12(a0),a1 */
    { { 0x7000 }, 1, 35 },                  /* moveq #0,d0 */
    { { 0xd041 }, 1, 35 },                  /* add.w d1,d0 */
    { { 0xd081 }, 1, 20 },                  /* add.l d1,d0 */
    { { 0x5240 }, 1, 35 },                  /* addq.w #1,d0 */
    { { 0x598f }, 1, 10 },                  /* subq.l #4,sp */
    { { 0xb041 }, 1, 35 },                  /* cmp.w d1,d0 */
    { { 0x0c40, 0x0005 }, 2, 15 },          /* cmpi.w #5,d0 */
    { { 0x4a40 }, 1, 35 },                  /* tst.w d0 */
    { { 0x4a10 }, 1, 15 },                  /* tst.b (a0) */
    { { 0x0240, 0x00ff }, 2, 15 },          /* andi.w #$ff,d0 */
    { { 0x48c0 }, 1, 10 },                  /* ext.l d0 */
    { { 0xe548 }, 1, 15 },                  /* lsl.w #2,d0 */
    { { 0x6708 }, 1, 85 },                  /* beq.s */
    { { 0x6008 }, 1, 25 },                  /* bra.s */
    { { 0x51c8, 0xfffe }, 2, 30 },          /* dbf d0 */
    { { 0x4eb9, 0x0001, 0x0000 }, 3, 15 },  /* jsr abs.l */
    { { 0x4e90 }, 1, 5 },                   /* jsr (a0) */
    { { 0x4e75 }, 1, 20 },                  /* rts */
    { { 0x4e56, 0xfff8 }, 2, 10 },          /* link a6,#-8 */
    { { 0x4e5e }, 1, 10 },                  /* unlk a6 */
    { { 0x48e7, 0x1f38 }, 2, 5 },           /* movem.l d3-d7/a2-a4,-(sp) */
    { { 0x4cdf, 0x1cf8 }, 2, 5 },           /* movem.l (sp)+,d3-d7/a2-a4 */
    { { 0xa9a0 }, 1, 10 },                  /* a Toolbox trap */
    { { 0xc0c1 }, 1, 5 },                   /* mulu.w d1,d0 */
    { { 0x80c1 }, 1, 3 },                   /* divu.w d1,d0 */
    { { 0x4840 }, 1, 5 },                   /* swap d0 */
};

uint32_t psmac_memcost_mix_q8(void)
{
    uint64_t sum = 0, weight = 0;
    for (unsigned i = 0; i < sizeof mix / sizeof mix[0]; i++) {
        sum += (uint64_t)psmac_memcost_clocks_q8(mix[i].w, mix[i].words) * mix[i].weight;
        weight += mix[i].weight;
    }
    return (uint32_t)(sum / weight);
}
