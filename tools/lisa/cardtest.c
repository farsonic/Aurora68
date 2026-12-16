/* SPDX-License-Identifier: MPL-2.0
 *
 * cardtest.c — the test of the host's own network card and LisaTCP's exchange call (emu68/src/lisa/lisa_board.h,
 * LISA_CALL_LTCP; lisacard.h, LISACARD_SERVICE), on the host.
 *
 * Backstory (15 December 2026). The owner asked for LisaTCP's T1: "the card program kept by the kernel and run on
 * its own, and an exchange call for any number of Lisa programs". The board now starts the card's program on a
 * block of its own past the Lisa's RAM, hands it each exchange a Lisa program makes with the information call,
 * and runs its turns between calls. No Lisa OS runs here: a few 68000 instructions in RAM make the calls, as a
 * Lisa program's would, and a stand-in for the host's native call plays the card (it answers each exchange in
 * the turn that sees it, as Riptide's provider does). What is checked: the register, the exchange both ways and
 * its length, the faults, that no Lisa program reaches the hidden block, frames both ways through it, the turns
 * between calls, a tool taking the card back and giving it up, and a reset.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_board.h"
#include "lisacard.h"
#include "musashi/m68k.h"

static int failures;
static int checks;

static void check(const char *what, long got, long want)
{
    checks++;
    if (got != want) {
        printf("FAILED: %s: %ld, wanted %ld\n", what, got, want);
        failures++;
    }
}

static uint32_t rdLong(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static uint32_t rdWord(const uint8_t *p)
{
    return (uint32_t)p[0] << 8 | p[1];
}

static void wrLong(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void wrWord(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

/* ---------------- the stand-in card ---------------- */

static uint32_t next_handle = 0x0201;
static uint32_t card_running;           /* the handle whose CALL is waiting in an ask, or 0 */
static int loads, frees, turns, ends, answered, more;
static int send_frame;                  /* the next turn leaves a frame to send */
static uint32_t rx_seen;                /* rx_len the last turn found */
static int sent, frames_waiting;

static int standIn(struct LisaMachine *m, uint8_t *block)
{
    unsigned op = rdWord(block + 4);
    uint32_t handle = rdLong(block + 8);
    uint32_t offset;
    uint8_t *card, *ext;
    int status = 0;

    if (op == 1 && rdLong(block + 16) == LISACARD_ROM) {
        loads++;
        wrLong(block + 8, next_handle++);
    } else if (op == 3) {
        frees++;
        if (handle == card_running) {
            card_running = 0;
        }
    } else if (op == 2 || op == 4) {
        if (op == 4 && rdLong(block + 16) == LISACARD_END) {
            ends++;
            card_running = 0;
            status = 0;
        } else if (m->card_block == 0 || !lisaGuestSpan(m, m->card_block, LISACARD_FILES_BYTES, 1, &offset)) {
            status = -1001;
        } else {
            card = m->ram + offset;
            ext = card + LISACARD_BYTES;
            turns++;
            card_running = handle;
            rx_seen = rdWord(card + 22);
            if (rdLong(card) == LISACARD_MAGIC && rdWord(card + 4) == LISACARD_VERSION_LTCP &&
                    rdLong(ext) == LISACARD_LTCP_MAGIC && rdWord(ext + 4) != rdWord(ext + 6)) {
                uint8_t *x = ext + 12;

                answered++;
                wrWord(x + 14, 0);                          /* the result */
                if (rdWord(x + 6) == 99) {
                    wrWord(x + 18, 4096);                   /* a full data area */
                    memset(x + 64, 0x5a, 4096);
                } else {
                    wrWord(x + 18, 5);
                    memcpy(x + 64, "hello", 5);
                }
                wrWord(ext + 6, rdWord(ext + 4));
            }
            wrWord(card + 24, more ? LISACARD_C_MORE : 0);
            if (send_frame) {
                send_frame = 0;
                wrWord(card + 4192, 60);
                memset(card + 4194, 0xff, 6);
                wrWord(card + 28, 62);
            }
            wrLong(block + 44, LISACARD_ASK_EXCHANGE);
            status = 1;
        }
    }
    wrWord(block + 6, (uint32_t)status);
    return status;
}

static uint32_t netState(struct LisaMachine *m, uint8_t *hwaddr)
{
    (void)m;
    memset(hwaddr, 2, 6);
    return LISACARD_H_NET | LISACARD_H_LINK;
}

static uint32_t netRecv(struct LisaMachine *m, uint8_t *frame, uint32_t max)
{
    (void)m;
    if (frames_waiting == 0 || max < 60) {
        return 0;
    }
    frames_waiting--;
    memset(frame, 0xff, 60);
    return 60;
}

static int netSend(struct LisaMachine *m, const uint8_t *frame, uint32_t len)
{
    (void)m;
    if (len == 60 && frame[0] == 0xff) {
        sent++;
    }
    return 1;
}

/* ---------------- 68000 code in RAM ---------------- */

#define CODE 0x1000u
#define EXCH 0x2000u
#define NBLOCK 0x3000u

static uint8_t *ram;

/* runs the words at CODE until the BRA.S to itself at the end; D0's word */
static long run(struct LisaMachine *m, const uint16_t *code, unsigned n)
{
    for (unsigned i = 0; i < n; i++) {
        wrWord(ram + CODE + 2 * i, code[i]);
    }
    wrWord(ram + CODE + 2 * n, 0x60fe);
    m68k_set_reg(M68K_REG_SR, 0x2700);
    m68k_set_reg(M68K_REG_PC, CODE);
    lisaRun(m, 2000);
    check("the code ran to its end", (long)m68k_get_reg(NULL, M68K_REG_PC), CODE + 2 * n);
    return (long)(int16_t)(m68k_get_reg(NULL, M68K_REG_D0) & 0xffffu);
}

static long readRegister(struct LisaMachine *m, unsigned r)
{
    const uint16_t code[] = { 0x303c, (uint16_t)r, 0x71a6 };

    return run(m, code, 3);
}

/* the exchange call with the exchange at address, len bytes; D0 */
static long exchange(struct LisaMachine *m, uint32_t address, unsigned len)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_LTCP, 0x323c, (uint16_t)len,
                              0x41f9, (uint16_t)(address >> 16), (uint16_t)address, 0x71a6 };

    return run(m, code, 8);
}

/* the native call with the block at NBLOCK; D0 */
static long nativeCall(struct LisaMachine *m, unsigned op, uint32_t handle, uint32_t arg0)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_NATIVE, 0x41f9, (uint16_t)(NBLOCK >> 16),
                              (uint16_t)NBLOCK, 0x71a6 };

    memset(ram + NBLOCK, 0, LISA_NATIVE_BLOCK);
    wrLong(ram + NBLOCK, 0x4136384eu);
    wrWord(ram + NBLOCK + 4, op);
    wrLong(ram + NBLOCK + 8, handle);
    wrLong(ram + NBLOCK + 16, arg0);
    return run(m, code, 6);
}

static uint32_t frame_token;            /* D3 in the frame calls below */

static int zone_minutes = 600;

static int zoneEast(struct LisaMachine *m)
{
    (void)m;
    return zone_minutes;
}

/* level 13: the zone the Lisa chose (lisa_board.h, LISA_CALL_ZONE_RULE), a stand-in for the host's keeping */
static char kept_name[32], kept_rule[48];
static int zone_sets_clock;             /* 1: the stand-in has network time and answers 2 */

static int zoneRule(struct LisaMachine *m, int set, char *name, char *rule)
{
    (void)m;
    if (set) {
        if (strchr(rule, ',') == 0 && strcmp(rule, "UTC0") != 0) {
            return 0;                   /* the stand-in understands rules with summer time, and UTC0 */
        }
        strcpy(kept_name, name);
        strcpy(kept_rule, rule);
        return zone_sets_clock ? 2 : 1;
    }
    if (kept_rule[0] == 0) {
        return 0;
    }
    strcpy(name, kept_name);
    strcpy(rule, kept_rule);
    return 1;
}

/* the block at EXCH: name and rule as Pascal strings (lengths as given, so that a wrong one can be tried) */
static void zoneBlock(unsigned name_len, const char *name, unsigned rule_len, const char *rule)
{
    memset(ram + EXCH, 0xee, LISA_ZONE_BLOCK);
    ram[EXCH] = (uint8_t)name_len;
    memcpy(ram + EXCH + 1, name, strlen(name));
    ram[EXCH + 32] = (uint8_t)rule_len;
    memcpy(ram + EXCH + 33, rule, strlen(rule));
}

static long zoneCall(struct LisaMachine *m, unsigned set)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_ZONE_RULE, 0x323c, (uint16_t)set,
                              0x41f9, (uint16_t)(EXCH >> 16), (uint16_t)EXCH, 0x71a6 };

    return run(m, code, 8);
}

/* the frame call (level 6): D1 the operation, A0 the buffer, D2 a length, D3 frame_token; D0 */
static long frameCall(struct LisaMachine *m, unsigned op, uint32_t address, unsigned len)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_FRAME, 0x323c, (uint16_t)op, 0x343c, (uint16_t)len,
                              0x41f9, (uint16_t)(address >> 16), (uint16_t)address,
                              0x263c, (uint16_t)(frame_token >> 16), (uint16_t)frame_token, 0x71a6 };

    return run(m, code, 13);
}

static void request(unsigned op)
{
    memset(ram + EXCH, 0, 64);
    wrLong(ram + EXCH, 0x4c544350u);    /* 'LTCP' */
    wrWord(ram + EXCH + 4, 1);
    wrWord(ram + EXCH + 6, op);
    memset(ram + EXCH + 64, 0xee, 4096);
}

int main(void)
{
    static uint8_t rom[16384];
    struct LisaMachine *m = calloc(1, sizeof(*m));
    struct LisaSegment *s;
    uint32_t offset;
    long d0;

    ram = calloc(1, LISA_RAM_MAX + LISACARD_SERVICE_BYTES);
    if (m == 0 || ram == 0) {
        return 1;
    }
    lisaInit(m, ram, rom, 0, 0);
    lisaReset(m);
    /* out of setup mode, segment 0 of the supervisor's context the first 128 KiB of RAM */
    m->mmu.setup = 0;
    s = &m->mmu.segment[0][0];
    s->base = 0;
    s->wrap = 0x1fffff;
    s->first_page = 0;
    s->last_page = 255;
    s->kind = LISA_SEG_RAM_RW;
    s->writable = 1;

    /* no native calls, or no room: not offered */
    check("level", readRegister(m, LISA_CALL_VERSION_LEVEL), 13);
    /* level 7: the zone, $8000 from a host that has none, minutes east as a signed word */
    check("no zone: $8000", readRegister(m, LISA_CALL_ZONE), LISA_ZONE_UNKNOWN);
    m->zone = zoneEast;
    check("a zone east: +600", readRegister(m, LISA_CALL_ZONE), 600);
    zone_minutes = -330;
    check("a zone west: -330", readRegister(m, LISA_CALL_ZONE), -330);
    m->zone = 0;
    /* level 13: the zone the Lisa chose, to the host and back */
    check("zone rule: not offered", readRegister(m, LISA_CALL_ZONE_RULE), 0);
    zoneBlock(16, "Australia/Sydney", 28, "AEST-10AEDT,M10.1.0,M4.1.0/3");
    check("zone rule: not offered, set refused", zoneCall(m, 1), 0);
    m->zone_rule = zoneRule;
    check("zone rule: offered", readRegister(m, LISA_CALL_ZONE_RULE), 1);
    check("zone rule: none kept yet", zoneCall(m, 0), 0);
    check("zone rule: set", zoneCall(m, 1), 1);
    check("zone rule: the name", strcmp(kept_name, "Australia/Sydney"), 0);
    check("zone rule: the rule", strcmp(kept_rule, "AEST-10AEDT,M10.1.0,M4.1.0/3"), 0);
    zoneBlock(16, "Europe/Nowhere", 4, "XYZ5");
    check("zone rule: a rule the host does not take", zoneCall(m, 1), 0);
    check("zone rule: the one before kept", strcmp(kept_name, "Australia/Sydney"), 0);
    zoneBlock(32, "Australia/Sydney", 28, "AEST-10AEDT,M10.1.0,M4.1.0/3");
    check("zone rule: a name too long", zoneCall(m, 1), 0);
    zoneBlock(16, "Australia/Sydney", 48, "AEST-10AEDT,M10.1.0,M4.1.0/3");
    check("zone rule: a rule too long", zoneCall(m, 1), 0);
    zoneBlock(16, "Australia/Sydney", 0, "");
    check("zone rule: no rule", zoneCall(m, 1), 0);
    zoneBlock(7, "Etc/UTC", 4, "UT\n0");
    check("zone rule: a control character", zoneCall(m, 1), 0);
    zoneBlock(7, "Etc/UTC", 4, "UTC0");
    check("zone rule: Etc/UTC", zoneCall(m, 1), 1);
    zoneBlock(0, "", 0, "");
    check("zone rule: get", zoneCall(m, 0), 1);
    check("zone rule: get, the name's length", ram[EXCH], 7);
    check("zone rule: get, the name", memcmp(ram + EXCH + 1, "Etc/UTC", 7), 0);
    check("zone rule: get, the rest of the name zero", ram[EXCH + 8] | ram[EXCH + 31], 0);
    check("zone rule: get, the rule's length", ram[EXCH + 32], 4);
    check("zone rule: get, the rule", memcmp(ram + EXCH + 33, "UTC0", 4), 0);
    check("zone rule: D1 2 refused", zoneCall(m, 2), 0);
    zone_sets_clock = 1;
    zoneBlock(16, "Australia/Sydney", 28, "AEST-10AEDT,M10.1.0,M4.1.0/3");
    check("zone rule: set, the host sets the clock: 2", zoneCall(m, 1), 2);
    zone_sets_clock = 0;
    m->zone_rule = 0;
    check("frames not offered without a network", readRegister(m, LISA_CALL_FRAME), 0);
    check("the frame call without one: LISA_FRAME_NONE", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISA_FRAME_NONE);
    check("not offered without native calls", readRegister(m, LISA_CALL_LTCP), 0);
    request(3);
    check("no card: LISA_LTCP_NONE", exchange(m, EXCH, 64), LISA_LTCP_NONE);
    m->native = standIn;
    m->host_native = 1;
    m->host_card = LISA_CARD_PROGRAM | LISA_CARD_NET;
    m->net_state = netState;
    m->net_recv = netRecv;
    m->net_send = netSend;
    check("not offered without the room", readRegister(m, LISA_CALL_LTCP), 0);
    m->service_room = 1;
    check("offered", readRegister(m, LISA_CALL_LTCP), 1);

    /* the first exchange starts the card */
    request(3);
    d0 = exchange(m, EXCH, 64);
    check("exchange: done", d0, LISA_LTCP_DONE);
    check("the card was loaded once", loads, 1);
    check("the card runs on the host's block", m->card_service, 1);
    check("the block is the host's", (long)m->card_block, (long)LISACARD_SERVICE);
    check("answered once", answered, 1);
    check("the answer's count", (long)rdWord(ram + EXCH + 18), 5);
    check("64 bytes given: no data copied back", ram[EXCH + 64], 0xee);
    check("the request's op is kept", (long)rdWord(ram + EXCH + 6), 3);

    request(3);
    check("exchange with room: done", exchange(m, EXCH, LISACARD_LTCP_EXCH), LISA_LTCP_DONE);
    check("the data came back", memcmp(ram + EXCH + 64, "hello", 5), 0);
    check("not past the count", ram[EXCH + 69], 0xee);
    check("still one load", loads, 1);

    request(99);
    check("a long answer: done", exchange(m, EXCH, 100), LISA_LTCP_DONE);
    check("a long answer: cut to the length", ram[EXCH + 99], 0x5a);
    check("a long answer: nothing past it", ram[EXCH + 100], 0xee);

    check("too short", exchange(m, EXCH, 63), LISA_LTCP_BAD);
    check("too long", exchange(m, EXCH, LISACARD_LTCP_EXCH + 1), LISA_LTCP_BAD);
    check("not RAM", exchange(m, 0x00f00000u, 64), LISA_LTCP_BAD);

    /* no Lisa program reaches the hidden block */
    check("the hidden block is not a program's", lisaGuestSpan(m, LISACARD_SERVICE, 4, 0, &offset), 0);
    check("nor its exchange", exchange(m, LISACARD_SERVICE + LISACARD_BYTES + 12, 64), LISA_LTCP_BAD);
    check("the host's card is not a program's to call", nativeCall(m, 4, m->card_handle, 0), -5);
    check("and it still runs", m->card_service, 1);

    /* frames both ways through the hidden block */
    send_frame = 1;
    frames_waiting = 1;
    request(3);
    check("exchange with frames: done", exchange(m, EXCH, 64), LISA_LTCP_DONE);
    check("the frame received reached the card", (long)rx_seen, 62);
    check("the card's frame was sent", sent, 1);

    /* turns between calls: at most one each LISA_LTCP_EVERY_MS, every call while the card has more */
    m->service_last_ms = 1000;
    turns = 0;
    for (uint32_t ms = 1001; ms <= 1100; ms++) {
        lisaCardIdle(m, ms);
    }
    check("idle turns in 100 ms", turns, 10);
    more = 1;
    lisaCardIdle(m, 1110);          /* this one says there is more */
    turns = 0;
    for (int i = 0; i < 5; i++) {
        lisaCardIdle(m, 1110);
    }
    check("turns while the card has more", turns, 5);
    more = 0;
    lisaCardIdle(m, 1110);
    turns = 0;
    lisaCardIdle(m, 1111);
    check("calm again", turns, 0);

    /* a tool takes the card back, and gives it up */
    ends = 0;
    frees = 0;
    d0 = nativeCall(m, 1, 0, LISACARD_ROM);
    check("the tool's load", d0, 0);
    check("the host's card was ended", ends, 1);
    check("and let go", frees, 1);
    check("the host's card is no more", m->card_service, 0);
    check("the tool holds the card", m->card_handle != 0 && m->card_handle == rdLong(ram + NBLOCK + 8), 1);
    request(3);
    check("while a tool has it: taken", exchange(m, EXCH, 64), LISA_LTCP_TAKEN);
    check("the tool's free", nativeCall(m, 3, m->card_handle, 0), 0);
    check("the card is free", (long)m->card_handle, 0);
    request(3);
    check("after it: done", exchange(m, EXCH, 64), LISA_LTCP_DONE);
    check("started again", (long)m->service_starts, 2);

    /* 16 December 2026: a tool that ended without letting the card go holds it for LISA_CARD_LEASE_MS only */
    ends = 0;
    frees = 0;
    check("a tool's load again", nativeCall(m, 1, 0, LISACARD_ROM), 0);
    check("the tool holds it", m->card_service == 0 && m->card_handle != 0, 1);
    check("the host's card let go for it", frees, 1);
    request(3);
    check("in use: taken", exchange(m, EXCH, 64), LISA_LTCP_TAKEN);
    m->card_seen_ms -= LISA_CARD_LEASE_MS;      /* the tool not heard from for the lease */
    request(3);
    check("lapsed: done", exchange(m, EXCH, 64), LISA_LTCP_DONE);
    check("the tool's card let go", frees, 2);
    check("the host's card runs", m->card_service, 1);
    check("a third start", (long)m->service_starts, 3);

    /* a card that stops is started again at the next exchange */
    card_running = 0;
    m->native = 0;
    lisaCardIdle(m, 5000);
    check("a failed turn lets the card go", m->card_service, 0);
    m->native = standIn;
    request(3);
    check("and the next exchange starts it", exchange(m, EXCH, 64), LISA_LTCP_DONE);
    check("a fourth start", (long)m->service_starts, 4);

    /* a reset ends it */
    ends = 0;
    lisaReset(m);
    check("a reset ends the host's card", ends, 1);
    check("and nothing runs", m->card_service, 0);

    /* 15 December 2026, level 6: frames for a stack on the 68000 (LisaTCP's native provider); the reset put the
       MMU back in setup mode, so the test's segment again */
    m->mmu.setup = 0;
    *s = (struct LisaSegment){ .base = 0, .wrap = 0x1fffff, .first_page = 0, .last_page = 255,
                               .kind = LISA_SEG_RAM_RW, .writable = 1 };
    check("frames offered", readRegister(m, LISA_CALL_FRAME), 1);
    memset(ram + EXCH, 0xee, 64);
    check("info: the host's flags", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISACARD_H_NET | LISACARD_H_LINK);
    check("info: the flags written", (long)rdWord(ram + EXCH), LISACARD_H_NET | LISACARD_H_LINK);
    check("info: the hardware address", ram[EXCH + 2] == 2 && ram[EXCH + 7] == 2, 1);
    check("info: nothing past it", ram[EXCH + 8], 0xee);
    sent = 0;
    memset(ram + EXCH, 0xff, 60);
    check("send: taken", frameCall(m, LISA_FRAME_SEND, EXCH, 60), 1);
    check("send: the host has it", sent, 1);
    check("send: too short", frameCall(m, LISA_FRAME_SEND, EXCH, 13), LISA_FRAME_BAD);
    check("send: too long", frameCall(m, LISA_FRAME_SEND, EXCH, LISACARD_FRAME_MAX + 1), LISA_FRAME_BAD);
    check("send: not RAM", frameCall(m, LISA_FRAME_SEND, 0x00f00000u, 60), LISA_FRAME_BAD);
    check("receive: nothing yet", frameCall(m, LISA_FRAME_RECV, EXCH, 1514), 0);
    frames_waiting = 1;
    memset(ram + EXCH, 0, 64);
    check("receive: a frame", frameCall(m, LISA_FRAME_RECV, EXCH, 1514), 60);
    check("receive: its bytes", ram[EXCH] == 0xff && ram[EXCH + 59] == 0xff && ram[EXCH + 60] == 0, 1);
    frames_waiting = 1;
    check("receive: too little room, the frame is lost", frameCall(m, LISA_FRAME_RECV, EXCH, 30), 0);
    check("receive: and gone", frameCall(m, LISA_FRAME_RECV, EXCH, 1514), 0);
    check("no such operation", frameCall(m, 9, EXCH, 0), LISA_FRAME_BAD);
    check("a tool's card loads", nativeCall(m, 1, 0, LISACARD_ROM), 0);
    check("while a card has the network: taken", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISA_FRAME_TAKEN);
    check("the tool's card goes", nativeCall(m, 3, m->card_handle, 0), 0);
    check("then frames again", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISACARD_H_NET | LISACARD_H_LINK);

    /* 15 December 2026: a stack claims the frames, and another is kept out until it lets go or is not heard from */
    frame_token = 0x11111111u;
    check("a claim", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), 1);
    check("the owner's calls go on", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISACARD_H_NET | LISACARD_H_LINK);
    frame_token = 0x22222222u;
    check("another program: taken", frameCall(m, LISA_FRAME_INFO, EXCH, 8), LISA_FRAME_TAKEN);
    check("its claim: taken", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), LISA_FRAME_TAKEN);
    frame_token = 0;
    check("no token: taken", frameCall(m, LISA_FRAME_RECV, EXCH, 1514), LISA_FRAME_TAKEN);
    frame_token = 0x11111111u;
    check("the owner lets go", frameCall(m, LISA_FRAME_RELEASE, EXCH, 0), 1);
    frame_token = 0x22222222u;
    check("then the other may claim", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), 1);
    m->frame_seen_ms -= LISA_FRAME_LEASE_MS;     /* its owner not heard from for the lease */
    frame_token = 0x33333333u;
    check("a lapsed claim: a third may claim", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), 1);
    frame_token = 0;
    check("a claim needs a token", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), LISA_FRAME_TAKEN);
    m->frame_owner = 0;
    check("a claim needs a token, when free too", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), LISA_FRAME_BAD);
    frame_token = 0x44444444u;
    check("claimed again", frameCall(m, LISA_FRAME_CLAIM, EXCH, 0), 1);
    lisaReset(m);
    check("a reset lets go", (long)m->frame_owner, 0);

    printf("cardtest: %d checks, %d failed\n", checks, failures);
    return failures != 0;
}
