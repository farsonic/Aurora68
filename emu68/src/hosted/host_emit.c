// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS (docs/native/01-plan.md, step 1b): the hosted half of EMIT_G (hosted_emit.h).

    Each access to the 68k's memory becomes, in a process:
        the address, in 32 bits:   (An) is An itself; d(An) is computed into a scratch register with a 32-bit add,
                                   so it wraps at 4 GB as on the 68k; -(An) and (An)+ update An with a 32-bit
                                   add before or after, as the pre/post-index forms did
        the access:                [x12, wADDR, uxtw]: the guest base plus the address
        the byte order:            a little-endian host swaps after a load (rev, rev16 and sxth for a signed
                                   word) and before a store (into a scratch register: the value must not change)
    A big-endian host (the Pi's order, the step 1b test build) needs no swaps. Pairs, 64-bit, FPU and exclusive
    accesses, which have no [base, wN, uxtw] form, get the host address in a scratch register first.
    GA() inside EMIT_S records an access and returns a marker word (udf #0x4700 + its number, in memory order as
    every word the encoders return); host_emit_seq()
    emits the list and each access in place of its marker. The number is taken when GA() runs, so the order in
    which C evaluates the list's elements does not matter.
*/
#include <stdint.h>
#include "support.h"
#include "M68k.h"
#include "RegisterAllocator.h"
#include "A64.h"
#include "hosted_emit.h"

uint32_t host_emit_starved;
uint32_t host_emit_swap = (__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__);
#define HOST_SWAPS host_emit_swap

enum { WB_NONE, WB_PRE, WB_POST };

static int32_t sext9(int32_t v)
{
    return (int32_t)((uint32_t)v << 23) >> 23;
}

// rd = rn + offset in 32 bits (rd may be rn)
static void add32(struct TranslatorContext *ctx, uint8_t rd, uint8_t rn, int32_t offset)
{
    if (offset >= 0 && offset < 4096) {
        EMIT(ctx, add_immed(rd, rn, offset));
    } else if (offset < 0 && offset > -4096) {
        EMIT(ctx, sub_immed(rd, rn, -offset));
    } else {
        // only reached for long displacements; rd is a scratch register here, never rn
        EMIT(ctx,
            mov_immed_u16(rd, (uint32_t)offset & 0xffff, 0),
            movk_immed_u16(rd, (uint32_t)offset >> 16, 1),
            add_reg(rd, rn, rd, LSL, 0)
        );
    }
}

static uint8_t scratch(struct TranslatorContext *ctx)
{
    uint8_t r = RA_AllocARMRegister(ctx);
    if (r == 0xff) {
        host_emit_starved++;
    }
    return r;
}


static void free_if(struct TranslatorContext *ctx, uint8_t r)
{
    if (r != 0xff) {
        RA_FreeARMRegister(ctx, r);
    }
}

/* The 68k address of an access as a w register. Pre-index updates rn first; an offset without writeback goes into
   `into` (or a scratch register, then *freed is set); post-index is done by the caller after the access. */
static uint8_t guest_addr(struct TranslatorContext *ctx, uint8_t rn, int32_t offset, int wb, uint8_t into,
                          uint8_t *freed)
{
    if (wb == WB_PRE) {
        add32(ctx, rn, rn, offset);
        return rn;
    }
    if (wb == WB_POST || offset == 0) {
        return rn;
    }
    if (into == 0xff) {
        into = scratch(ctx);
        *freed = into;
    }
    add32(ctx, into, rn, offset);
    return into;
}

/* The host address (x register) of 68k address addr: the base plus addr, zero-extended. Uses *freed's scratch
   register when there is one, else a new one. */
static uint8_t host_addr(struct TranslatorContext *ctx, uint8_t addr, uint8_t *freed)
{
    if (*freed == 0xff) {
        *freed = scratch(ctx);
    }
    EMIT(ctx, add64_reg_ext(*freed, REG_GUEST_BASE, addr, UXTW, 0));
    return *freed;
}

static uint32_t swap_op(int size, uint8_t rd, uint8_t rn)
{
    return size == 8 ? rev64(rd, rn) : size == 4 ? rev(rd, rn) : rev16(rd, rn);
}

/* one register, 1, 2, 4 or 8 bytes */
static void gpr(struct TranslatorContext *ctx, int store, int size, int sext, uint8_t rn, uint8_t rt,
                int32_t offset, int wb)
{
    uint8_t t_addr = 0xff;
    uint8_t t_val = 0xff;
    // a load may compute its address in its own destination
    uint8_t into = (!store && rt != 31 && rt != rn) ? rt : 0xff;
    uint8_t addr = guest_addr(ctx, rn, offset, wb, into, &t_addr);

    if (size == 8) {
        uint8_t x;
        if (!store && into != 0xff) {
            uint8_t own = rt;
            x = host_addr(ctx, addr, &own);
        } else {
            x = host_addr(ctx, addr, &t_addr);
        }
        if (!store) {
            EMIT(ctx, ldr64_offset(x, rt, 0));
            if (HOST_SWAPS) {
                EMIT(ctx, rev64(rt, rt));
            }
        } else {
            uint8_t val = rt;
            if (HOST_SWAPS && rt != 31) {
                t_val = scratch(ctx);
                val = t_val;
                EMIT(ctx, rev64(val, rt));
            }
            EMIT(ctx, str64_offset(x, val, 0));
        }
    } else if (!store) {
        switch (size) {
            case 4:
                EMIT(ctx, ldr_regoffset(REG_GUEST_BASE, rt, addr, UXTW, 0));
                if (HOST_SWAPS) {
                    EMIT(ctx, rev(rt, rt));
                }
                break;
            case 2:
                if (HOST_SWAPS) {
                    EMIT(ctx, ldrh_regoffset(REG_GUEST_BASE, rt, addr, UXTW, 0), rev16(rt, rt));
                    if (sext) {
                        EMIT(ctx, sxth(rt, rt));
                    }
                } else if (sext) {
                    EMIT(ctx, ldrsh_regoffset(REG_GUEST_BASE, rt, addr, UXTW, 0));
                } else {
                    EMIT(ctx, ldrh_regoffset(REG_GUEST_BASE, rt, addr, UXTW, 0));
                }
                break;
            default:
                if (sext) {
                    EMIT(ctx, ldrsb_regoffset(REG_GUEST_BASE, rt, addr, UXTW));
                } else {
                    EMIT(ctx, ldrb_regoffset(REG_GUEST_BASE, rt, addr, UXTW));
                }
                break;
        }
    } else {
        uint8_t val = rt;
        if (HOST_SWAPS && size > 1 && rt != 31) {
            t_val = scratch(ctx);
            val = t_val;
            EMIT(ctx, swap_op(size, val, rt));
        }
        switch (size) {
            case 4:
                EMIT(ctx, str_regoffset(REG_GUEST_BASE, val, addr, UXTW, 0));
                break;
            case 2:
                EMIT(ctx, strh_regoffset(REG_GUEST_BASE, val, addr, UXTW, 0));
                break;
            default:
                EMIT(ctx, strb_regoffset(REG_GUEST_BASE, val, addr, UXTW));
                break;
        }
    }

    if (wb == WB_POST) {
        add32(ctx, rn, rn, offset);
    }
    free_if(ctx, t_addr);
    free_if(ctx, t_val);
}

/* two registers of 4 or 8 bytes; imm in bytes */
static void pair(struct TranslatorContext *ctx, int store, int size, uint8_t rn, uint8_t rt1, uint8_t rt2,
                 int32_t imm, int wb)
{
    uint8_t t_addr = 0xff;
    uint8_t t1 = 0xff, t2 = 0xff;
    uint8_t x = host_addr(ctx, guest_addr(ctx, rn, imm, wb, 0xff, &t_addr), &t_addr);

    if (!store) {
        EMIT(ctx, size == 8 ? ldp64(x, rt1, rt2, 0) : ldp(x, rt1, rt2, 0));
        if (HOST_SWAPS) {
            EMIT(ctx, swap_op(size, rt1, rt1), swap_op(size, rt2, rt2));
        }
    } else {
        uint8_t v1 = rt1, v2 = rt2;
        if (HOST_SWAPS) {
            if (rt1 != 31) {
                t1 = scratch(ctx);
                v1 = t1;
                EMIT(ctx, swap_op(size, v1, rt1));
            }
            if (rt2 != 31) {
                t2 = scratch(ctx);
                v2 = t2;
                EMIT(ctx, swap_op(size, v2, rt2));
            }
        }
        EMIT(ctx, size == 8 ? stp64(x, v1, v2, 0) : stp(x, v1, v2, 0));
    }

    if (wb == WB_POST) {
        add32(ctx, rn, rn, imm);
    }
    free_if(ctx, t_addr);
    free_if(ctx, t1);
    free_if(ctx, t2);
}

/* a d (8) or s (4) register */
static void fp(struct TranslatorContext *ctx, int store, int size, uint8_t v, uint8_t rn, int32_t offset, int wb)
{
    uint8_t t_addr = 0xff;
    uint8_t t_val = 0xff;
    uint8_t x = host_addr(ctx, guest_addr(ctx, rn, offset, wb, 0xff, &t_addr), &t_addr);

    if (!HOST_SWAPS) {
        if (size == 8) {
            EMIT(ctx, store ? fstd(v, x, 0) : fldd(v, x, 0));
        } else {
            EMIT(ctx, store ? fsts(v, x, 0) : flds(v, x, 0));
        }
    } else if (!store) {
        // through x: load, swap, move to the FPU register (fmov d, x / fmov s, w)
        EMIT(ctx, size == 8 ? ldr64_offset(x, x, 0) : ldr_offset(x, x, 0), swap_op(size, x, x),
             size == 8 ? fmov_from_reg(v, x) : I32(0x1e270000 | (v & 31) | ((x & 31) << 5)));
    } else {
        t_val = scratch(ctx);
        EMIT(ctx, size == 8 ? fmov_to_reg(t_val, v) : I32(0x1e260000 | (t_val & 31) | ((v & 31) << 5)),
             swap_op(size, t_val, t_val), size == 8 ? str64_offset(x, t_val, 0) : str_offset(x, t_val, 0));
    }

    if (wb == WB_POST) {
        add32(ctx, rn, rn, offset);
    }
    free_if(ctx, t_addr);
    free_if(ctx, t_val);
}

/* exclusive load: the host address is computed before the ldxr, so a retry loop must branch to the address's add,
   not to the ldxr itself (the translator's loops are reviewed where they are converted) */
static void ldx(struct TranslatorContext *ctx, int size, uint8_t rn, uint8_t rt)
{
    uint8_t t_addr = 0xff;
    uint8_t x = host_addr(ctx, rn, &t_addr);
    EMIT(ctx, size == 4 ? ldxr(x, rt) : size == 2 ? ldxrh(x, rt) : ldxrb(x, rt));
    if (HOST_SWAPS && size > 1) {
        EMIT(ctx, swap_op(size, rt, rt));
    }
    free_if(ctx, t_addr);
}

static void stx(struct TranslatorContext *ctx, int size, int rel, uint8_t rn, uint8_t rt, uint8_t rs)
{
    uint8_t t_addr = 0xff;
    uint8_t t_val = 0xff;
    uint8_t val = rt;
    uint8_t x = host_addr(ctx, rn, &t_addr);
    if (HOST_SWAPS && size > 1 && rt != 31) {
        t_val = scratch(ctx);
        val = t_val;
        EMIT(ctx, swap_op(size, val, rt));
    }
    if (rel) {
        EMIT(ctx, size == 4 ? stlxr(x, val, rs) : size == 2 ? stlxrh(x, val, rs) : stlxrb(x, val, rs));
    } else {
        EMIT(ctx, size == 4 ? stxr(x, val, rs) : size == 2 ? I32(0x48007c00 | ((rs & 31) << 16) | ((x & 31) << 5)
                  | (val & 31)) : stxrb(x, val, rs));
    }
    free_if(ctx, t_addr);
    free_if(ctx, t_val);
}

/* register offset (ldr w, [xn, wm, uxtw #s]): the 68k address is rn + (rm << s) in 32 bits, then a plain access */
static void regoff(struct TranslatorContext *ctx, int size, uint8_t rn, uint8_t rt, uint8_t rm, uint8_t lsl)
{
    uint8_t t = (rt != rn && rt != rm && rt != 31) ? rt : scratch(ctx);
    EMIT(ctx, add_reg(t, rn, rm, LSL, lsl ? (size == 8 ? 3 : size == 4 ? 2 : size == 2 ? 1 : 0) : 0));
    gpr(ctx, 0, size, 0, t, rt, 0, WB_NONE);
    if (t != rt) {
        RA_FreeARMRegister(ctx, t);
    }
}

/* ---- GA() and EMIT_S ---- */

#define GA_MARK 0x00004700u
#define GA_MAX  64

typedef void (*ga_fn)(struct TranslatorContext *ctx, const int32_t *a);
static struct { ga_fn fn; int32_t a[4]; int used; } pending[GA_MAX];
static uint32_t pending_n;

static uint32_t ga_record(ga_fn fn, int32_t a0, int32_t a1, int32_t a2, int32_t a3)
{
    uint32_t i = pending_n++;
    if (i >= GA_MAX) {
        kprintf("[HOST] too many accesses in one EMIT_S\n");
        return 0;
    }
    pending[i].fn = fn;
    pending[i].a[0] = a0;
    pending[i].a[1] = a1;
    pending[i].a[2] = a2;
    pending[i].a[3] = a3;
    pending[i].used = 0;
    return I32(GA_MARK | i);
}

/* A branch in the list with a fixed offset counts words of the list; once an access has grown into several words,
   its offset is recomputed: a branch to an access goes to the start of the access's sequence (an exclusive
   retry loop computes the host address again), one past the list's end keeps its distance from the end. */
static int branch_field(uint32_t w, int32_t *off)
{
    if ((w & 0xff000010) == 0x54000000 || (w & 0x7e000000) == 0x34000000) {     /* b.cond, cbz/cbnz */
        *off = (int32_t)(w << 8) >> 13;
        return 19;
    }
    if ((w & 0x7e000000) == 0x36000000) {                                       /* tbz/tbnz */
        *off = (int32_t)(w << 13) >> 18;
        return 14;
    }
    if ((w & 0xfc000000) == 0x14000000) {                                       /* b */
        *off = (int32_t)(w << 6) >> 6;
        return 26;
    }
    return 0;
}

static uint32_t branch_set(uint32_t w, int bits, int32_t off)
{
    if (bits == 26) {
        return (w & 0xfc000000) | ((uint32_t)off & 0x03ffffff);
    }
    uint32_t mask = ((1u << bits) - 1) << 5;
    return (w & ~mask) | (((uint32_t)off << 5) & mask);
}

uint32_t *host_emit_seq(struct TranslatorContext *ctx, const uint32_t *words, uint32_t count)
{
    uint32_t *start = ctx->tc_CodePtr;
    uint32_t pos[count + 1];
    int grown = 0;

    for (uint32_t i = 0; i < count; i++) {
        uint32_t w = LE32(words[i]);        /* the words are in memory order (I32), as the CPU reads them */
        uint32_t n = w & (GA_MAX - 1);
        pos[i] = ctx->tc_CodePtr - start;
        if ((w & ~(uint32_t)(GA_MAX - 1)) == GA_MARK && n < pending_n && !pending[n].used) {
            pending[n].used = 1;
            pending[n].fn(ctx, pending[n].a);
            grown |= (ctx->tc_CodePtr - start) - pos[i] != 1;
        } else {
            EMIT(ctx, words[i]);
        }
    }
    pos[count] = ctx->tc_CodePtr - start;
    for (uint32_t i = 0; i < pending_n && i < GA_MAX; i++) {
        if (!pending[i].used) {
            kprintf("[HOST] EMIT_S: access %u not emitted\n", i);
        }
    }
    if (grown && pending_n) {
        for (uint32_t i = 0; i < count; i++) {
            int32_t off;
            uint32_t w = LE32(words[i]);
            int bits = branch_field(w, &off);
            if (!bits) {
                continue;
            }
            int32_t t = (int32_t)i + off;
            int32_t to = t < 0 ? (int32_t)pos[0] + t : t >= (int32_t)count ? (int32_t)pos[count] + (t - (int32_t)count)
                                                                       : (int32_t)pos[t];
            start[pos[i]] = I32(branch_set(w, bits, to - (int32_t)pos[i]));
        }
    }
    pending_n = 0;
    return ctx->tc_CodePtr;
}

/* ---- the entry points: the offset as the encoder takes it ---- */

#define OFF_IMM(x) (x)
#define OFF_S9(x)  sext9(x)
#define OFF_P8(x)  ((x) * 8)
#define OFF_P4(x)  ((x) * 4)

#define GPR_OP(op, st, sz, sx, OFF, wb)                                                                   \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { gpr(ctx, st, sz, sx, (uint8_t)a[0], (uint8_t)a[1], OFF(a[2]), wb); }                                \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, int32_t offset)            \
    { const int32_t a[4] = { rn, rt, offset, 0 }; ga_##op(ctx, a); }                                      \
    uint32_t host_ga_##op(uint8_t rn, uint8_t rt, int32_t offset)                                         \
    { return ga_record(ga_##op, rn, rt, offset, 0); }
#define PAIR_OP(op, st, sz, wb)                                                                           \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { pair(ctx, st, sz, (uint8_t)a[0], (uint8_t)a[1], (uint8_t)a[2], (int16_t)a[3], wb); }                \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt1, uint8_t rt2, int32_t imm) \
    { const int32_t a[4] = { rn, rt1, rt2, imm }; ga_##op(ctx, a); }                                      \
    uint32_t host_ga_##op(uint8_t rn, uint8_t rt1, uint8_t rt2, int32_t imm)                              \
    { return ga_record(ga_##op, rn, rt1, rt2, imm); }
#define FP_OP(op, st, sz, OFF, wb)                                                                        \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { fp(ctx, st, sz, (uint8_t)a[0], (uint8_t)a[1], OFF(a[2]), wb); }                                     \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t v, uint8_t rn, int32_t offset)             \
    { const int32_t a[4] = { v, rn, offset, 0 }; ga_##op(ctx, a); }                                       \
    uint32_t host_ga_##op(uint8_t v, uint8_t rn, int32_t offset)                                          \
    { return ga_record(ga_##op, v, rn, offset, 0); }
#define LDX_OP(op, sz)                                                                                    \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { ldx(ctx, sz, (uint8_t)a[0], (uint8_t)a[1]); }                                                       \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt)                            \
    { const int32_t a[4] = { rn, rt, 0, 0 }; ga_##op(ctx, a); }                                           \
    uint32_t host_ga_##op(uint8_t rn, uint8_t rt)                                                         \
    { return ga_record(ga_##op, rn, rt, 0, 0); }
#define STX_OP(op, sz, rel)                                                                               \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { stx(ctx, sz, rel, (uint8_t)a[0], (uint8_t)a[1], (uint8_t)a[2]); }                                   \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, uint8_t rs)                \
    { const int32_t a[4] = { rn, rt, rs, 0 }; ga_##op(ctx, a); }                                          \
    uint32_t host_ga_##op(uint8_t rn, uint8_t rt, uint8_t rs)                                             \
    { return ga_record(ga_##op, rn, rt, rs, 0); }

#define REG_OP(op, sz)                                                                                    \
    static void ga_##op(struct TranslatorContext *ctx, const int32_t *a)                                  \
    { regoff(ctx, sz, (uint8_t)a[0], (uint8_t)a[1], (uint8_t)(a[2] & 0xff), (uint8_t)(a[2] >> 8)); }      \
    void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, uint8_t rm, int ext,       \
                        uint8_t lsl)                                                                      \
    { (void)ext; const int32_t a[4] = { rn, rt, rm | (lsl << 8), 0 }; ga_##op(ctx, a); }                  \
    uint32_t host_ga_##op(uint8_t rn, uint8_t rt, uint8_t rm, int ext, uint8_t lsl)                       \
    { (void)ext; return ga_record(ga_##op, rn, rt, rm | (lsl << 8), 0); }

REG_OP(ldr_regoffset, 4)
GPR_OP(ldr_offset, 0, 4, 0, OFF_IMM, WB_NONE)
GPR_OP(ldur_offset, 0, 4, 0, OFF_S9, WB_NONE)
GPR_OP(ldrh_offset, 0, 2, 0, OFF_IMM, WB_NONE)
GPR_OP(ldurh_offset, 0, 2, 0, OFF_S9, WB_NONE)
GPR_OP(ldrsh_offset, 0, 2, 1, OFF_IMM, WB_NONE)
GPR_OP(ldursh_offset, 0, 2, 1, OFF_S9, WB_NONE)
GPR_OP(ldrb_offset, 0, 1, 0, OFF_IMM, WB_NONE)
GPR_OP(ldurb_offset, 0, 1, 0, OFF_S9, WB_NONE)
GPR_OP(ldrsb_offset, 0, 1, 1, OFF_IMM, WB_NONE)
GPR_OP(ldursb_offset, 0, 1, 1, OFF_S9, WB_NONE)
GPR_OP(ldr_offset_preindex, 0, 4, 0, OFF_S9, WB_PRE)
GPR_OP(ldr_offset_postindex, 0, 4, 0, OFF_S9, WB_POST)
GPR_OP(ldrh_offset_preindex, 0, 2, 0, OFF_S9, WB_PRE)
GPR_OP(ldrh_offset_postindex, 0, 2, 0, OFF_S9, WB_POST)
GPR_OP(ldrsh_offset_preindex, 0, 2, 1, OFF_S9, WB_PRE)
GPR_OP(ldrsh_offset_postindex, 0, 2, 1, OFF_S9, WB_POST)
GPR_OP(ldrb_offset_preindex, 0, 1, 0, OFF_S9, WB_PRE)
GPR_OP(ldrb_offset_postindex, 0, 1, 0, OFF_S9, WB_POST)
GPR_OP(ldrsb_offset_preindex, 0, 1, 1, OFF_S9, WB_PRE)
GPR_OP(ldrsb_offset_postindex, 0, 1, 1, OFF_S9, WB_POST)
GPR_OP(ldr64_offset, 0, 8, 0, OFF_IMM, WB_NONE)
GPR_OP(ldur64_offset, 0, 8, 0, OFF_S9, WB_NONE)
GPR_OP(ldr64_offset_preindex, 0, 8, 0, OFF_S9, WB_PRE)
GPR_OP(ldr64_offset_postindex, 0, 8, 0, OFF_S9, WB_POST)
GPR_OP(str_offset, 1, 4, 0, OFF_IMM, WB_NONE)
GPR_OP(stur_offset, 1, 4, 0, OFF_S9, WB_NONE)
GPR_OP(strh_offset, 1, 2, 0, OFF_IMM, WB_NONE)
GPR_OP(sturh_offset, 1, 2, 0, OFF_S9, WB_NONE)
GPR_OP(strb_offset, 1, 1, 0, OFF_IMM, WB_NONE)
GPR_OP(sturb_offset, 1, 1, 0, OFF_S9, WB_NONE)
GPR_OP(str_offset_preindex, 1, 4, 0, OFF_S9, WB_PRE)
GPR_OP(str_offset_postindex, 1, 4, 0, OFF_S9, WB_POST)
GPR_OP(strh_offset_preindex, 1, 2, 0, OFF_S9, WB_PRE)
GPR_OP(strh_offset_postindex, 1, 2, 0, OFF_S9, WB_POST)
GPR_OP(strb_offset_preindex, 1, 1, 0, OFF_S9, WB_PRE)
GPR_OP(strb_offset_postindex, 1, 1, 0, OFF_S9, WB_POST)
GPR_OP(str64_offset, 1, 8, 0, OFF_IMM, WB_NONE)
GPR_OP(stur64_offset, 1, 8, 0, OFF_S9, WB_NONE)
GPR_OP(str64_offset_preindex, 1, 8, 0, OFF_S9, WB_PRE)
GPR_OP(str64_offset_postindex, 1, 8, 0, OFF_S9, WB_POST)
PAIR_OP(ldp, 0, 4, WB_NONE)
PAIR_OP(ldp_preindex, 0, 4, WB_PRE)
PAIR_OP(ldp_postindex, 0, 4, WB_POST)
PAIR_OP(stp, 1, 4, WB_NONE)
PAIR_OP(stp_preindex, 1, 4, WB_PRE)
PAIR_OP(stp_postindex, 1, 4, WB_POST)
PAIR_OP(ldp64, 0, 8, WB_NONE)
PAIR_OP(ldp64_preindex, 0, 8, WB_PRE)
PAIR_OP(ldp64_postindex, 0, 8, WB_POST)
PAIR_OP(stp64, 1, 8, WB_NONE)
PAIR_OP(stp64_preindex, 1, 8, WB_PRE)
PAIR_OP(stp64_postindex, 1, 8, WB_POST)
FP_OP(fldd, 0, 8, OFF_S9, WB_NONE)
FP_OP(fldd_pimm, 0, 8, OFF_P8, WB_NONE)
FP_OP(fldd_preindex, 0, 8, OFF_S9, WB_PRE)
FP_OP(fldd_postindex, 0, 8, OFF_S9, WB_POST)
FP_OP(flds, 0, 4, OFF_S9, WB_NONE)
FP_OP(flds_pimm, 0, 4, OFF_P4, WB_NONE)
FP_OP(flds_preindex, 0, 4, OFF_S9, WB_PRE)
FP_OP(flds_postindex, 0, 4, OFF_S9, WB_POST)
FP_OP(fstd, 1, 8, OFF_S9, WB_NONE)
FP_OP(fstd_pimm, 1, 8, OFF_P8, WB_NONE)
FP_OP(fstd_preindex, 1, 8, OFF_S9, WB_PRE)
FP_OP(fstd_postindex, 1, 8, OFF_S9, WB_POST)
FP_OP(fsts, 1, 4, OFF_S9, WB_NONE)
FP_OP(fsts_pimm, 1, 4, OFF_P4, WB_NONE)
FP_OP(fsts_preindex, 1, 4, OFF_S9, WB_PRE)
FP_OP(fsts_postindex, 1, 4, OFF_S9, WB_POST)
LDX_OP(ldxr, 4)
LDX_OP(ldxrh, 2)
LDX_OP(ldxrb, 1)
STX_OP(stxr, 4, 0)
STX_OP(stxrh, 2, 0)
STX_OP(stxrb, 1, 0)
STX_OP(stlxr, 4, 1)
STX_OP(stlxrh, 2, 1)
STX_OP(stlxrb, 1, 1)
