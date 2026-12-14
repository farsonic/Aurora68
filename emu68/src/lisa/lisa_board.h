/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_board.h — the Lisa 2/5 as one machine: the 68000 (Musashi), the MMU, RAM, the boot ROM, the CPU board's
 * latches, video, the two VIAs, the COPS and the floppy controller (docs/28-lisa.md, sections 3 to 7).
 *
 * Backstory (13 December 2026). The owner asked for the Lisa mode to be implemented and to boot. This is the
 * machine as plain C: the host runner (tools/lisa/lisarun.c) and, later, the Pi kernel both drive it with
 * lisaRun(), give it keys and mouse movement through the COPS, and draw its screen from lisaScreen().
 *
 * Time is the 68000's cycle count at 5.09376 MHz. Every device is brought up to the CPU's cycle before the
 * CPU touches it and at the end of each slice; slices end at the next thing a device does by itself (a VIA
 * timer, the retrace interrupt, the COPS), so interrupts arrive on the cycle they are due. Each instruction
 * starts on a 4-cycle boundary: the CPU has the RAM only in alternate slots with the video (docs/28 section 4).
 *
 * The memory map (I/O space addresses, the boot ROM maps I/O space at logical $FC0000):
 *   $0000-$BFFF expansion slots (empty: $FF)       $C000-$C7FF floppy controller RAM, odd bytes
 *   $D240-$D247 SCC (a stub for now)               $D900-$D97F parallel-port VIA, odd bytes, registers 8 apart
 *   $DD80-$DD9F keyboard VIA, odd bytes            $E000-$E01F CPU board latches (diag, SEG, SETUP, errors, VTMSK)
 *   $E800 video base latch                         $F000 parity error address       $F800 status
 */
#ifndef LISA_BOARD_H
#define LISA_BOARD_H

#include <stdint.h>

#include "lisa_cops.h"
#include "lisa_fdc.h"
#include "lisa_mmu.h"
#include "lisa_profile.h"
#include "lisa_scc.h"
#include "lisa_via.h"
#include "lisa_video.h"

#define LISA_CPU_HZ 5093760u
#define LISA_RAM_MAX (2u * 1024 * 1024)      /* the Lisa's most, and what lisaInit sets */
#define LISA_RAM_LIMIT (8u * 1024 * 1024)    /* the most lisaSetRamSize takes */

struct LisaMachine {
    uint8_t *ram;                   /* ram_size bytes, big-endian words */
    uint32_t ram_size;
    uint8_t rom[16384];             /* the boot ROM, hi and lo interleaved */
    uint8_t vsrom[256];
    uint8_t have_vsrom;
    struct LisaMmu mmu;
    struct LisaVia via_kbd;         /* $DD80: COPS, FDIR, CRDY, speaker */
    struct LisaVia via_par;         /* $D900: parallel port (ProFile) */
    struct LisaProfile profile;     /* on the parallel port; attached by the caller */
    struct LisaCops cops;
    struct LisaVideo video;
    struct LisaFdc fdc;
    uint64_t cycles;                /* machine cycles (5.09376 MHz) at the start of the current slice */
    /* The 68000's speed against the machine's (lisaSetSpeed): 16 is the Lisa's own. The devices keep machine
     * time; the CPU's cycles are turned into machine cycles from the last change of speed on. */
    uint32_t speed16;
    unsigned cpu_model;             /* 0 or 68000: the 68000; lisaSetCpu */
    int cpu_compat;                 /* lisaSetCpuCompat: LISA_COMPAT_* */
    int cpu_frames_now;             /* the CPU's compat bits now (LISA_COMPAT_LOADER drops the frames) */
    uint64_t cpu_cycles;            /* the CPU's own cycles run, at any speed */
    uint64_t speed_base_cpu;
    uint64_t speed_base_cycles;
    uint64_t synced;                /* the devices are up to this cycle */
    uint8_t fc;                     /* the 68000's function code for the access in progress */
    uint8_t irq_level;
    uint8_t executing;              /* inside m68k_execute */
    /* parity, as the CPU board's diagnostic latches test it */
    uint8_t parity_force;           /* DIAG2: writes store bad parity */
    uint8_t parity_mask;            /* HERR latch: 1 masks the hard error */
    uint8_t hard_error;
    uint32_t bad_parity_address;    /* the one address with bad parity, or ~0 */
    uint32_t parity_error_address;
    uint8_t soft_error;
    uint8_t diag1;
    struct LisaScc scc;
    uint8_t powered;
    /* debugging: called before each instruction when set */
    void (*on_instruction)(struct LisaMachine *m, uint32_t pc);
    /* a printf format with at most two unsigned values: the host or kernel formats it */
    void (*log)(struct LisaMachine *m, const char *fmt, unsigned a, unsigned b);
    uint32_t bus_errors;
    uint32_t halt_resets;       /* resets after the 68000 halted (lisa_board.c, haltReset) */
    uint32_t last_bus_error_address;
};

/* rom: 16 KiB, interleaved (even bytes from the "hi" chip); io_rom: 4 KiB or 0; vsrom: 256 bytes or 0 */
int lisaInit(struct LisaMachine *m, uint8_t *ram, const uint8_t *rom, const uint8_t *io_rom, const uint8_t *vsrom);
void lisaReset(struct LisaMachine *m);
/* run at least `cycles` CPU cycles; returns the cycles run */
uint64_t lisaRun(struct LisaMachine *m, uint64_t cycles);
/* The 68000 at speed16/16 of 5.09376 MHz, the rest of the machine as it was: 16 the Lisa's own, 32 twice it.
 * Faster than 16, instructions no longer wait for the video's memory slots. Not inside lisaRun. */
void lisaSetSpeed(struct LisaMachine *m, uint32_t speed16);
/* 14 December 2026: more memory than a Lisa had, for a Lisa OS built from source with the memory rules
 * (docs/29-lisa-source.md, section 5). megabytes is 2 (the Lisa, and the default) to 8; the caller's ram must be
 * that long. Past 2, the MMU's wide mode is there for the kernel to switch on (lisa_mmu.h): its latch at $E0E0
 * (off) and $E0E2 (on), where a read gives the memory's size in 128 KiB segments, and its split at $E0E4; and
 * the top byte of an address reaches the MMU, which no 68000's pins could carry. The boot ROM, the boot loader
 * and Apple's own Lisa OS see the first 2 MiB only. After lisaInit and before lisaReset; 0 for a size not
 * offered. */
int lisaSetRamSize(struct LisaMachine *m, unsigned megabytes);
/* 14 December 2026: the CPU, 68000 (the Lisa's own and the default), 68010, 68020 or 68030, given as that
 * number, for a test of what Lisa OS makes of a later CPU (docs/29-lisa-source.md). The 68020 and 68030 stack
 * their own bus error frame (format $B) and RTE runs the faulting instruction again; the 68030's MMU is not
 * there (the Lisa's own MMU is). Before lisaReset; 0 for a model not offered. */
int lisaSetCpu(struct LisaMachine *m, unsigned model);
/* With a 68010, 68020 or 68030, what of the 68000 it keeps (docs/28-lisa.md, sections 15 and 21): its exception
 * frames, MOVE from SR in user mode, or its frames only until the kernel takes the bus error vector (a Lisa OS
 * built for the 68020 still starts from Apple's boot loader, which needs them). No real chip of those does any
 * of it; 0 is the chip as it is, LISA_COMPAT_ALL what the stock Lisa OS needs. */
#define LISA_COMPAT_FRAMES 1        /* m68k.h's M68K_COMPAT_FRAMES */
#define LISA_COMPAT_SR 2            /* M68K_COMPAT_SR */
#define LISA_COMPAT_LOADER 4        /* the frames until a RAM address is written to the bus error vector */
#define LISA_COMPAT_ALL (LISA_COMPAT_FRAMES | LISA_COMPAT_SR)
void lisaSetCpuCompat(struct LisaMachine *m, int flags);
/* the screen as the video sees it now: 1 bit a pixel, 1 is black, 90 bytes a line; width and height out */
const uint8_t *lisaScreen(const struct LisaMachine *m, int *width, int *height);
/* the 68000's registers for diagnostics */
uint32_t lisaCpuPc(void);

#endif
