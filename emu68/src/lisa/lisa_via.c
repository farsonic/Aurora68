/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_via.c — the 6522 VIA (lisa_via.h says what and why).
 *
 * Backstory (13 December 2026): written for the Lisa mode from the 6522 data sheets. The timer details
 * followed: T1 counts N, N-1 ... 0, $FFFF and sets its flag as it reaches $FFFF (N + 1.5 cycles after the
 * load, taken here as N + 1 whole ticks); in free-run mode the latch is reloaded on the next tick, so the
 * period is N + 2. T2 is one-shot only and keeps counting after it fires. Reading or writing port A through
 * register 1 clears the CA1 flag and, unless CA2 is an independent input, the CA2 flag, and drives CA2 in
 * the handshake and pulse output modes; register 15 does none of that.
 */
#include "lisa_via.h"

#include <string.h>

static void notifyA(struct LisaVia *via)
{
    if (via->port_a_changed) {
        via->port_a_changed(via->ctx, via->ora, via->ddra);
    }
}

static void notifyB(struct LisaVia *via)
{
    if (via->port_b_changed) {
        via->port_b_changed(via->ctx, lisaViaPortBPins(via), via->ddrb);
    }
}

static void setCa2Out(struct LisaVia *via, int level)
{
    level = level ? 1 : 0;
    if (via->ca2_out != level) {
        via->ca2_out = (uint8_t)level;
        if (via->ca2_changed) {
            via->ca2_changed(via->ctx, level);
        }
    }
}

static void setCb2Out(struct LisaVia *via, int level)
{
    level = level ? 1 : 0;
    if (via->cb2_out != level) {
        via->cb2_out = (uint8_t)level;
        if (via->cb2_changed) {
            via->cb2_changed(via->ctx, level);
        }
    }
}

void lisaViaReset(struct LisaVia *via)
{
    void *ctx = via->ctx;
    void (*a)(void *, uint8_t, uint8_t) = via->port_a_changed;
    void (*b)(void *, uint8_t, uint8_t) = via->port_b_changed;
    void (*c2)(void *, int) = via->ca2_changed;
    void (*d2)(void *, int) = via->cb2_changed;
    void (*ra)(void *) = via->port_a_read;
    void (*rb)(void *) = via->port_b_read;
    void (*hs)(void *, int) = via->ora_handshake;
    void (*so)(void *, uint8_t) = via->shifted_out;
    uint64_t now = via->now;

    memset(via, 0, sizeof(*via));
    via->ctx = ctx;
    via->port_a_changed = a;
    via->port_b_changed = b;
    via->ca2_changed = c2;
    via->cb2_changed = d2;
    via->port_a_read = ra;
    via->port_b_read = rb;
    via->ora_handshake = hs;
    via->shifted_out = so;
    via->now = now;
    via->pa_in = 0xff;
    via->pb_in = 0xff;
    via->ca1 = 1;
    via->cb1 = 1;
    via->ca2_in = 1;
    via->cb2_in = 1;
    via->ca2_out = 1;
    via->cb2_out = 1;
    via->t1_counter = 0xffff;
    via->t1_latch = 0xffff;
    via->t2_counter = 0xffff;
}

uint8_t lisaViaPortAPins(const struct LisaVia *via)
{
    return (uint8_t)((via->ora & via->ddra) | (via->pa_in & ~via->ddra));
}

uint8_t lisaViaPortBPins(const struct LisaVia *via)
{
    uint8_t v = (uint8_t)((via->orb & via->ddrb) | (via->pb_in & ~via->ddrb));

    if (via->acr & 0x80) {
        v = (uint8_t)((v & 0x7f) | (via->pb7 ? 0x80 : 0));
    }
    return v;
}

static int ca2Independent(const struct LisaVia *via)
{
    int mode = (via->pcr >> 1) & 7;

    return mode == 1 || mode == 3;
}

static int cb2Independent(const struct LisaVia *via)
{
    int mode = (via->pcr >> 5) & 7;

    return mode == 1 || mode == 3;
}

static void portAHandshake(struct LisaVia *via, int write)
{
    int mode = (via->pcr >> 1) & 7;

    via->ifr &= (uint8_t)~LISA_VIA_IRQ_CA1;
    if (!ca2Independent(via)) {
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_CA2;
    }
    if (mode == 4) {
        setCa2Out(via, 0);              /* handshake: low until the next CA1 edge */
    } else if (mode == 5) {
        setCa2Out(via, 0);              /* pulse: low for one cycle */
        setCa2Out(via, 1);
    }
    if (via->ora_handshake) {
        via->ora_handshake(via->ctx, write);
    }
}

static void portBHandshake(struct LisaVia *via, int write)
{
    int mode = (via->pcr >> 5) & 7;

    via->ifr &= (uint8_t)~LISA_VIA_IRQ_CB1;
    if (!cb2Independent(via)) {
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_CB2;
    }
    if (write && mode == 4) {
        setCb2Out(via, 0);
    } else if (write && mode == 5) {
        setCb2Out(via, 0);
        setCb2Out(via, 1);
    }
}

static int srMode(const struct LisaVia *via)
{
    return (via->acr >> 2) & 7;
}

static void srStart(struct LisaVia *via)
{
    int mode = srMode(via);

    via->ifr &= (uint8_t)~LISA_VIA_IRQ_SR;
    if (mode == 0 || mode == 3 || mode == 7) {
        via->sr_count = (mode == 0) ? 0 : 8;    /* the CB1-clocked modes shift on external edges */
        return;
    }
    via->sr_count = 8;
    via->sr_ticks = (mode == 2 || mode == 6) ? 2 : (uint16_t)((via->t2_latch_low) + 2);
}

uint8_t lisaViaRead(struct LisaVia *via, int reg)
{
    uint8_t v;

    switch (reg & 15) {
    case LISA_VIA_ORB:
        if (via->port_b_read) {
            via->port_b_read(via->ctx);
        }
        v = lisaViaPortBPins(via);
        if (via->acr & 0x02) {
            /* input latching on port B is not used on the Lisa; the pins stand in */
        }
        portBHandshake(via, 0);
        return v;
    case LISA_VIA_ORA:
    case LISA_VIA_ORA_NH:
        if (via->port_a_read) {
            via->port_a_read(via->ctx);
        }
        if ((via->acr & 0x01) && (via->ifr & LISA_VIA_IRQ_CA1)) {
            v = (uint8_t)((via->ira_latched & ~via->ddra) | (via->ora & via->ddra));
        } else {
            v = lisaViaPortAPins(via);
        }
        if ((reg & 15) == LISA_VIA_ORA) {
            portAHandshake(via, 0);
        }
        return v;
    case LISA_VIA_DDRB:
        return via->ddrb;
    case LISA_VIA_DDRA:
        return via->ddra;
    case LISA_VIA_T1CL:
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_T1;
        return (uint8_t)via->t1_counter;
    case LISA_VIA_T1CH:
        return (uint8_t)(via->t1_counter >> 8);
    case LISA_VIA_T1LL:
        return (uint8_t)via->t1_latch;
    case LISA_VIA_T1LH:
        return (uint8_t)(via->t1_latch >> 8);
    case LISA_VIA_T2CL:
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_T2;
        return (uint8_t)via->t2_counter;
    case LISA_VIA_T2CH:
        return (uint8_t)(via->t2_counter >> 8);
    case LISA_VIA_SR:
        v = via->sr;
        srStart(via);
        return v;
    case LISA_VIA_ACR:
        return via->acr;
    case LISA_VIA_PCR:
        return via->pcr;
    case LISA_VIA_IFR:
        return (uint8_t)(via->ifr | (lisaViaIrq(via) ? 0x80 : 0));
    case LISA_VIA_IER:
        return (uint8_t)(via->ier | 0x80);
    }
    return 0xff;
}

void lisaViaWrite(struct LisaVia *via, int reg, uint8_t value)
{
    int mode;

    switch (reg & 15) {
    case LISA_VIA_ORB:
        via->orb = value;
        portBHandshake(via, 1);
        notifyB(via);
        break;
    case LISA_VIA_ORA:
        via->ora = value;
        portAHandshake(via, 1);
        notifyA(via);
        break;
    case LISA_VIA_ORA_NH:
        via->ora = value;
        notifyA(via);
        break;
    case LISA_VIA_DDRB:
        via->ddrb = value;
        notifyB(via);
        break;
    case LISA_VIA_DDRA:
        via->ddra = value;
        notifyA(via);
        break;
    case LISA_VIA_T1CL:
    case LISA_VIA_T1LL:
        via->t1_latch = (uint16_t)((via->t1_latch & 0xff00) | value);
        break;
    case LISA_VIA_T1CH:
        via->t1_latch = (uint16_t)((via->t1_latch & 0x00ff) | (value << 8));
        via->t1_counter = via->t1_latch;
        via->t1_reload = 0;
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_T1;
        via->t1_armed = 1;
        if (via->acr & 0x80) {
            via->pb7 = 0;
            notifyB(via);
        }
        break;
    case LISA_VIA_T1LH:
        via->t1_latch = (uint16_t)((via->t1_latch & 0x00ff) | (value << 8));
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_T1;
        break;
    case LISA_VIA_T2CL:
        via->t2_latch_low = value;
        break;
    case LISA_VIA_T2CH:
        via->t2_counter = (uint16_t)((value << 8) | via->t2_latch_low);
        via->ifr &= (uint8_t)~LISA_VIA_IRQ_T2;
        via->t2_armed = 1;
        break;
    case LISA_VIA_SR:
        via->sr = value;
        srStart(via);
        break;
    case LISA_VIA_ACR:
        via->acr = value;
        if (srMode(via) == 0) {
            via->sr_count = 0;
        }
        notifyB(via);
        break;
    case LISA_VIA_PCR:
        via->pcr = value;
        mode = (value >> 1) & 7;
        if (mode == 6) {
            setCa2Out(via, 0);
        } else if (mode == 7 || mode == 4 || mode == 5) {
            setCa2Out(via, 1);
        }
        mode = (value >> 5) & 7;
        if (mode == 6) {
            setCb2Out(via, 0);
        } else if (mode == 7 || mode == 4 || mode == 5) {
            setCb2Out(via, 1);
        }
        break;
    case LISA_VIA_IFR:
        via->ifr &= (uint8_t)~(value & 0x7f);
        break;
    case LISA_VIA_IER:
        if (value & 0x80) {
            via->ier |= (uint8_t)(value & 0x7f);
        } else {
            via->ier &= (uint8_t)~(value & 0x7f);
        }
        break;
    }
}

/* ---------------- time ---------------- */

static void advanceT1(struct LisaVia *via, uint64_t ticks)
{
    while (ticks) {
        uint64_t to_underflow;

        if (via->t1_reload) {
            via->t1_reload = 0;
            via->t1_counter = via->t1_latch;
            ticks--;
            continue;
        }
        to_underflow = (uint64_t)via->t1_counter + 1;

        if (ticks < to_underflow) {
            via->t1_counter = (uint16_t)(via->t1_counter - ticks);
            return;
        }
        ticks -= to_underflow;
        /* the counter has just gone from 0 to $FFFF */
        if (via->acr & 0x40) {
            via->ifr |= LISA_VIA_IRQ_T1;
            if (via->acr & 0x80) {
                via->pb7 ^= 1;
            }
            via->t1_counter = 0xffff;   /* one tick at $FFFF, then the latch */
            via->t1_reload = 1;
        } else {
            if (via->t1_armed) {
                via->ifr |= LISA_VIA_IRQ_T1;
                via->t1_armed = 0;
                if (via->acr & 0x80) {
                    via->pb7 = 1;
                }
            }
            via->t1_counter = 0xffff;
            if (!via->t1_armed) {
                /* nothing more can happen: just count down */
                via->t1_counter = (uint16_t)(0xffff - (ticks & 0xffff));
                return;
            }
        }
    }
}

static void advanceT2(struct LisaVia *via, uint64_t ticks)
{
    uint64_t to_underflow;

    if (via->acr & 0x20) {
        return;                         /* counting PB6 pulses, not ticks */
    }
    to_underflow = (uint64_t)via->t2_counter + 1;
    if (ticks < to_underflow) {
        via->t2_counter = (uint16_t)(via->t2_counter - ticks);
        return;
    }
    if (via->t2_armed) {
        via->ifr |= LISA_VIA_IRQ_T2;
        via->t2_armed = 0;
    }
    via->t2_counter = (uint16_t)(0xffff - ((ticks - to_underflow) & 0xffff));
}

static void shiftOneBit(struct LisaVia *via)
{
    int mode = srMode(via);

    if (mode >= 4) {
        uint8_t bit = (uint8_t)(via->sr >> 7);

        via->sr = (uint8_t)((via->sr << 1) | bit);     /* shifting out rotates on the 6522 */
        via->sr_out = bit;
        setCb2Out(via, bit);
    } else {
        via->sr = (uint8_t)((via->sr << 1) | (via->cb2_in & 1));
    }
}

static void advanceSr(struct LisaVia *via, uint64_t ticks)
{
    int mode = srMode(via);

    if (via->sr_count == 0 || mode == 0 || mode == 3 || mode == 7) {
        return;
    }
    while (ticks) {
        uint64_t period = (mode == 2 || mode == 6) ? 2 : (uint64_t)via->t2_latch_low + 2;

        if (ticks < via->sr_ticks) {
            via->sr_ticks = (uint16_t)(via->sr_ticks - ticks);
            return;
        }
        ticks -= via->sr_ticks;
        via->sr_ticks = (uint16_t)period;
        shiftOneBit(via);
        if (--via->sr_count == 0) {
            if (via->shifted_out && mode >= 4) {
                via->shifted_out(via->ctx, via->sr);
            }
            if (mode == 4) {
                via->sr_count = 8;      /* free-running: on for ever, no flag */
            } else {
                via->ifr |= LISA_VIA_IRQ_SR;
                return;
            }
        }
    }
}

void lisaViaAdvance(struct LisaVia *via, uint64_t ticks)
{
    if (ticks == 0) {
        return;
    }
    advanceSr(via, ticks);
    advanceT1(via, ticks);
    advanceT2(via, ticks);
    via->now += ticks;
}

uint64_t lisaViaNextEvent(const struct LisaVia *via)
{
    uint64_t next = UINT64_MAX;
    int mode = srMode(via);

    if ((via->ier & LISA_VIA_IRQ_T1) && ((via->acr & 0x40) || via->t1_armed)) {
        uint64_t t = via->t1_reload ? (uint64_t)via->t1_latch + 2 : (uint64_t)via->t1_counter + 1;

        if (t < next) {
            next = t;
        }
    }
    if ((via->ier & LISA_VIA_IRQ_T2) && via->t2_armed && !(via->acr & 0x20)) {
        uint64_t t = (uint64_t)via->t2_counter + 1;

        if (t < next) {
            next = t;
        }
    }
    if ((via->ier & LISA_VIA_IRQ_SR) && via->sr_count && mode != 0 && mode != 3 && mode != 4 && mode != 7) {
        uint64_t period = (mode == 2 || mode == 6) ? 2 : (uint64_t)via->t2_latch_low + 2;
        uint64_t t = via->sr_ticks + (uint64_t)(via->sr_count - 1) * period;

        if (t < next) {
            next = t;
        }
    }
    return next;
}

/* ---------------- input pins ---------------- */

void lisaViaSetCa1(struct LisaVia *via, int level)
{
    int active_high = via->pcr & 0x01;

    level = level ? 1 : 0;
    if (level == via->ca1) {
        return;
    }
    via->ca1 = (uint8_t)level;
    if (level == active_high) {
        if (via->port_a_read) {
            via->port_a_read(via->ctx);
        }
        via->ira_latched = lisaViaPortAPins(via);
        via->ifr |= LISA_VIA_IRQ_CA1;
        if (((via->pcr >> 1) & 7) == 4) {
            setCa2Out(via, 1);          /* handshake: data taken */
        }
    }
}

void lisaViaSetCa2(struct LisaVia *via, int level)
{
    int mode = (via->pcr >> 1) & 7;

    level = level ? 1 : 0;
    if (level == via->ca2_in) {
        return;
    }
    via->ca2_in = (uint8_t)level;
    if (mode < 4 && level == ((mode >> 1) & 1)) {
        via->ifr |= LISA_VIA_IRQ_CA2;
    }
}

void lisaViaSetCb1(struct LisaVia *via, int level)
{
    int active_high = (via->pcr >> 4) & 1;
    int mode = srMode(via);

    level = level ? 1 : 0;
    if (level == via->cb1) {
        return;
    }
    via->cb1 = (uint8_t)level;
    if (level == active_high) {
        via->ifr |= LISA_VIA_IRQ_CB1;
        if (((via->pcr >> 5) & 7) == 4) {
            setCb2Out(via, 1);
        }
    }
    if ((mode == 3 || mode == 7) && via->sr_count && level == 1) {
        shiftOneBit(via);
        if (--via->sr_count == 0) {
            via->ifr |= LISA_VIA_IRQ_SR;
        }
    }
}

void lisaViaSetCb2(struct LisaVia *via, int level)
{
    int mode = (via->pcr >> 5) & 7;

    level = level ? 1 : 0;
    if (level == via->cb2_in) {
        return;
    }
    via->cb2_in = (uint8_t)level;
    if (mode < 4 && level == ((mode >> 1) & 1)) {
        via->ifr |= LISA_VIA_IRQ_CB2;
    }
}

void lisaViaSetPortA(struct LisaVia *via, uint8_t value)
{
    via->pa_in = value;
}

void lisaViaSetPortB(struct LisaVia *via, uint8_t value)
{
    uint8_t old = via->pb_in;

    via->pb_in = value;
    /* T2 counts falling edges on PB6 in pulse-counting mode */
    if ((via->acr & 0x20) && (old & 0x40) && !(value & 0x40) && !(via->ddrb & 0x40)) {
        if (via->t2_counter == 0) {
            if (via->t2_armed) {
                via->ifr |= LISA_VIA_IRQ_T2;
                via->t2_armed = 0;
            }
        }
        via->t2_counter--;
    }
}
