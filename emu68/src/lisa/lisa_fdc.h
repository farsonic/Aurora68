/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_fdc.h — the Lisa 2/5's floppy disk controller: a 6504 running the I/O board's disk ROM, 1 KiB of RAM it
 * shares with the 68000, and its latches (docs/28-lisa.md, section 7).
 *
 * Backstory (13 December 2026). The 6504 runs at 2 MHz (16 MHz / 8). Its map, as the board decodes it
 * (MAME's lisafdc.cpp and LisaFPGA's IO_board.sv agree): RAM at $0000-$03FF; two LS259 addressable latches at
 * $0400-$040F and $0410-$041F, each bit set or cleared by an access at an odd or even address (A3-A1 the bit,
 * A0 the value): the drive's stepper phases, the head select, the state machine's clock enable and two PROM
 * lines, then drive selects, motors, DIS (locks the 68000 out of the RAM), the diagnostic line and FDIR (the
 * interrupt to the 68000); a read at an even address of the first latch gives the state machine's shift
 * register; the 4 KiB ROM at $1000-$1FFF. The 68000 sees the RAM at I/O $C000-$C7FF, odd bytes.
 *
 * The disk itself (the state machine: a PROM and an LS323, the Disk II's design, and the Sony drive) is the
 * next stage; without it a read of the shift register gives $FF, as with no disk.
 *
 * Later the same day: the state machine. Its PROM (342-0172-A, 256 bytes) is addressed as the Disk II's P6:
 * bit 0 and bits 5-7 the sequence, bit 1 the register's top bit, bit 2 the latch's PROM a2 (Q6), bit 3 its
 * PROM a3 (Q7, which is also the write gate), bit 4 low for one clock at a flux change from the drive; the
 * low four bits of the byte read are the register's operation (clear, hold, shift left, shift left with a one,
 * shift right with the drive's sense line in bit 7, load the 6504's last write), the high four the next
 * sequence (MAME's wozfdc.cpp, BSD-3, was read for the bit order). It runs at 4 MHz, two clocks per 6504
 * cycle, only while the latch's clock enable is set, and catches up whenever the 6504 touches the latches;
 * the 6504 core counts each bus cycle before the access, so the catch-up ends on the very cycle. The drive
 * is lisa_sony.c.
 */
#ifndef LISA_FDC_H
#define LISA_FDC_H

#include <stdint.h>

#include "lisa_6504.h"
#include "lisa_sony.h"

/* Parameter memory: 64 bytes of the controller's RAM from $C0 (the 68000 sees them at $FCC181, odd bytes),
 * kept by the Lisa's battery while the machine is off. Lisa OS keeps its device list there. */
#define LISA_PM_OFFSET 0xc0
#define LISA_PM_SIZE 64

struct LisaFdc {
    a65_cpu cpu;
    uint8_t ram[1024];
    uint8_t rom[4096];
    uint8_t have_rom;
    uint8_t latch_upper;        /* bits: ph0-ph3, /hds, state machine clock, PROM a2, PROM a3 (wrq) */
    uint8_t latch_lower;        /* bits: dr0, dr1, mt0, mt1, dis, -, diag, fdir */
    uint64_t cycles;            /* 6504 cycles run */
    uint64_t frac;              /* remainder of the 68000-to-6504 clock conversion */
    int64_t credit;             /* 6504 cycles due (negative: run ahead) */
    uint32_t cpu_hz;
    /* the state machine */
    uint8_t prom[256];
    uint8_t have_prom;
    uint8_t lss_addr;
    uint8_t lss_data;
    uint8_t lss_last_write;
    uint8_t write_line;
    uint64_t lss_clock;         /* state machine clocks made (two a 6504 cycle) */
    struct LisaSony drive;
    uint32_t sense_reads[16];   /* for tracing: sense registers read, controls strobed */
    uint32_t strobes[16];
};

#define LISA_FDC_DIS  0x10
#define LISA_FDC_DIAG 0x40
#define LISA_FDC_FDIR 0x80

void lisaFdcInit(struct LisaFdc *fdc, const uint8_t *rom4k, uint32_t cpu_hz);
/* the state machine's PROM (256 bytes); without it the disk reads as absent */
void lisaFdcSetProm(struct LisaFdc *fdc, const uint8_t *prom);
void lisaFdcReset(struct LisaFdc *fdc);
/* run the 6504 for the time `cpu_cycles` 68000 cycles take */
void lisaFdcRun(struct LisaFdc *fdc, uint64_t cpu_cycles);
static inline int lisaFdcInterrupt(const struct LisaFdc *fdc)
{
    return (fdc->latch_lower & LISA_FDC_FDIR) != 0;
}
static inline int lisaFdcDiag(const struct LisaFdc *fdc)
{
    return (fdc->latch_lower & LISA_FDC_DIAG) != 0;
}
/* the 68000's side of the shared RAM: offset in bytes from I/O $C000 */
uint8_t lisaFdcRamRead(struct LisaFdc *fdc, uint32_t offset);
void lisaFdcRamWrite(struct LisaFdc *fdc, uint32_t offset, uint8_t value);

#endif
