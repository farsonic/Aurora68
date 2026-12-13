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

#define UPPER_CLOCK  0x20         /* set by the disk ROM only around writes: the state machine runs regardless */
#define UPPER_Q6     0x40
#define UPPER_Q7     0x80
#define UPPER_HDS    0x10         /* /HDS: the drive's SEL is its inverse */

static int driveEnabled(const struct LisaFdc *fdc)
{
    return (fdc->latch_lower & 0x03) != 0;
}

/* run the state machine up to clock `until` */
static void lssSync(struct LisaFdc *fdc, uint64_t until)
{
    struct LisaSony *d = &fdc->drive;
    uint64_t t = fdc->lss_clock;
    uint8_t addr;
    int enabled;
    int writing;

    if (t >= until) {
        return;
    }
    if (!fdc->have_prom) {
        fdc->lss_clock = until;
        return;
    }
    enabled = driveEnabled(fdc);
    writing = (fdc->latch_upper & UPPER_Q7) != 0;
    addr = (uint8_t)((fdc->lss_addr & ~0x0c) | ((fdc->latch_upper & UPPER_Q6) ? 0x04 : 0) | (writing ? 0x08 : 0));
    for (; t < until; t++) {
        uint8_t op;
        int start = (t % LISA_SONY_CELL) == 0;

        addr |= 0x10;
        if (start && !writing && enabled && lisaSonyBit(d, t / LISA_SONY_CELL)) {
            addr &= (uint8_t)~0x10;
        }
        op = fdc->prom[addr];
        if (writing && enabled) {
            if (start) {
                lisaSonyWriteBit(d, t / LISA_SONY_CELL, 0);
            }
            if (fdc->write_line != ((addr >> 7) & 1)) {
                fdc->write_line ^= 1;
                lisaSonyWriteBit(d, t / LISA_SONY_CELL, 1);
            }
        }
        addr = (uint8_t)((addr & 0x1e) | (op & 0xc0) | ((op & 0x20) >> 5) | ((op & 0x10) << 1));
        switch (op & 0x0f) {
        case 0x8:
        case 0xc:
            break;
        case 0x9:
            fdc->lss_data = (uint8_t)(fdc->lss_data << 1);
            break;
        case 0xa:
        case 0xe:
            fdc->lss_data = (uint8_t)((fdc->lss_data >> 1) | ((enabled ? lisaSonySense(d, t) : 1) ? 0x80 : 0));
            break;
        case 0xb:
        case 0xf:
            fdc->lss_data = fdc->lss_last_write;
            break;
        case 0xd:
            fdc->lss_data = (uint8_t)((fdc->lss_data << 1) | 1);
            break;
        default:
            fdc->lss_data = 0;
            break;
        }
        if (fdc->lss_data & 0x80) {
            addr |= 0x02;
        } else {
            addr &= (uint8_t)~0x02;
        }
    }
    fdc->lss_addr = addr;
    fdc->lss_clock = until;
}

/* a 6504 access to the latches: the state machine catches up, the latch bit changes, the drive sees its lines */
static void latchAccess(struct LisaFdc *fdc, uint16_t addr)
{
    uint8_t before = fdc->latch_upper;
    uint64_t now = fdc->cpu.cycles * 2;

    lssSync(fdc, now);
    latch(fdc, addr);
    if ((fdc->latch_upper ^ before) & 0x1f) {
        uint8_t lines = fdc->latch_upper & 0x0f;
        int sel = (fdc->latch_upper & UPPER_HDS) == 0;

        if (!(before & 0x08) && (lines & 0x08)) {
            fdc->strobes[(lines & 7) | (sel << 3)]++;
        }
    }
    if ((fdc->latch_upper ^ before) & 0x1f || addr & 0x10) {
        /* the drive acts on a strobe only while it is selected */
        lisaSonyLines(&fdc->drive, driveEnabled(fdc) ? fdc->latch_upper & 0x0f : fdc->latch_upper & 0x07,
                      (fdc->latch_upper & UPPER_HDS) == 0, now);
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
        latchAccess(fdc, addr);
        if (!(addr & 0x10) && !(addr & 1)) {
            if (!fdc->have_prom) {
                return 0xff;            /* no state machine: as with no disk */
            }
            if ((fdc->latch_upper & (UPPER_Q6 | UPPER_Q7)) == UPPER_Q6) {
                fdc->sense_reads[(fdc->latch_upper & 7) | ((fdc->latch_upper & UPPER_HDS) ? 0 : 8)]++;
            }
            lssSync(fdc, fdc->cpu.cycles * 2 + 1);
            return fdc->lss_data;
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
        latchAccess(fdc, addr);
        fdc->lss_last_write = value;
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
    lisaSonyInit(&fdc->drive);
    lisa6504Init(&fdc->cpu, A65_6502, fdcRead, fdcWrite, fdc);
}

void lisaFdcSetProm(struct LisaFdc *fdc, const uint8_t *prom)
{
    if (prom) {
        memcpy(fdc->prom, prom, sizeof(fdc->prom));
        fdc->have_prom = 1;
    }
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
    lssSync(fdc, fdc->cpu.cycles * 2);
}

uint8_t lisaFdcRamRead(struct LisaFdc *fdc, uint32_t offset)
{
    return fdc->ram[(offset >> 1) & 0x3ff];
}

void lisaFdcRamWrite(struct LisaFdc *fdc, uint32_t offset, uint8_t value)
{
    fdc->ram[(offset >> 1) & 0x3ff] = value;
}
