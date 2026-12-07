// SPDX-License-Identifier: MPL-2.0
#ifndef _EMU68_HOSTED_H
#define _EMU68_HOSTED_H

/*
    Aurora68 on macOS (docs/native/01-plan.md): how C code reads and writes the 68k's memory.

    On the Pi the 68k's addresses are the kernel's own (the low 4 GB are mapped one to one) and the kernel is
    big-endian like the 68k, so a 68k long is read with a plain pointer. A hosted build (EMU68_HOSTED) runs as
    a process: the 68k's memory starts at emu68_guest_base, and the host may be little-endian. These macros
    say which is meant; on the Pi they are the plain pointer expressions they replace, so the kernel's code
    does not change.

    GUEST_PTR(a)   the host address of 68k address a
    GUEST_RD16(a)  the 68k word at a, as a number (GUEST_RD32, GUEST_RD64, GUEST_RD128 likewise)
*/

#include <stdint.h>

#ifdef EMU68_HOSTED

extern uintptr_t emu68_guest_base;

/* The Pi runs translated code from a read-only executable alias of the JIT memory, 64 GB above it (start.c); a
   process runs it where it was written */
#define JIT_EXEC_ALIAS  0

#define GUEST_PTR(a)    ((void *)(emu68_guest_base + (uintptr_t)(uint32_t)(uintptr_t)(a)))

#if __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
/* uint128_t (support.h) is two halves, the high one first, as a big-endian host reads 16 bytes */
static inline uint128_t guest_swap128(uint128_t v)
{
    uint128_t r = { __builtin_bswap64(v.hi), __builtin_bswap64(v.lo) };
    return r;
}
#define GUEST_RD8(a)    (*(uint8_t *)GUEST_PTR(a))
#define GUEST_RD16(a)   __builtin_bswap16(*(uint16_t *)GUEST_PTR(a))
#define GUEST_RD32(a)   __builtin_bswap32(*(uint32_t *)GUEST_PTR(a))
#define GUEST_RD64(a)   __builtin_bswap64(*(uint64_t *)GUEST_PTR(a))
#define GUEST_RD128(a)  guest_swap128(*(uint128_t *)GUEST_PTR(a))
#else
#define GUEST_RD8(a)    (*(uint8_t *)GUEST_PTR(a))
#define GUEST_RD16(a)   (*(uint16_t *)GUEST_PTR(a))
#define GUEST_RD32(a)   (*(uint32_t *)GUEST_PTR(a))
#define GUEST_RD64(a)   (*(uint64_t *)GUEST_PTR(a))
#define GUEST_RD128(a)  (*(uint128_t *)GUEST_PTR(a))
#endif

/* Set by translated CINV/CPUSH of the instruction cache; the run loop then flushes the translations, as the Pi's
   invalidate_instruction_cache does (M68k_LINEF.c) */
extern uint32_t host_icache_flush;

/* A C function's address into a register, for a call from translated code. The kernel lives in the top of the
   address space, so the Pi builds one from 32 bits and fills the rest with an orr (0xffffff80xxxxxxxx); a
   process's code can be anywhere, so the hosted build loads all 64 bits. Needs A64.h and EMIT. */
#define EMIT_HostAddress(ctx, reg, addr) do {                                       \
        uint64_t _ha = (uint64_t)(uintptr_t)(addr);                                 \
        EMIT((ctx),                                                                 \
            mov64_immed_u16((reg), _ha & 0xffff, 0),                                \
            movk64_immed_u16((reg), (_ha >> 16) & 0xffff, 1),                       \
            movk64_immed_u16((reg), (_ha >> 32) & 0xffff, 2),                       \
            movk64_immed_u16((reg), (_ha >> 48) & 0xffff, 3));                      \
    } while (0)

#else /* the Pi */

#define JIT_EXEC_ALIAS  0x0000001000000000ULL
#define GUEST_PTR(a)    ((void *)(uintptr_t)(a))
#define GUEST_RD8(a)    (*(uint8_t *)(uintptr_t)(a))
#define GUEST_RD16(a)   (*(uint16_t *)(uintptr_t)(a))
#define GUEST_RD32(a)   (*(uint32_t *)(uintptr_t)(a))
#define GUEST_RD64(a)   (*(uint64_t *)(uintptr_t)(a))
#define GUEST_RD128(a)  (*(uint128_t *)(uintptr_t)(a))

#endif

#endif /* _EMU68_HOSTED_H */
