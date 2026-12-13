/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_via.h — a 6522 Versatile Interface Adapter for the Lisa board (docs/28-lisa.md, section 7).
 *
 * Backstory (13 December 2026). The Lisa has two 6522s: the keyboard VIA, which carries the COPS's
 * byte-wide bus, the floppy controller's interrupt line and the speaker, and the parallel-port VIA for the
 * ProFile. Both are clocked by the 68000's E clock (CPU/10 on the Lisa 2/5's motherboard). Written from the
 * Synertek and Rockwell 6522 data sheets; plain C, no kernel calls, tested on the host.
 *
 * Time is counted in the VIA's own ticks (E clock cycles). lisaViaAdvance() moves a VIA on by any number of
 * ticks at once, counting its timers arithmetically, and lisaViaNextEvent() says how many ticks until it
 * next raises an interrupt flag, so the board can run the 68000 up to that moment.
 */
#ifndef LISA_VIA_H
#define LISA_VIA_H

#include <stdint.h>

enum LisaViaRegister {
    LISA_VIA_ORB = 0, LISA_VIA_ORA, LISA_VIA_DDRB, LISA_VIA_DDRA, LISA_VIA_T1CL, LISA_VIA_T1CH, LISA_VIA_T1LL,
    LISA_VIA_T1LH, LISA_VIA_T2CL, LISA_VIA_T2CH, LISA_VIA_SR, LISA_VIA_ACR, LISA_VIA_PCR, LISA_VIA_IFR,
    LISA_VIA_IER, LISA_VIA_ORA_NH
};

/* interrupt flag bits */
#define LISA_VIA_IRQ_CA2 0x01
#define LISA_VIA_IRQ_CA1 0x02
#define LISA_VIA_IRQ_SR  0x04
#define LISA_VIA_IRQ_CB2 0x08
#define LISA_VIA_IRQ_CB1 0x10
#define LISA_VIA_IRQ_T2  0x20
#define LISA_VIA_IRQ_T1  0x40

struct LisaVia {
    uint8_t ora, orb, ddra, ddrb;
    uint8_t ira_latched;        /* port A as latched by CA1 (ACR bit 0) */
    uint8_t pa_in, pb_in;       /* what the outside world drives on the pins (pulled up: 1 where nothing does) */
    uint8_t acr, pcr, ifr, ier, sr;
    uint16_t t1_counter, t1_latch, t2_counter;
    uint8_t t2_latch_low;
    uint8_t t1_armed, t2_armed; /* a one-shot that has not yet fired */
    uint8_t pb7;                /* T1's PB7 output (ACR bit 7) */
    uint8_t t1_reload;          /* free-run: at $FFFF, the latch is loaded on the next tick */
    uint8_t ca1, ca2_in, cb1, cb2_in;   /* input pin levels */
    uint8_t ca2_out, cb2_out;   /* output pin levels in the output modes */
    uint8_t sr_count;           /* bits left to shift, 0 when idle */
    uint16_t sr_ticks;          /* ticks to the next shift in the T2- and E-clocked modes */
    uint8_t sr_out;             /* the CB2 bit last shifted out */
    uint64_t now;               /* ticks since power on */
    /* the board's hooks; any may be 0 */
    void *ctx;
    void (*port_a_changed)(void *ctx, uint8_t value, uint8_t ddr);
    void (*port_b_changed)(void *ctx, uint8_t value, uint8_t ddr);
    void (*ca2_changed)(void *ctx, int level);
    void (*cb2_changed)(void *ctx, int level);
    void (*port_a_read)(void *ctx);         /* before a read of port A: a chance to set pa_in */
    void (*port_b_read)(void *ctx);         /* before a read of port B */
    void (*ora_handshake)(void *ctx, int write);   /* a read or write of register 1 (handshake) */
    void (*shifted_out)(void *ctx, uint8_t byte);  /* a byte left the shift register (sound) */
};

void lisaViaReset(struct LisaVia *via);
uint8_t lisaViaRead(struct LisaVia *via, int reg);
void lisaViaWrite(struct LisaVia *via, int reg, uint8_t value);
void lisaViaAdvance(struct LisaVia *via, uint64_t ticks);
/* ticks until an interrupt flag next sets by itself (timers, shift register); UINT64_MAX if none can */
uint64_t lisaViaNextEvent(const struct LisaVia *via);
/* the IRQ output: some enabled flag is set */
static inline int lisaViaIrq(const struct LisaVia *via)
{
    return (via->ifr & via->ier & 0x7f) != 0;
}
/* input pins */
void lisaViaSetCa1(struct LisaVia *via, int level);
void lisaViaSetCa2(struct LisaVia *via, int level);
void lisaViaSetCb1(struct LisaVia *via, int level);
void lisaViaSetCb2(struct LisaVia *via, int level);
void lisaViaSetPortA(struct LisaVia *via, uint8_t value);
void lisaViaSetPortB(struct LisaVia *via, uint8_t value);
/* what port B's pins show: outputs where DDRB is 1, the outside world elsewhere, PB7 from T1 if ACR says */
uint8_t lisaViaPortBPins(const struct LisaVia *via);
uint8_t lisaViaPortAPins(const struct LisaVia *via);

#endif
