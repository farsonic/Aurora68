/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_cops.c — the I/O board's COPS at message level (lisa_cops.h says what it follows).
 *
 * Backstory (13 December 2026). Timings chosen here, to be checked against the boot ROM and Lisa OS:
 *  - CRDY falls every 500 us and stays low 20 us (the manual: "CRDY width 16us-20us"); a command is the
 *    value the 68000 has on port A, with port A an output, up to 12 us after CRDY rises (boot ROM H
 *    writes its command about 100 cycles after it sees CRDY fall and holds it ~28 us past the rise);
 *  - a byte to the 68000 goes 100 us after the last one was taken, and never while CRDY is low or while
 *    the 68000 drives port A;
 *  - the keyboard ID ($80 $BF) and the mouse-plugged code ($87) follow power-on by 50 ms.
 *
 * 15 December 2026: the period of CRDY wanders (472-487 us between a rise and the next fall, from a fixed
 * pseudo-random sequence, so that a run can be repeated). With a strict 500 us beat, Lisa OS hung at start-up
 * on a ProFile with three more files on it: its command loop waits for CRDY high, then looks 16 times for the
 * fall, and if the fall comes in the few microseconds before those looks it waits for the next rise and
 * starts again in the same place. Every period then missed in the same way. A real COPS's loop takes longer
 * or shorter with what it is doing, and the loop gets its command through on a later try.
 */
#include "lisa_cops.h"

#include <string.h>

#define US(c, n)    ((uint64_t)(n) * (c)->cycles_per_us_x16 / 16)

static void push(struct LisaCops *cops, uint8_t byte)
{
    if (cops->count >= LISA_COPS_QUEUE) {
        return;                         /* the real FIFO overflows too; the manual says data is lost */
    }
    cops->queue[(cops->head + cops->count) % LISA_COPS_QUEUE] = byte;
    cops->count++;
}

void lisaCopsInit(struct LisaCops *cops, struct LisaVia *via, uint32_t cpu_hz)
{
    memset(cops, 0, sizeof(*cops));
    cops->via = via;
    cops->cycles_per_us_x16 = (uint32_t)(((uint64_t)cpu_hz * 16 + 500000) / 1000000);
    cops->keyboard_id = 0xbf;
    cops->crdy = 1;
    cops->power = 1;
    cops->day = 1;
    cops->clock_mode = 1;               /* clock running, timer disabled */
    cops->clock_unset = 1;
}

void lisaCopsSetClock(struct LisaCops *cops, unsigned year_nibble, unsigned day, unsigned hour,
                      unsigned minute, unsigned second)
{
    cops->year = (uint8_t)(year_nibble & 15);
    cops->day = (uint16_t)(day ? day : 1);
    cops->hour = (uint8_t)hour;
    cops->minute = (uint8_t)minute;
    cops->second = (uint8_t)second;
    cops->tenth = 0;
    cops->clock_unset = 0;
}

void lisaCopsPowerButton(struct LisaCops *cops)
{
    push(cops, 0x80);
    push(cops, 0xfb);
}

void lisaCopsPowerOn(struct LisaCops *cops, uint64_t now)
{
    cops->now = now;
    cops->count = 0;
    cops->sending = 0;
    cops->sample_end = 0;
    cops->power = 1;
    cops->crdy = 1;
    cops->crdy_fall = now + US(cops, 500);
    cops->crdy_rise = cops->crdy_fall + US(cops, 20);
    cops->next_send = now;
    cops->next_tenth = now + US(cops, 100000);
    cops->reset_at = now + US(cops, 50000);
    lisaViaSetPortB(cops->via, (uint8_t)(cops->via->pb_in | 0x40));
}

static void sendClock(struct LisaCops *cops)
{
    unsigned d = cops->day;

    push(cops, 0x80);
    if (cops->clock_unset) {
        for (unsigned i = 0; i < 6; i++) {
            push(cops, i == 0 ? 0xef : 0xff);   /* year nibble $F, then all ones: $0FFF FFFF FFFF */
        }
        return;
    }
    push(cops, (uint8_t)(0xe0 | (cops->year & 15)));
    push(cops, (uint8_t)(((d / 100) % 10) << 4 | ((d / 10) % 10)));
    push(cops, (uint8_t)((d % 10) << 4 | (cops->hour / 10)));
    push(cops, (uint8_t)((cops->hour % 10) << 4 | (cops->minute / 10)));
    push(cops, (uint8_t)((cops->minute % 10) << 4 | (cops->second / 10)));
    push(cops, (uint8_t)((cops->second % 10) << 4 | (cops->tenth % 10)));
}

static void setNibble(struct LisaCops *cops, unsigned n)
{
    /* the order: aaaaa y ddd hh mm ss t (the manual, "Setting the clock") */
    unsigned i = cops->setting - 1;

    if (i < 5) {
        unsigned shift = (4 - i) * 4;

        cops->alarm = (cops->alarm & ~(0xfu << shift)) | (n << shift);
    } else if (i == 5) {
        cops->year = (uint8_t)n;
    } else if (i <= 8) {
        unsigned digits[3] = { cops->day / 100 % 10, cops->day / 10 % 10, cops->day % 10 };

        digits[i - 6] = n % 10;
        cops->day = (uint16_t)(digits[0] * 100 + digits[1] * 10 + digits[2]);
    } else if (i <= 10) {
        unsigned t = (i == 9) ? n * 10 + cops->hour % 10 : (cops->hour / 10) * 10 + n % 10;
        cops->hour = (uint8_t)t;
    } else if (i <= 12) {
        unsigned t = (i == 11) ? n * 10 + cops->minute % 10 : (cops->minute / 10) * 10 + n % 10;
        cops->minute = (uint8_t)t;
    } else if (i <= 14) {
        unsigned t = (i == 13) ? n * 10 + cops->second % 10 : (cops->second / 10) * 10 + n % 10;
        cops->second = (uint8_t)t;
    } else if (i == 15) {
        cops->tenth = (uint8_t)(n % 10);
    }
    if (cops->setting < 16) {
        cops->setting++;
    }
}

static void command(struct LisaCops *cops, uint8_t c)
{
    cops->commands++;
    if (c & 0x80) {
        return;                         /* null command */
    }
    switch (c >> 4) {
    case 0:
        if (c == 0x02) {
            sendClock(cops);
        }
        /* $00 and $01: turn the I/O port on and off; nothing to model */
        break;
    case 1:
        if (cops->setting) {
            setNibble(cops, c & 15);
        }
        break;
    case 2:
        cops->clock_mode = c & 3;
        if (c & 8) {
            if (!cops->setting) {
                cops->setting = 1;
            }
        } else {
            if (cops->setting > 1) {
                cops->clock_sets++;     /* the 68000 set the clock (lisa_date.h: the real time moves with it) */
                cops->clock_unset = 0;
            }
            cops->setting = 0;
        }
        if (!(c & 4)) {
            cops->power = 0;            /* the 68000 asked for power off */
        }
        break;
    case 3:
        cops->leds = (uint8_t)((cops->leds & 0xf0) | (c & 15));
        break;
    case 4:
        cops->leds = (uint8_t)((cops->leds & 0x0f) | (c << 4));
        break;
    case 5:
        cops->nmi_key = (uint8_t)((cops->nmi_key & 0x0f) | (c << 4));
        break;
    case 6:
        cops->nmi_key = (uint8_t)((cops->nmi_key & 0xf0) | (c & 15));
        break;
    case 7:
        cops->mouse_enabled = (c >> 3) & 1;
        cops->mouse_interval = c & 7;
        cops->next_mouse = cops->now;
        break;
    }
}

static void tickClock(struct LisaCops *cops)
{
    if (cops->clock_mode == 0 || cops->setting) {
        return;
    }
    if (++cops->tenth < 10) {
        return;
    }
    cops->tenth = 0;
    if (cops->clock_mode >= 2 && cops->alarm) {
        if (--cops->alarm == 0) {
            push(cops, 0x80);
            push(cops, 0xfc);           /* clock timer interrupt */
        }
    }
    if (++cops->second < 60) {
        return;
    }
    cops->second = 0;
    if (++cops->minute < 60) {
        return;
    }
    cops->minute = 0;
    if (++cops->hour < 24) {
        return;
    }
    cops->hour = 0;
    if (++cops->day > 366) {
        cops->day = 1;
        cops->year = (uint8_t)((cops->year + 1) & 15);
    }
}

static void trySend(struct LisaCops *cops)
{
    struct LisaVia *via = cops->via;
    int active = via->pcr & 1;

    if (cops->sending) {
        if (via->ifr & LISA_VIA_IRQ_CA1) {
            return;                     /* not taken yet */
        }
        cops->sending = 0;
        cops->next_send = cops->now + US(cops, 100);
        lisaViaSetPortA(via, 0xff);
    }
    if (!cops->count || cops->now < cops->next_send || !cops->crdy || via->ddra != 0) {
        return;
    }
    lisaViaSetPortA(via, cops->queue[cops->head]);
    cops->head = (uint8_t)((cops->head + 1) % LISA_COPS_QUEUE);
    cops->count--;
    cops->sending = 1;
    lisaViaSetCa1(via, !active);
    lisaViaSetCa1(via, active);
}

void lisaCopsAdvance(struct LisaCops *cops, uint64_t now)
{
    if (now < cops->now) {
        return;
    }
    cops->now = now;
    while (cops->next_tenth && now >= cops->next_tenth) {
        tickClock(cops);
        cops->next_tenth += US(cops, 100000);
    }
    if (cops->reset_at && now >= cops->reset_at) {
        cops->reset_at = 0;
        push(cops, 0x80);
        push(cops, cops->keyboard_id);
        push(cops, 0x87);               /* the mouse is plugged in */
    }
    /* CRDY windows. The boot ROM drives port A about 100 cycles after it sees CRDY fall, often after the
     * 20 us are over, and keeps it there some 28 us after CRDY rises: the COPS reads the port just after
     * raising CRDY. A command is the 68000's port A seen from the fall to 12 us after the rise. */
    for (;;) {
        if (cops->sample_end) {
            if (cops->via->ddra == 0xff) {
                cops->command_seen = 1;
                cops->command = cops->via->ora;
            }
            if (now < cops->sample_end) {
                break;
            }
            cops->sample_end = 0;
            if (cops->command_seen) {
                command(cops, cops->command);
            }
            continue;
        }
        if (now < cops->crdy_fall) {
            break;
        }
        if (cops->crdy) {
            cops->crdy = 0;
            cops->command_seen = 0;
            lisaViaSetPortB(cops->via, (uint8_t)(cops->via->pb_in & ~0x40));
        }
        if (cops->via->ddra == 0xff) {
            cops->command_seen = 1;
            cops->command = cops->via->ora;
        }
        if (now < cops->crdy_rise) {
            break;
        }
        cops->crdy = 1;
        lisaViaSetPortB(cops->via, (uint8_t)(cops->via->pb_in | 0x40));
        cops->sample_end = cops->crdy_rise + US(cops, 12);
        cops->wander = cops->wander * 1103515245u + 12345u;
        cops->crdy_fall = cops->crdy_rise + US(cops, 472 + (cops->wander >> 28));
        cops->crdy_rise = cops->crdy_fall + US(cops, 20);
    }
    if (cops->mouse_enabled && now >= cops->next_mouse && (cops->mouse_dx || cops->mouse_dy)) {
        int dx = cops->mouse_dx, dy = cops->mouse_dy;

        dx = dx > 127 ? 127 : dx < -128 ? -128 : dx;
        dy = dy > 127 ? 127 : dy < -128 ? -128 : dy;
        if (cops->count + 3 <= LISA_COPS_QUEUE) {
            push(cops, 0x00);
            push(cops, (uint8_t)dx);
            push(cops, (uint8_t)dy);
            cops->mouse_dx -= dx;
            cops->mouse_dy -= dy;
            cops->mouse_reports++;
        }
        cops->next_mouse = now + US(cops, 4000) * (cops->mouse_interval ? cops->mouse_interval : 1);
    }
    trySend(cops);
}

uint64_t lisaCopsNextEvent(const struct LisaCops *cops, uint64_t now)
{
    uint64_t next = cops->sample_end ? cops->sample_end : cops->crdy ? cops->crdy_fall : cops->crdy_rise;

    if (cops->count && !cops->sending && cops->next_send > now && cops->next_send < next) {
        next = cops->next_send;
    }
    if (cops->reset_at && cops->reset_at < next) {
        next = cops->reset_at;
    }
    if (cops->next_tenth && cops->next_tenth < next) {
        next = cops->next_tenth;
    }
    if (cops->mouse_enabled && (cops->mouse_dx || cops->mouse_dy) && cops->next_mouse < next) {
        next = cops->next_mouse;
    }
    return next > now ? next - now : 1;
}

void lisaCopsKey(struct LisaCops *cops, uint8_t code, int down)
{
    push(cops, (uint8_t)((code & 0x7f) | (down ? 0x80 : 0)));
}

void lisaCopsMouseMove(struct LisaCops *cops, int dx, int dy)
{
    cops->mouse_dx += dx;
    cops->mouse_dy += dy;
}

void lisaCopsMouseButton(struct LisaCops *cops, int down)
{
    push(cops, (uint8_t)(0x06 | (down ? 0x80 : 0)));
    cops->mouse_down = down != 0;
}
