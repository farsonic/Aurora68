#include <stdint.h>
#include <stdarg.h>
/*
    Copyright © 2020 Michal Schulz <michal.schulz@gmx.de>
    https://github.com/michalsc

    This Source Code Form is subject to the terms of the
    Mozilla Public License, v. 2.0. If a copy of the MPL was not distributed
    with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#include "support.h"
#include "M68k.h"
#include "hosted.h"
#include "RegisterAllocator.h"

void EMIT_Exception(struct TranslatorContext *ctx, uint16_t exception, uint8_t format, ...)
{
    va_list args;
    uint8_t sr = RA_ModifyCC(ctx);
    uint32_t ea = 0;
    uint32_t fault = 0;

    va_start(args, format);

    EMIT(ctx, mov_immed_u16(1, (format << 12) | (exception & 0x0fff), 0));

    if (format == 0)
    {
#ifdef EMU68_HOSTED
        /* A process's SP must stay 16-byte aligned (the Mac's cores fault on a misaligned SP base, SIGBUS) */
        EMIT(ctx, str64_offset_preindex(31, 30, -16));
#else
        EMIT(ctx, str64_offset_preindex(31, 30, -8));
#endif
    }
    if (format == 2 || format == 3)
    {
        ea = va_arg(args, uint32_t);
        EMIT_LoadImmediate(ctx, 0, ea);
        EMIT(ctx,
            stp64_preindex(31, 0, 30, -16)
        );
    }
    else if (format == 4)
    {
        fault = va_arg(args, uint32_t);
        ea = va_arg(args, uint32_t);

#ifdef EMU68_HOSTED
        /* 32 bytes instead of 24, as above: EA at [sp], fault at [sp + 8], the return address at [sp + 16] */
        EMIT(ctx, str64_offset_preindex(31, 30, -16));
        EMIT_LoadImmediate(ctx, 0, fault);
        EMIT_LoadImmediate(ctx, 2, ea);
        EMIT(ctx, stp64_preindex(31, 2, 0, -16));
#else
        EMIT_LoadImmediate(ctx, 0, fault);
        EMIT(ctx,
            // Push Fault
            stp64_preindex(31, 0, 30, -16),
        );

        EMIT_LoadImmediate(ctx, 2, ea);
        EMIT(ctx,
            // Push EA
            str64_offset_preindex(31, 2, -8)
        );
#endif
    }

    extern void M68K_Exception();
    uint32_t val = (uintptr_t)M68K_Exception;

#ifdef EMU68_HOSTED
    (void)val;
    EMIT(ctx, mov_reg(0, sr));
    EMIT_HostAddress(ctx, 2, M68K_Exception);       /* hosted.h: the whole address, not the kernel's top half */
    EMIT(ctx, blr(2), mov_reg(sr, 0));
#else
    EMIT(ctx,
        mov_reg(0, sr),
        mov_immed_u16(2, val & 0xffff, 0),
        movk_immed_u16(2, val >> 16, 1),
        orr64_immed(2, 2, 25, 25, 1),
        blr(2),
        mov_reg(sr, 0)
    );
#endif

    if (format == 2 || format == 3)
    {
        EMIT(ctx,
            ldr64_offset(31, 30, 8),
            add64_immed(31, 31, 16)
        );
    }
    else if (format == 4)
    {
#ifdef EMU68_HOSTED
        EMIT(ctx,
            ldr64_offset(31, 30, 16),
            add64_immed(31, 31, 32)
        );
#else
        EMIT(ctx,
            ldr64_offset(31, 30, 16),
            add64_immed(31, 31, 24)
        );
#endif
    }
    else
    {
#ifdef EMU68_HOSTED
        EMIT(ctx, ldr64_offset_postindex(31, 30, 16));
#else
        EMIT(ctx, ldr64_offset_postindex(31, 30, 8));
#endif
    }

    va_end(args);
}
