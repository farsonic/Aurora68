/* SPDX-License-Identifier: MPL-2.0 */
/*
 * a65_cpu.c - the 6502 and the 65C02, a bus cycle at a time (a65_cpu.h says why and how).
 *
 * Written for Aurora65 from the processors' published behaviour: MOS's and WDC's data sheets, the
 * cycle-by-cycle tables that circulate as "6502.txt", Bruce Clark's notes on decimal mode
 * (6502.org, "Decimal Mode"), and the undocumented NMOS opcodes as the C64 community measured them
 * ("No More Secrets"). Where those disagree or are silent (which dummy address a 65C02 reads, what an
 * unstable opcode stores), SingleStepTests' recorded cycles decided (tests/t_cpu.c, docs/STATUS.md).
 *
 * Every RD/WR is a bus cycle. The order of calls inside each instruction is the chip's.
 */
#include "a65_cpu.h"

#define RD(a)     (c->cycles++, c->read(c->ctx, (uint16_t)(a)))
#define WR(a, v)  do { c->cycles++; c->write(c->ctx, (uint16_t)(a), (uint8_t)(v)); } while (0)
#define CMOS      (c->type != A65_6502)
#define SETNZ(v)  (c->p = (uint8_t)((c->p & ~(A65_N | A65_Z)) | ((v) & 0x80) | (((v) & 0xFF) ? 0 : A65_Z)))
#define FETCH()   RD(c->pc++)

void a65_cpu_init(a65_cpu *c, int type, uint8_t (*rd)(void *, uint16_t),
                  void (*wr)(void *, uint16_t, uint8_t), void *ctx)
{
    c->pc = 0; c->a = c->x = c->y = 0; c->s = 0xFD; c->p = A65_U | A65_I;
    c->type = (uint8_t)type; c->irq = 0; c->nmi = 0; c->halted = 0; c->waiting = 0;
    c->reset = 1; c->cycles = 0;
    c->read = rd; c->write = wr; c->ctx = ctx;
}

static inline void push(a65_cpu *c, uint8_t v) { WR(0x100 | c->s, v); c->s--; }
static inline uint8_t pull(a65_cpu *c) { c->s++; return RD(0x100 | c->s); }

/* ---- addressing: each returns the effective address after making the cycles before the access ---- */
static inline uint16_t ea_zp(a65_cpu *c) { return FETCH(); }
static inline uint16_t ea_zpi(a65_cpu *c, uint8_t i)
{
    uint8_t b = FETCH();
    RD(b);                       /* the cycle in which the index is added: the unindexed address */
    return (uint8_t)(b + i);
}
static inline uint16_t ea_abs(a65_cpu *c) { uint16_t lo = FETCH(); return (uint16_t)(lo | (FETCH() << 8)); }
/* indexed absolute; always: the extra cycle happens whether or not the page was crossed (writes, RMW) */
static inline uint16_t ea_absi(a65_cpu *c, uint8_t i, int always)
{
    uint16_t base = ea_abs(c), ea = (uint16_t)(base + i);
    if (always || (base ^ ea) & 0xFF00) {
        if (CMOS) RD(c->pc - 1);                                  /* the 65C02 re-reads the last operand byte */
        else RD((base & 0xFF00) | (ea & 0xFF));                   /* NMOS: the address before the carry */
    }
    return ea;
}
static inline uint16_t ea_indx(a65_cpu *c)
{
    uint8_t zp = FETCH();
    RD(zp);
    zp = (uint8_t)(zp + c->x);
    uint16_t lo = RD(zp);
    return (uint16_t)(lo | (RD((uint8_t)(zp + 1)) << 8));
}
static inline uint16_t ea_indy(a65_cpu *c, int always)
{
    uint8_t zp = FETCH();
    uint16_t lo = RD(zp);
    uint16_t base = (uint16_t)(lo | (RD((uint8_t)(zp + 1)) << 8)), ea = (uint16_t)(base + c->y);
    if (always || (base ^ ea) & 0xFF00) {
        if (CMOS) RD(c->pc - 1);                                  /* the 65C02: the operand byte again */
        else RD((base & 0xFF00) | (ea & 0xFF));
    }
    return ea;
}
static inline uint16_t ea_zpind(a65_cpu *c)
{
    uint8_t zp = FETCH();
    uint16_t lo = RD(zp);
    return (uint16_t)(lo | (RD((uint8_t)(zp + 1)) << 8));
}

/* ---- arithmetic ---------------------------------------------------------------------------------- */
static void adc(a65_cpu *c, uint8_t m)
{
    unsigned a = c->a, carry = c->p & A65_C;
    if (!(c->p & A65_D)) {
        unsigned r = a + m + carry;
        c->p &= (uint8_t)~(A65_C | A65_V);
        if (r > 0xFF) c->p |= A65_C;
        if (~(a ^ m) & (a ^ r) & 0x80) c->p |= A65_V;
        c->a = (uint8_t)r;
        SETNZ(c->a);
        return;
    }
    /* decimal (Bruce Clark, "Decimal Mode", appendix A): NMOS takes Z from the binary sum and N, V from
       the sum before the high digit's adjustment; the 65C02 takes N and Z from the result */
    unsigned bin = (a + m + carry) & 0xFF;
    int al = (int)(a & 0x0F) + (int)(m & 0x0F) + (int)carry;
    if (al >= 0x0A) al = ((al + 0x06) & 0x0F) + 0x10;
    int r = (int)(a & 0xF0) + (int)(m & 0xF0) + al;
    c->p &= (uint8_t)~(A65_C | A65_V | A65_N | A65_Z);
    if (~(a ^ m) & (a ^ (unsigned)r) & 0x80) c->p |= A65_V;
    if (!CMOS) {
        if (r & 0x80) c->p |= A65_N;
        if (!bin) c->p |= A65_Z;
    }
    if (r >= 0xA0) r += 0x60;
    if (r >= 0x100) c->p |= A65_C;
    c->a = (uint8_t)r;
    if (CMOS) SETNZ(c->a);
}

static void sbc(a65_cpu *c, uint8_t m)
{
    unsigned a = c->a, borrow = (c->p & A65_C) ? 0 : 1;
    unsigned r = a - m - borrow;
    c->p &= (uint8_t)~(A65_C | A65_V);
    if (r < 0x100) c->p |= A65_C;
    if ((a ^ m) & (a ^ r) & 0x80) c->p |= A65_V;
    if (!(c->p & A65_D)) {
        c->a = (uint8_t)r;
        SETNZ(c->a);
        return;
    }
    int al = (int)(a & 0x0F) - (int)(m & 0x0F) - (int)borrow;
    if (!CMOS) {
        /* NMOS: N, Z (and C, V above) from the binary difference */
        SETNZ(r & 0xFF);
        if (al < 0) al = ((al - 0x06) & 0x0F) - 0x10;
        int d = (int)(a & 0xF0) - (int)(m & 0xF0) + al;
        if (d < 0) d -= 0x60;
        c->a = (uint8_t)d;
    } else {
        int d = (int)a - (int)m - (int)borrow;
        if (d < 0) d -= 0x60;
        if (al < 0) d -= 0x06;
        c->a = (uint8_t)d;
        SETNZ(c->a);
    }
}

static inline void cmp(a65_cpu *c, uint8_t reg, uint8_t m)
{
    unsigned r = (unsigned)reg - m;
    c->p = (uint8_t)((c->p & ~A65_C) | (reg >= m ? A65_C : 0));
    SETNZ(r & 0xFF);
}
static inline uint8_t asl(a65_cpu *c, uint8_t v) { c->p = (uint8_t)((c->p & ~A65_C) | (v >> 7)); v <<= 1; SETNZ(v); return v; }
static inline uint8_t lsr(a65_cpu *c, uint8_t v) { c->p = (uint8_t)((c->p & ~A65_C) | (v & 1)); v >>= 1; SETNZ(v); return v; }
static inline uint8_t rol(a65_cpu *c, uint8_t v) { uint8_t r = (uint8_t)((v << 1) | (c->p & A65_C)); c->p = (uint8_t)((c->p & ~A65_C) | (v >> 7)); SETNZ(r); return r; }
static inline uint8_t ror(a65_cpu *c, uint8_t v) { uint8_t r = (uint8_t)((v >> 1) | ((c->p & A65_C) << 7)); c->p = (uint8_t)((c->p & ~A65_C) | (v & 1)); SETNZ(r); return r; }
static inline void bit(a65_cpu *c, uint8_t m)
{
    c->p = (uint8_t)((c->p & ~(A65_N | A65_V | A65_Z)) | (m & 0xC0) | ((c->a & m) ? 0 : A65_Z));
}

/* the 65C02's decimal ADC/SBC take one more cycle: a read of the operand's address again, and for an
   immediate operand a read of $007F (ADC) or $0000 (SBC), as SingleStepTests record them: unexplained,
   and not checked on a real chip */
#define DEC_CYCLE(addr) do { if (CMOS && (c->p & A65_D)) RD(addr); } while (0)

/* bb: BBR/BBS, whose page-crossing cycle reads the next instruction's address again rather than the
   address before the carry */
static void branch(a65_cpu *c, int take, int bb)
{
    int8_t off = (int8_t)FETCH();
    if (!take) return;
    RD(c->pc);
    uint16_t to = (uint16_t)(c->pc + off);
    if ((to ^ c->pc) & 0xFF00) RD(bb ? c->pc : ((c->pc & 0xFF00) | (to & 0xFF)));
    c->pc = to;
}

/* the interrupt and BRK sequence; vec = $FFFA (NMI), $FFFC (reset), $FFFE (IRQ, BRK) */
static void interrupt(a65_cpu *c, uint16_t vec, int brk)
{
    if (brk) FETCH(); else { RD(c->pc); RD(c->pc); }
    if (vec == 0xFFFC) {            /* reset: three pushes that read instead of writing */
        RD(0x100 | c->s); c->s--; RD(0x100 | c->s); c->s--; RD(0x100 | c->s); c->s--;
    } else {
        push(c, (uint8_t)(c->pc >> 8));
        push(c, (uint8_t)c->pc);
        /* an NMI arriving during an IRQ's or BRK's pushes takes over the vector (the NMOS "hijack") */
        if (vec == 0xFFFE && c->nmi) { vec = 0xFFFA; c->nmi = 0; }
        push(c, (uint8_t)((c->p & ~A65_B) | A65_U | (brk ? A65_B : 0)));
    }
    c->p |= A65_I;
    if (CMOS) c->p &= (uint8_t)~A65_D;
    uint16_t lo = RD(vec);
    c->pc = (uint16_t)(lo | (RD(vec + 1) << 8));
}

/* ---- the unstable NMOS stores (SHA, SHX, SHY, TAS): value & (high byte of the base + 1); when the
   index carries into the high byte, that byte of the address becomes the value stored ------------- */
static void sh_store(a65_cpu *c, uint16_t base, uint8_t idx, uint8_t v)
{
    uint16_t ea = (uint16_t)(base + idx);
    RD((base & 0xFF00) | (ea & 0xFF));
    uint8_t val = (uint8_t)(v & ((base >> 8) + 1));
    if ((base ^ ea) & 0xFF00) ea = (uint16_t)((val << 8) | (ea & 0xFF));
    WR(ea, val);
}

int a65_cpu_step(a65_cpu *c)
{
    uint64_t start = c->cycles;
    uint16_t ea;
    uint8_t v;

    if (c->reset) {
        c->reset = 0; c->halted = 0; c->waiting = 0;
        RD(c->pc);
        interrupt(c, 0xFFFC, 0);
        return (int)(c->cycles - start);
    }
    if (c->halted) { c->cycles++; return 1; }
    if (c->nmi) {
        c->nmi = 0; c->waiting = 0;
        interrupt(c, 0xFFFA, 0);
        return (int)(c->cycles - start);
    }
    if (c->irq && c->waiting) c->waiting = 0;          /* WAI ends on IRQ even with I set */
    if (c->waiting) { c->cycles++; return 1; }
    if (c->irq && !(c->p & A65_I)) {
        interrupt(c, 0xFFFE, 0);
        return (int)(c->cycles - start);
    }

    uint8_t opc = FETCH();
    switch (opc) {
    /* ---- loads, stores, transfers ---------------------------------------------------------------- */
    case 0xA9: c->a = FETCH(); SETNZ(c->a); break;
    case 0xA5: c->a = RD(ea_zp(c)); SETNZ(c->a); break;
    case 0xB5: c->a = RD(ea_zpi(c, c->x)); SETNZ(c->a); break;
    case 0xAD: c->a = RD(ea_abs(c)); SETNZ(c->a); break;
    case 0xBD: c->a = RD(ea_absi(c, c->x, 0)); SETNZ(c->a); break;
    case 0xB9: c->a = RD(ea_absi(c, c->y, 0)); SETNZ(c->a); break;
    case 0xA1: c->a = RD(ea_indx(c)); SETNZ(c->a); break;
    case 0xB1: c->a = RD(ea_indy(c, 0)); SETNZ(c->a); break;
    case 0xA2: c->x = FETCH(); SETNZ(c->x); break;
    case 0xA6: c->x = RD(ea_zp(c)); SETNZ(c->x); break;
    case 0xB6: c->x = RD(ea_zpi(c, c->y)); SETNZ(c->x); break;
    case 0xAE: c->x = RD(ea_abs(c)); SETNZ(c->x); break;
    case 0xBE: c->x = RD(ea_absi(c, c->y, 0)); SETNZ(c->x); break;
    case 0xA0: c->y = FETCH(); SETNZ(c->y); break;
    case 0xA4: c->y = RD(ea_zp(c)); SETNZ(c->y); break;
    case 0xB4: c->y = RD(ea_zpi(c, c->x)); SETNZ(c->y); break;
    case 0xAC: c->y = RD(ea_abs(c)); SETNZ(c->y); break;
    case 0xBC: c->y = RD(ea_absi(c, c->x, 0)); SETNZ(c->y); break;
    case 0x85: WR(ea_zp(c), c->a); break;
    case 0x95: WR(ea_zpi(c, c->x), c->a); break;
    case 0x8D: WR(ea_abs(c), c->a); break;
    case 0x9D: WR(ea_absi(c, c->x, 1), c->a); break;
    case 0x99: WR(ea_absi(c, c->y, 1), c->a); break;
    case 0x81: WR(ea_indx(c), c->a); break;
    case 0x91: WR(ea_indy(c, 1), c->a); break;
    case 0x86: WR(ea_zp(c), c->x); break;
    case 0x96: WR(ea_zpi(c, c->y), c->x); break;
    case 0x8E: WR(ea_abs(c), c->x); break;
    case 0x84: WR(ea_zp(c), c->y); break;
    case 0x94: WR(ea_zpi(c, c->x), c->y); break;
    case 0x8C: WR(ea_abs(c), c->y); break;
    case 0xAA: RD(c->pc); c->x = c->a; SETNZ(c->x); break;
    case 0xA8: RD(c->pc); c->y = c->a; SETNZ(c->y); break;
    case 0x8A: RD(c->pc); c->a = c->x; SETNZ(c->a); break;
    case 0x98: RD(c->pc); c->a = c->y; SETNZ(c->a); break;
    case 0xBA: RD(c->pc); c->x = c->s; SETNZ(c->x); break;
    case 0x9A: RD(c->pc); c->s = c->x; break;

    /* ---- arithmetic and logic -------------------------------------------------------------------- */
#define ALU(base, OPER)                                                                     \
    case base + 0x09: v = FETCH(); OPER; break;                                              \
    case base + 0x05: v = RD(ea = ea_zp(c)); OPER; break;                                    \
    case base + 0x15: v = RD(ea = ea_zpi(c, c->x)); OPER; break;                             \
    case base + 0x0D: v = RD(ea = ea_abs(c)); OPER; break;                                   \
    case base + 0x1D: v = RD(ea = ea_absi(c, c->x, 0)); OPER; break;                         \
    case base + 0x19: v = RD(ea = ea_absi(c, c->y, 0)); OPER; break;                         \
    case base + 0x01: v = RD(ea = ea_indx(c)); OPER; break;                                  \
    case base + 0x11: v = RD(ea = ea_indy(c, 0)); OPER; break;
    ALU(0x00, c->a |= v; SETNZ(c->a))
    ALU(0x20, c->a &= v; SETNZ(c->a))
    ALU(0x40, c->a ^= v; SETNZ(c->a))
    ALU(0xC0, cmp(c, c->a, v))
#undef ALU
    /* ADC/SBC: the 65C02's decimal cycle re-reads the operand's address (or, immediate, the operand) */
    case 0x69: v = FETCH(); DEC_CYCLE(0x7F); adc(c, v); break;
    case 0x65: v = RD(ea = ea_zp(c)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x75: v = RD(ea = ea_zpi(c, c->x)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x6D: v = RD(ea = ea_abs(c)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x7D: v = RD(ea = ea_absi(c, c->x, 0)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x79: v = RD(ea = ea_absi(c, c->y, 0)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x61: v = RD(ea = ea_indx(c)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x71: v = RD(ea = ea_indy(c, 0)); DEC_CYCLE(ea); adc(c, v); break;
    case 0xE9: case 0xEB:
        if (opc == 0xEB && CMOS) break;               /* a one-byte, one-cycle NOP there */
        v = FETCH(); DEC_CYCLE(0x0000); sbc(c, v); break;
    case 0xE5: v = RD(ea = ea_zp(c)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xF5: v = RD(ea = ea_zpi(c, c->x)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xED: v = RD(ea = ea_abs(c)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xFD: v = RD(ea = ea_absi(c, c->x, 0)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xF9: v = RD(ea = ea_absi(c, c->y, 0)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xE1: v = RD(ea = ea_indx(c)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xF1: v = RD(ea = ea_indy(c, 0)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0xE0: cmp(c, c->x, FETCH()); break;
    case 0xE4: cmp(c, c->x, RD(ea_zp(c))); break;
    case 0xEC: cmp(c, c->x, RD(ea_abs(c))); break;
    case 0xC0: cmp(c, c->y, FETCH()); break;
    case 0xC4: cmp(c, c->y, RD(ea_zp(c))); break;
    case 0xCC: cmp(c, c->y, RD(ea_abs(c))); break;
    case 0x24: bit(c, RD(ea_zp(c))); break;
    case 0x2C: bit(c, RD(ea_abs(c))); break;

    /* ---- read-modify-write ----------------------------------------------------------------------- */
#define RMW_AT(addr, OPER) do { ea = (addr); v = RD(ea); if (CMOS) RD(ea); else WR(ea, v); v = OPER; WR(ea, v); } while (0)
#define SHIFT(base, F)                                                                      \
    case base + 0x0A: RD(c->pc); c->a = F(c, c->a); break;                                    \
    case base + 0x06: RMW_AT(ea_zp(c), F(c, v)); break;                                       \
    case base + 0x16: RMW_AT(ea_zpi(c, c->x), F(c, v)); break;                                \
    case base + 0x0E: RMW_AT(ea_abs(c), F(c, v)); break;                                      \
    case base + 0x1E: RMW_AT(ea_absi(c, c->x, !CMOS), F(c, v)); break;
    SHIFT(0x00, asl)
    SHIFT(0x20, rol)
    SHIFT(0x40, lsr)
    SHIFT(0x60, ror)
#undef SHIFT
    case 0xE6: RMW_AT(ea_zp(c), (uint8_t)(v + 1)); SETNZ(v); break;
    case 0xF6: RMW_AT(ea_zpi(c, c->x), (uint8_t)(v + 1)); SETNZ(v); break;
    case 0xEE: RMW_AT(ea_abs(c), (uint8_t)(v + 1)); SETNZ(v); break;
    case 0xFE: RMW_AT(ea_absi(c, c->x, 1), (uint8_t)(v + 1)); SETNZ(v); break;
    case 0xC6: RMW_AT(ea_zp(c), (uint8_t)(v - 1)); SETNZ(v); break;
    case 0xD6: RMW_AT(ea_zpi(c, c->x), (uint8_t)(v - 1)); SETNZ(v); break;
    case 0xCE: RMW_AT(ea_abs(c), (uint8_t)(v - 1)); SETNZ(v); break;
    case 0xDE: RMW_AT(ea_absi(c, c->x, 1), (uint8_t)(v - 1)); SETNZ(v); break;
    case 0xE8: RD(c->pc); c->x++; SETNZ(c->x); break;
    case 0xC8: RD(c->pc); c->y++; SETNZ(c->y); break;
    case 0xCA: RD(c->pc); c->x--; SETNZ(c->x); break;
    case 0x88: RD(c->pc); c->y--; SETNZ(c->y); break;

    /* ---- flags ----------------------------------------------------------------------------------- */
    case 0x18: RD(c->pc); c->p &= (uint8_t)~A65_C; break;
    case 0x38: RD(c->pc); c->p |= A65_C; break;
    case 0x58: RD(c->pc); c->p &= (uint8_t)~A65_I; break;
    case 0x78: RD(c->pc); c->p |= A65_I; break;
    case 0xD8: RD(c->pc); c->p &= (uint8_t)~A65_D; break;
    case 0xF8: RD(c->pc); c->p |= A65_D; break;
    case 0xB8: RD(c->pc); c->p &= (uint8_t)~A65_V; break;
    case 0xEA: RD(c->pc); break;

    /* ---- stack ----------------------------------------------------------------------------------- */
    case 0x48: RD(c->pc); push(c, c->a); break;
    case 0x08: RD(c->pc); push(c, c->p | A65_B | A65_U); break;
    case 0x68: RD(c->pc); RD(0x100 | c->s); c->a = pull(c); SETNZ(c->a); break;
    case 0x28: RD(c->pc); RD(0x100 | c->s); c->p = (uint8_t)((pull(c) | A65_U) & ~A65_B); break;

    /* ---- jumps and calls ------------------------------------------------------------------------- */
    case 0x4C: c->pc = ea_abs(c); break;
    case 0x6C: {
        uint16_t ptr = ea_abs(c);
        if (CMOS) {
            uint16_t lo = RD(ptr);
            c->pc = (uint16_t)(lo | (RD((uint16_t)(ptr + 1)) << 8));
            RD((uint16_t)(ptr + 1));                    /* the cycle that fixed the page wrap */
        } else {
            uint16_t lo = RD(ptr);
            c->pc = (uint16_t)(lo | (RD((ptr & 0xFF00) | ((ptr + 1) & 0xFF)) << 8));   /* the page wrap */
        }
        break;
    }
    case 0x20: {
        uint16_t lo = FETCH();
        RD(0x100 | c->s);
        push(c, (uint8_t)(c->pc >> 8));
        push(c, (uint8_t)c->pc);
        c->pc = (uint16_t)(lo | (RD(c->pc) << 8));
        break;
    }
    case 0x60: {
        RD(c->pc); RD(0x100 | c->s);
        uint16_t lo = pull(c);
        c->pc = (uint16_t)(lo | (pull(c) << 8));
        RD(c->pc); c->pc++;
        break;
    }
    case 0x40: {
        RD(c->pc); RD(0x100 | c->s);
        c->p = (uint8_t)((pull(c) | A65_U) & ~A65_B);
        uint16_t lo = pull(c);
        c->pc = (uint16_t)(lo | (pull(c) << 8));
        break;
    }
    case 0x00: interrupt(c, 0xFFFE, 1); break;

    /* ---- branches -------------------------------------------------------------------------------- */
    case 0x10: branch(c, !(c->p & A65_N), 0); break;
    case 0x30: branch(c, c->p & A65_N, 0); break;
    case 0x50: branch(c, !(c->p & A65_V), 0); break;
    case 0x70: branch(c, c->p & A65_V, 0); break;
    case 0x90: branch(c, !(c->p & A65_C), 0); break;
    case 0xB0: branch(c, c->p & A65_C, 0); break;
    case 0xD0: branch(c, !(c->p & A65_Z), 0); break;
    case 0xF0: branch(c, c->p & A65_Z, 0); break;

    default:
        if (CMOS) goto cmos;
        goto nmos;
    }
    return (int)(c->cycles - start);

cmos:
    /* ---- the 65C02's additions and its NOPs ------------------------------------------------------ */
    switch (opc) {
    case 0x80: branch(c, 1, 0); break;
    case 0x12: v = RD(ea_zpind(c)); c->a |= v; SETNZ(c->a); break;
    case 0x32: v = RD(ea_zpind(c)); c->a &= v; SETNZ(c->a); break;
    case 0x52: v = RD(ea_zpind(c)); c->a ^= v; SETNZ(c->a); break;
    case 0x72: v = RD(ea = ea_zpind(c)); DEC_CYCLE(ea); adc(c, v); break;
    case 0x92: WR(ea_zpind(c), c->a); break;
    case 0xB2: c->a = RD(ea_zpind(c)); SETNZ(c->a); break;
    case 0xD2: cmp(c, c->a, RD(ea_zpind(c))); break;
    case 0xF2: v = RD(ea = ea_zpind(c)); DEC_CYCLE(ea); sbc(c, v); break;
    case 0x89: v = FETCH(); c->p = (uint8_t)((c->p & ~A65_Z) | ((c->a & v) ? 0 : A65_Z)); break;
    case 0x34: bit(c, RD(ea_zpi(c, c->x))); break;
    case 0x3C: bit(c, RD(ea_absi(c, c->x, 0))); break;
    case 0x1A: RD(c->pc); c->a++; SETNZ(c->a); break;
    case 0x3A: RD(c->pc); c->a--; SETNZ(c->a); break;
    case 0x64: WR(ea_zp(c), 0); break;
    case 0x74: WR(ea_zpi(c, c->x), 0); break;
    case 0x9C: WR(ea_abs(c), 0); break;
    case 0x9E: WR(ea_absi(c, c->x, 1), 0); break;
    case 0x04: case 0x0C: case 0x14: case 0x1C:
        ea = (opc & 0x08) ? ea_abs(c) : ea_zp(c);
        v = RD(ea); RD(ea);
        c->p = (uint8_t)((c->p & ~A65_Z) | ((c->a & v) ? 0 : A65_Z));
        WR(ea, (opc & 0x10) ? (v & ~c->a) : (v | c->a));      /* TSB sets, TRB clears */
        break;
    case 0x5A: RD(c->pc); push(c, c->y); break;
    case 0xDA: RD(c->pc); push(c, c->x); break;
    case 0x7A: RD(c->pc); RD(0x100 | c->s); c->y = pull(c); SETNZ(c->y); break;
    case 0xFA: RD(c->pc); RD(0x100 | c->s); c->x = pull(c); SETNZ(c->x); break;
    case 0x7C: {
        uint16_t ptr = (uint16_t)(ea_abs(c) + c->x);
        RD(c->pc - 2);                                  /* the low operand byte again */
        uint16_t lo = RD(ptr);
        c->pc = (uint16_t)(lo | (RD((uint16_t)(ptr + 1)) << 8));
        break;
    }
    case 0xCB:                                          /* WAI */
        if (c->type != A65_65C02) { RD(c->pc); break; }
        RD(c->pc); RD(c->pc); c->waiting = 1; break;
    case 0xDB:                                          /* STP */
        if (c->type != A65_65C02) { RD(c->pc); break; }
        RD(c->pc); RD(c->pc); c->halted = 1; break;
    /* the two-byte NOPs, immediate */
    case 0x02: case 0x22: case 0x42: case 0x62: case 0x82: case 0xC2: case 0xE2: FETCH(); break;
    case 0x44: RD(ea_zp(c)); break;
    case 0x54: case 0xD4: case 0xF4: RD(ea_zpi(c, c->x)); break;
    case 0x5C:
        /* three bytes; WDC's data sheet gives eight cycles, SingleStepTests record four (the operand
           byte read again), and the tests are what this core is checked against (docs/STATUS.md) */
        ea_abs(c); RD(c->pc - 1);
        break;
    case 0xDC: case 0xFC: ea_abs(c); RD(c->pc - 1); break;
    default:
        if ((opc & 0x07) == 0x07 && c->type == A65_65C02) {
            if (opc & 0x08) {                           /* BBR/BBS */
                uint8_t zp = FETCH();
                v = RD(zp); RD(zp);
                int bitset = (v >> ((opc >> 4) & 7)) & 1;
                branch(c, (opc & 0x80) ? bitset : !bitset, 1);
            } else {                                    /* RMB/SMB */
                ea = ea_zp(c);
                v = RD(ea); RD(ea);
                uint8_t m = (uint8_t)(1u << ((opc >> 4) & 7));
                WR(ea, (opc & 0x80) ? (v | m) : (v & ~m));
            }
            break;
        }
        /* $x3, $xB and (on non-WDC parts) $x7, $xF: one byte, one cycle */
        break;
    }
    return (int)(c->cycles - start);

nmos:
    /* ---- the NMOS 6502's undocumented opcodes ---------------------------------------------------- */
    switch (opc) {
#define COMBO(base, OPER)                                                                   \
    case base + 0x07: RMW_AT(ea_zp(c), OPER); break;                                          \
    case base + 0x17: RMW_AT(ea_zpi(c, c->x), OPER); break;                                   \
    case base + 0x0F: RMW_AT(ea_abs(c), OPER); break;                                         \
    case base + 0x1F: RMW_AT(ea_absi(c, c->x, 1), OPER); break;                               \
    case base + 0x1B: RMW_AT(ea_absi(c, c->y, 1), OPER); break;                               \
    case base + 0x03: RMW_AT(ea_indx(c), OPER); break;                                        \
    case base + 0x13: RMW_AT(ea_indy(c, 1), OPER); break;
    COMBO(0x00, (v = asl(c, v), c->a |= v, SETNZ(c->a), v))                       /* SLO */
    COMBO(0x20, (v = rol(c, v), c->a &= v, SETNZ(c->a), v))                       /* RLA */
    COMBO(0x40, (v = lsr(c, v), c->a ^= v, SETNZ(c->a), v))                       /* SRE */
    COMBO(0x60, (v = ror(c, v), adc(c, v), v))                                    /* RRA */
    COMBO(0xC0, (v = (uint8_t)(v - 1), cmp(c, c->a, v), v))                       /* DCP */
    COMBO(0xE0, (v = (uint8_t)(v + 1), sbc(c, v), v))                             /* ISC */
#undef COMBO
    case 0x87: WR(ea_zp(c), c->a & c->x); break;                                  /* SAX */
    case 0x97: WR(ea_zpi(c, c->y), c->a & c->x); break;
    case 0x8F: WR(ea_abs(c), c->a & c->x); break;
    case 0x83: WR(ea_indx(c), c->a & c->x); break;
    case 0xA7: c->a = c->x = RD(ea_zp(c)); SETNZ(c->a); break;                    /* LAX */
    case 0xB7: c->a = c->x = RD(ea_zpi(c, c->y)); SETNZ(c->a); break;
    case 0xAF: c->a = c->x = RD(ea_abs(c)); SETNZ(c->a); break;
    case 0xBF: c->a = c->x = RD(ea_absi(c, c->y, 0)); SETNZ(c->a); break;
    case 0xA3: c->a = c->x = RD(ea_indx(c)); SETNZ(c->a); break;
    case 0xB3: c->a = c->x = RD(ea_indy(c, 0)); SETNZ(c->a); break;
    case 0xAB: c->a = c->x = (uint8_t)((c->a | 0xEE) & FETCH()); SETNZ(c->a); break;   /* LXA, magic $EE */
    case 0x8B: c->a = (uint8_t)((c->a | 0xEE) & c->x & FETCH()); SETNZ(c->a); break;   /* ANE, magic $EE */
    case 0x0B: case 0x2B: c->a &= FETCH(); SETNZ(c->a); c->p = (uint8_t)((c->p & ~A65_C) | (c->a >> 7)); break;
    case 0x4B: c->a &= FETCH(); c->a = lsr(c, c->a); break;                       /* ALR */
    case 0x6B: {                                                                   /* ARR */
        uint8_t t = (uint8_t)(c->a & FETCH());
        uint8_t r = (uint8_t)((t >> 1) | ((c->p & A65_C) << 7));
        if (!(c->p & A65_D)) {
            SETNZ(r);
            c->p = (uint8_t)((c->p & ~(A65_C | A65_V)) | ((r >> 6) & 1) | (((r >> 6) ^ (r >> 5)) & 1 ? A65_V : 0));
            c->a = r;
        } else {
            SETNZ(r);
            c->p = (uint8_t)((c->p & ~A65_V) | (((r ^ t) & 0x40) ? A65_V : 0));
            if ((t & 0x0F) + (t & 0x01) > 5) r = (uint8_t)((r & 0xF0) | ((r + 6) & 0x0F));
            if ((t & 0xF0) + (t & 0x10) > 0x50) { r = (uint8_t)(r + 0x60); c->p |= A65_C; } else c->p &= (uint8_t)~A65_C;
            c->a = r;
        }
        break;
    }
    case 0xCB: {                                                                   /* SBX */
        uint8_t m = FETCH(), t = (uint8_t)(c->a & c->x);
        c->p = (uint8_t)((c->p & ~A65_C) | (t >= m ? A65_C : 0));
        c->x = (uint8_t)(t - m); SETNZ(c->x);
        break;
    }
    case 0xBB: {                                                                   /* LAS */
        v = RD(ea_absi(c, c->y, 0));
        c->a = c->x = c->s = (uint8_t)(v & c->s); SETNZ(c->a);
        break;
    }
    case 0x9F: ea = ea_abs(c); sh_store(c, ea, c->y, c->a & c->x); break;         /* SHA abs,y */
    case 0x93: {                                                                   /* SHA (zp),y */
        uint8_t zp = FETCH();
        uint16_t lo = RD(zp);
        ea = (uint16_t)(lo | (RD((uint8_t)(zp + 1)) << 8));
        sh_store(c, ea, c->y, c->a & c->x);
        break;
    }
    case 0x9E: ea = ea_abs(c); sh_store(c, ea, c->y, c->x); break;                /* SHX */
    case 0x9C: ea = ea_abs(c); sh_store(c, ea, c->x, c->y); break;                /* SHY */
    case 0x9B: ea = ea_abs(c); c->s = (uint8_t)(c->a & c->x); sh_store(c, ea, c->y, c->s); break;   /* TAS */
    /* NOPs */
    case 0x1A: case 0x3A: case 0x5A: case 0x7A: case 0xDA: case 0xFA: RD(c->pc); break;
    case 0x80: case 0x82: case 0x89: case 0xC2: case 0xE2: FETCH(); break;
    case 0x04: case 0x44: case 0x64: RD(ea_zp(c)); break;
    case 0x14: case 0x34: case 0x54: case 0x74: case 0xD4: case 0xF4: RD(ea_zpi(c, c->x)); break;
    case 0x0C: RD(ea_abs(c)); break;
    case 0x1C: case 0x3C: case 0x5C: case 0x7C: case 0xDC: case 0xFC: RD(ea_absi(c, c->x, 0)); break;
    default:                                                                       /* JAM */
        RD(c->pc); RD(0xFFFF); RD(0xFFFE); RD(0xFFFE); RD(0xFFFF); RD(0xFFFF); RD(0xFFFF); RD(0xFFFF);
        RD(0xFFFF); RD(0xFFFF);
        c->halted = 1;
        break;
    }
    return (int)(c->cycles - start);
}
