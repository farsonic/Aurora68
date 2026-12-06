// SPDX-License-Identifier: MPL-2.0
#ifndef _EMU68_HOSTED_EMIT_H
#define _EMU68_HOSTED_EMIT_H

/*
    Aurora68 on macOS (docs/native/01-plan.md, step 1b): how translated code reaches the 68k's memory.

    On the Pi a 68k address register is a host pointer (the low 4 GB are mapped one to one) and the kernel is
    big-endian like the 68k, so the translator emits `ldr w1, [x13, #4]` for move.l 4(a0),d1. A process has the
    68k's memory at a base (x12, REG_GUEST_BASE) and may be little-endian, so each access to 68k memory becomes
    a short sequence there: the address in 32 bits (it wraps as the 68k's does), the base added, the byte swaps.

    The translator marks every access to 68k memory, in one of two ways:

        EMIT_G(ctx, ldr_offset, rn, rt, 4);                 one access on its own
        EMIT_S(ctx, add_reg(...), GA(ldr_offset, rn, rt, 0), rev(...));
                                                            accesses inside a list of instructions

    On the Pi these are exactly EMIT(ctx, ldr_offset(rn, rt, 4)) and EMIT(ctx, add_reg(...), ldr_offset(rn, rt, 0),
    rev(...)), the same tokens, so the kernel does not change. Hosted, GA() records the access and stands in the
    list as a marker word; EMIT_S emits the list and replaces each marker by the access's sequence. A list holding
    a GA() must not contain a branch over the access with a fixed offset (the sequence is longer than one word).
    Accesses to host memory (the stack, the context, the translator's tables) stay EMIT.
*/

#ifdef EMU68_HOSTED

#include <stdint.h>

struct TranslatorContext;

/* The accesses, by kind:
     GPR(op)   op(rn, rt, offset)        one register (loads and stores of 1, 2, 4 and 8 bytes)
     PAIR(op)  op(rn, rt1, rt2, imm)     two registers
     FP(op)    op(v, rn, offset)         a d or s register
     LDX(op)   op(rn, rt)                exclusive load
     STX(op)   op(rn, rt, rs)            exclusive store, rs the status
     REG(op)   op(rn, rt, rm, ext, lsl)  register offset: the 68k address rn + rm (scaled), in 32 bits */
#define HOST_ACCESS_OPS(GPR, PAIR, FP, LDX, STX, REG)                                                       \
    GPR(ldr_offset) GPR(ldur_offset) GPR(ldrh_offset) GPR(ldurh_offset) GPR(ldrsh_offset) GPR(ldursh_offset) \
    GPR(ldrb_offset) GPR(ldurb_offset) GPR(ldrsb_offset) GPR(ldursb_offset)                                 \
    GPR(ldr_offset_preindex) GPR(ldr_offset_postindex) GPR(ldrh_offset_preindex) GPR(ldrh_offset_postindex) \
    GPR(ldrsh_offset_preindex) GPR(ldrsh_offset_postindex) GPR(ldrb_offset_preindex)                         \
    GPR(ldrb_offset_postindex) GPR(ldrsb_offset_preindex) GPR(ldrsb_offset_postindex)                        \
    GPR(ldr64_offset) GPR(ldur64_offset) GPR(ldr64_offset_preindex) GPR(ldr64_offset_postindex)             \
    GPR(str_offset) GPR(stur_offset) GPR(strh_offset) GPR(sturh_offset) GPR(strb_offset) GPR(sturb_offset)  \
    GPR(str_offset_preindex) GPR(str_offset_postindex) GPR(strh_offset_preindex) GPR(strh_offset_postindex) \
    GPR(strb_offset_preindex) GPR(strb_offset_postindex)                                                     \
    GPR(str64_offset) GPR(stur64_offset) GPR(str64_offset_preindex) GPR(str64_offset_postindex)             \
    PAIR(ldp) PAIR(ldp_preindex) PAIR(ldp_postindex) PAIR(stp) PAIR(stp_preindex) PAIR(stp_postindex)       \
    PAIR(ldp64) PAIR(ldp64_preindex) PAIR(ldp64_postindex) PAIR(stp64) PAIR(stp64_preindex)                  \
    PAIR(stp64_postindex)                                                                                    \
    FP(fldd) FP(fldd_pimm) FP(fldd_preindex) FP(fldd_postindex) FP(flds) FP(flds_pimm) FP(flds_preindex)    \
    FP(flds_postindex) FP(fstd) FP(fstd_pimm) FP(fstd_preindex) FP(fstd_postindex) FP(fsts) FP(fsts_pimm)   \
    FP(fsts_preindex) FP(fsts_postindex)                                                                     \
    LDX(ldxr) LDX(ldxrh) LDX(ldxrb)                                                                          \
    STX(stxr) STX(stxrh) STX(stxrb) STX(stlxr) STX(stlxrh) STX(stlxrb)                                     \
    REG(ldr_regoffset)

#define HOST_DECL_GPR(op)  void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, int32_t offset); \
                           uint32_t host_ga_##op(uint8_t rn, uint8_t rt, int32_t offset);
#define HOST_DECL_PAIR(op) void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt1, uint8_t rt2, \
                                               int32_t imm);                                                       \
                           uint32_t host_ga_##op(uint8_t rn, uint8_t rt1, uint8_t rt2, int32_t imm);
#define HOST_DECL_FP(op)   void host_emit_##op(struct TranslatorContext *ctx, uint8_t v, uint8_t rn, int32_t offset); \
                           uint32_t host_ga_##op(uint8_t v, uint8_t rn, int32_t offset);
#define HOST_DECL_LDX(op)  void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt); \
                           uint32_t host_ga_##op(uint8_t rn, uint8_t rt);
#define HOST_DECL_STX(op)  void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, uint8_t rs); \
                           uint32_t host_ga_##op(uint8_t rn, uint8_t rt, uint8_t rs);
#define HOST_DECL_REG(op)  void host_emit_##op(struct TranslatorContext *ctx, uint8_t rn, uint8_t rt, uint8_t rm, int ext, \
                                               uint8_t lsl);                                                       \
                           uint32_t host_ga_##op(uint8_t rn, uint8_t rt, uint8_t rm, int ext, uint8_t lsl);
HOST_ACCESS_OPS(HOST_DECL_GPR, HOST_DECL_PAIR, HOST_DECL_FP, HOST_DECL_LDX, HOST_DECL_STX, HOST_DECL_REG)

uint32_t *host_emit_seq(struct TranslatorContext *ctx, const uint32_t *words, uint32_t count);

#define EMIT_G(ctx, op, ...) host_emit_##op((ctx), __VA_ARGS__)
#define GA(op, ...) host_ga_##op(__VA_ARGS__)
#define EMIT_S(ctx, ...) host_emit_seq((ctx), (const uint32_t[]){__VA_ARGS__}, \
                                       sizeof((const uint32_t[]){__VA_ARGS__}) / sizeof(uint32_t))

/* how many accesses could not get a scratch register (the translator's registers were all in use) */
extern uint32_t host_emit_starved;
/* swap bytes on access: 1 on a little-endian host; host.swap=0 turns it off, so a little-endian build translates
   exactly as the big-endian one (the comparison in compare.sh) */
extern uint32_t host_emit_swap;

/* After a write to CACR or JITCTRL the Pi clears x12, the JIT loop's last entry, so the loop looks the next block up
   again. Hosted, x12 is the guest base, and the run loop enters one block at a time: a nop of the same length. */
#define JIT_LOOP_BREAK() nop()

#else /* the Pi */

#define EMIT_G(ctx, op, ...) EMIT(ctx, op(__VA_ARGS__))
#define GA(op, ...) op(__VA_ARGS__)
#define EMIT_S(ctx, ...) EMIT(ctx, __VA_ARGS__)
#define JIT_LOOP_BREAK() mov_reg(12, XZR)

#endif

#endif /* _EMU68_HOSTED_EMIT_H */
