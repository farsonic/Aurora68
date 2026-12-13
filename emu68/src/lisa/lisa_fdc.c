/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_fdc.c — the floppy controller's 6504, RAM and latches (lisa_fdc.h says what and why).
 */
#include "lisa_fdc.h"

#include <string.h>

#define FDC_HZ 2000000u

static void latch(struct LisaFdc *fdc, uint16_t addr)
{
    int bit = (addr >> 1) & 7;
    int value = addr & 1;
    uint8_t *l = (addr & 0x10) ? &fdc->latch_lower : &fdc->latch_upper;

    if (value) {
        *l = (uint8_t)(*l | (1u << bit));
    } else {
        *l = (uint8_t)(*l & ~(1u << bit));
    }
}

static uint8_t fdcRead(void *ctx, uint16_t addr)
{
    struct LisaFdc *fdc = ctx;

    addr &= 0x1fff;
    if (addr & 0x1000) {
        return fdc->rom[addr & 0x0fff];
    }
    if (addr < 0x0400) {
        return fdc->ram[addr];
    }
    if ((addr & 0x0c00) == 0x0400 && (addr & 0x0020) == 0) {
        latch(fdc, addr);
        if (!(addr & 0x10) && !(addr & 1)) {
            return 0xff;                /* the state machine's shift register: no disk yet */
        }
    }
    return 0xff;
}

static void fdcWrite(void *ctx, uint16_t addr, uint8_t value)
{
    struct LisaFdc *fdc = ctx;

    addr &= 0x1fff;
    if (addr & 0x1000) {
        return;
    }
    if (addr < 0x0400) {
        fdc->ram[addr] = value;
        return;
    }
    if ((addr & 0x0c00) == 0x0400 && (addr & 0x0020) == 0) {
        latch(fdc, addr);
    }
}

void lisaFdcInit(struct LisaFdc *fdc, const uint8_t *rom4k, uint32_t cpu_hz)
{
    memset(fdc, 0, sizeof(*fdc));
    fdc->cpu_hz = cpu_hz;
    if (rom4k) {
        memcpy(fdc->rom, rom4k, sizeof(fdc->rom));
        fdc->have_rom = 1;
    } else {
        memset(fdc->rom, 0xff, sizeof(fdc->rom));
    }
    lisa6504Init(&fdc->cpu, A65_6502, fdcRead, fdcWrite, fdc);
}

void lisaFdcReset(struct LisaFdc *fdc)
{
    fdc->latch_upper = 0;
    fdc->latch_lower = 0;
    fdc->cpu.reset = 1;
}

void lisaFdcRun(struct LisaFdc *fdc, uint64_t cpu_cycles)
{
    uint64_t scaled;

    if (!fdc->have_rom) {
        return;
    }
    scaled = cpu_cycles * FDC_HZ + fdc->frac;
    fdc->credit += (int64_t)(scaled / fdc->cpu_hz);
    fdc->frac = scaled % fdc->cpu_hz;
    while (fdc->credit > 0) {
        int n = lisa6504Step(&fdc->cpu);

        if (n <= 0) {
            n = 1;
        }
        fdc->cycles += (uint64_t)n;
        fdc->credit -= n;
    }
}

uint8_t lisaFdcRamRead(struct LisaFdc *fdc, uint32_t offset)
{
    return fdc->ram[(offset >> 1) & 0x3ff];
}

void lisaFdcRamWrite(struct LisaFdc *fdc, uint32_t offset, uint8_t value)
{
    fdc->ram[(offset >> 1) & 0x3ff] = value;
}
