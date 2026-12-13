/* SPDX-License-Identifier: MPL-2.0 */
/*
 * a65_cpu.h - Aurora65's 6502 and 65C02: the processors of the Apple II, II+, IIe, enhanced IIe and IIc.
 *
 * Why our own: the IIgs comes from Clemens (MIT, its own 65816), but no emulator we could link into the
 * Aurora68 kernel has the 8-bit Apple IIs with a licence that allows it and a core that is a plain C
 * library (docs/DESIGN.md, "The candidates"). A 6502 is small enough to write and to test completely:
 * SingleStepTests give every opcode's bus cycles, Klaus Dormann's suite the whole instruction set.
 *
 * The model: every bus cycle is one call of read() or write(), dummy cycles included, in the order the
 * real chip makes them, so the machine's clock is simply the number of calls (the Disk II's bit timing,
 * the speaker and the video's floating bus all follow from it). The processor runs an instruction at a
 * time (a65_cpu_step); interrupts are taken between instructions.
 */
#ifndef A65_CPU_H
#define A65_CPU_H

#include <stdint.h>

enum a65_cpu_type {
    A65_6502 = 0,       /* NMOS 6502 (Apple II, II+, IIe): its undocumented opcodes too, JMP ($xxFF) wraps */
    A65_65C02 = 1,      /* WDC 65C02: everything, RMB/SMB/BBR/BBS, WAI and STP */
    A65_65C02_NCR = 2   /* the 65C02 of the enhanced IIe and the IIc (NCR, GTE, Synertek): no bit
                           instructions, no WAI/STP: those opcodes are one-byte NOPs */
};

/* flag bits of P */
#define A65_C 0x01
#define A65_Z 0x02
#define A65_I 0x04
#define A65_D 0x08
#define A65_B 0x10
#define A65_U 0x20
#define A65_V 0x40
#define A65_N 0x80

typedef struct a65_cpu {
    uint16_t pc;
    uint8_t a, x, y, s, p;
    uint8_t type;            /* enum a65_cpu_type */
    uint8_t irq;             /* the IRQ line, level: non-zero while some device holds it low */
    uint8_t nmi;             /* set by a device on the NMI line's falling edge; the processor clears it */
    uint8_t halted;          /* 1 after a JAM (NMOS) or STP (WDC): only reset ends it */
    uint8_t waiting;         /* 1 after WAI until an interrupt */
    uint8_t reset;           /* set to have the next step take the reset sequence */
    uint64_t cycles;         /* bus cycles made since power on */
    uint8_t (*read)(void *ctx, uint16_t addr);
    void (*write)(void *ctx, uint16_t addr, uint8_t value);
    void *ctx;
} a65_cpu;

void a65_cpu_init(a65_cpu *c, int type, uint8_t (*rd)(void *, uint16_t),
                  void (*wr)(void *, uint16_t, uint8_t), void *ctx);
/* one instruction, or the interrupt or reset sequence due; returns the cycles it took */
int a65_cpu_step(a65_cpu *c);

#endif
