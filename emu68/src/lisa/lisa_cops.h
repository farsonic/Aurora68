/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_cops.h — the Lisa's keyboard, mouse and clock/calendar, as the I/O board's COPS presents them to the
 * 68000 through the keyboard VIA (docs/28-lisa.md, section 7).
 *
 * Backstory (13 December 2026). The I/O board's COP421 relays the keyboard COPS's key codes, reads the
 * mouse, keeps the clock and switches the power, and talks to the 68000 over port A of the keyboard 6522:
 * bytes to the 68000 latched by CA1 (an interrupt at level 2), commands from the 68000 taken while CRDY
 * (port B bit 6) is low. This is a message-level model, written from the Lisa Hardware Reference Manual of
 * July 1981 ("The Keyboard Interface" to "The Clock/Calendar Circuit"): the commands, the reset codes,
 * the key codes, the three-byte mouse reports and the clock's seven bytes are the manual's. The keyboard ID
 * a shipped US keyboard sends ($BF) and the mouse-plugged code at reset are what working Lisas report.
 * Without the COPS ROM it cannot be exact to the microsecond; the timings below are the manual's where it
 * gives them (CRDY low 16-20 us) and chosen otherwise, and say so.
 */
#ifndef LISA_COPS_H
#define LISA_COPS_H

#include <stdint.h>

#include "lisa_via.h"

#define LISA_COPS_QUEUE 32

struct LisaCops {
    struct LisaVia *via;            /* the keyboard VIA */
    uint32_t cycles_per_us_x16;     /* CPU cycles per microsecond, times 16 */
    uint8_t queue[LISA_COPS_QUEUE];
    uint8_t head, count;
    uint8_t sending;                /* a byte is on port A, latched, not yet taken */
    uint64_t next_send;             /* CPU cycle at which the next byte may go */
    uint64_t crdy_fall, crdy_rise;  /* the next CRDY low window, in CPU cycles */
    uint64_t sample_end;            /* the port is read until here, after CRDY rises (0: not listening) */
    uint8_t crdy;                   /* level of CRDY */
    uint32_t wander;                /* a pseudo-random number for the period of CRDY (lisa_cops.c) */
    uint8_t command_seen;           /* the 68000 drove port A during this window */
    uint8_t command;
    uint8_t keyboard_id;
    uint8_t mouse_enabled, mouse_interval;
    int32_t mouse_dx, mouse_dy;
    uint64_t next_mouse;
    uint32_t mouse_reports;     /* mouse reports sent, for the colour plane (lisa_board.c, colourScan) */
    uint8_t mouse_down;         /* the button as last sent, for the colour plane too (colourKeep) */
    uint8_t leds;
    uint8_t nmi_key;
    uint8_t power;                  /* 0 after a power-off command */
    /* the clock: the manual's fields */
    uint32_t alarm;                 /* 20 bits, counts down once a second */
    uint8_t year;                   /* 0-15 */
    uint16_t day;                   /* 1-366 */
    uint8_t hour, minute, second, tenth;
    uint8_t clock_mode;             /* mm bits */
    uint8_t setting;                /* clock set mode: nibbles taken so far, 1-based; 0 when not setting */
    uint32_t clock_sets;            /* times the 68000 has set the clock, counted as it leaves set mode */
    uint8_t clock_unset;            /* 1 until the clock is set: it then reads $0FFF FFFF FFFF, as after the
                                       battery has run down (the hardware manual; Lisa OS reads it as 1980) */
    uint64_t next_tenth;
    uint64_t reset_at;              /* when the keyboard's reset code is due (0: none) */
    uint64_t now;
    uint32_t commands;              /* count, for tests and logs */
};

void lisaCopsInit(struct LisaCops *cops, struct LisaVia *via, uint32_t cpu_hz);
/* power on: the keyboard ID and the mouse's code follow a little later, as from the real COPS */
void lisaCopsPowerOn(struct LisaCops *cops, uint64_t now);
/* move to CPU cycle `now`: CRDY, commands, bytes to the 68000, the clock, mouse reports */
void lisaCopsAdvance(struct LisaCops *cops, uint64_t now);
/* CPU cycles from `now` to the next thing the COPS does by itself */
uint64_t lisaCopsNextEvent(const struct LisaCops *cops, uint64_t now);
/* the host's input */
void lisaCopsKey(struct LisaCops *cops, uint8_t code, int down);    /* code: the manual's 7-bit key code */
void lisaCopsMouseMove(struct LisaCops *cops, int dx, int dy);
void lisaCopsMouseButton(struct LisaCops *cops, int down);
/* the soft power switch on the front was pressed: the COPS sends its reset code $80 $FB, and Lisa OS puts its
   documents away and turns the power off (lisaCops.power goes to 0). Added 14 December 2026. */
void lisaCopsPowerButton(struct LisaCops *cops);
void lisaCopsSetClock(struct LisaCops *cops, unsigned year_nibble, unsigned day, unsigned hour,
                      unsigned minute, unsigned second);

#endif
