// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS (docs/native/01-plan.md, step 1b): run one translated block from C.

    void host_run_block(struct M68KState *ctx, void *code, uint64_t vregs[16], uintptr_t guest_base);

    The Pi keeps the 68k's registers in the kernel's own registers all the time (RegisterMapping.h, global register
    variables); a process cannot, so this loads them from ctx before the block and stores them back after it:
        D0-D7  w19-w26           A0-A4  w13-w17          A5-A7  w27-w29
        PC     w11 (REG_PC)      FP0-7  d8-d15           guest base  x12 (REG_GUEST_BASE)
        v19-v26                  from vregs, two 64-bit lanes each (d[0] first), as the kernel's context
                                 registers (M68k.h: CTX_POINTER v20.d[1], SR v19.h[5], ...)
    ctx->A[7] is the active stack pointer (the caller picks USP/ISP/MSP). The offsets are those of struct M68KState,
    checked by static_assert in host_main.c. Callee-saved registers of the platform's ABI (x19-x29, d8-d15) are kept.
*/

#define OFF_D       0
#define OFF_A       32
#define OFF_PC      76
#define OFF_FP      104

#ifdef __APPLE__
#define SYM(name)   _##name         /* Mach-O: C names carry an underscore */
#else
#define SYM(name)   name
#endif

        .text
        .globl  SYM(host_run_block)
        .p2align 4
SYM(host_run_block):
        stp     x29, x30, [sp, #-176]!
        stp     x19, x20, [sp, #16]
        stp     x21, x22, [sp, #32]
        stp     x23, x24, [sp, #48]
        stp     x25, x26, [sp, #64]
        stp     x27, x28, [sp, #80]
        stp     d8, d9, [sp, #96]
        stp     d10, d11, [sp, #112]
        stp     d12, d13, [sp, #128]
        stp     d14, d15, [sp, #144]
        stp     x0, x2, [sp, #160]

        mov     x9, x1
        mov     x12, x3
        ld1     {v19.2d, v20.2d, v21.2d, v22.2d}, [x2], #64
        ld1     {v23.2d, v24.2d, v25.2d, v26.2d}, [x2]

        ldp     w19, w20, [x0, #OFF_D + 0]
        ldp     w21, w22, [x0, #OFF_D + 8]
        ldp     w23, w24, [x0, #OFF_D + 16]
        ldp     w25, w26, [x0, #OFF_D + 24]
        ldp     w13, w14, [x0, #OFF_A + 0]
        ldp     w15, w16, [x0, #OFF_A + 8]
        ldp     w17, w27, [x0, #OFF_A + 16]
        ldp     w28, w29, [x0, #OFF_A + 24]
        ldr     w11, [x0, #OFF_PC]
        ldp     d8, d9, [x0, #OFF_FP + 0]
        ldp     d10, d11, [x0, #OFF_FP + 16]
        ldp     d12, d13, [x0, #OFF_FP + 32]
        ldp     d14, d15, [x0, #OFF_FP + 48]

        blr     x9

        ldp     x0, x2, [sp, #160]
        stp     w19, w20, [x0, #OFF_D + 0]
        stp     w21, w22, [x0, #OFF_D + 8]
        stp     w23, w24, [x0, #OFF_D + 16]
        stp     w25, w26, [x0, #OFF_D + 24]
        stp     w13, w14, [x0, #OFF_A + 0]
        stp     w15, w16, [x0, #OFF_A + 8]
        stp     w17, w27, [x0, #OFF_A + 16]
        stp     w28, w29, [x0, #OFF_A + 24]
        str     w11, [x0, #OFF_PC]
        stp     d8, d9, [x0, #OFF_FP + 0]
        stp     d10, d11, [x0, #OFF_FP + 16]
        stp     d12, d13, [x0, #OFF_FP + 32]
        stp     d14, d15, [x0, #OFF_FP + 48]
        st1     {v19.2d, v20.2d, v21.2d, v22.2d}, [x2], #64
        st1     {v23.2d, v24.2d, v25.2d, v26.2d}, [x2]

        ldp     x19, x20, [sp, #16]
        ldp     x21, x22, [sp, #32]
        ldp     x23, x24, [sp, #48]
        ldp     x25, x26, [sp, #64]
        ldp     x27, x28, [sp, #80]
        ldp     d8, d9, [sp, #96]
        ldp     d10, d11, [sp, #112]
        ldp     d12, d13, [sp, #128]
        ldp     d14, d15, [sp, #144]
        ldp     x29, x30, [sp], #176
        ret
