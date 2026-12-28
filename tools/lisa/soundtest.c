/* SPDX-License-Identifier: MPL-2.0
 *
 * soundtest.c — the test of the sound card (emu68/src/lisa/lisa_board.h, LISA_CALL_SOUND, level 15), on the host.
 *
 * Backstory (28 December 2026). The owner asked for "a sound card for the Lisa so we can play audio", adapted from
 * the SE's and "seen as an expansion card". The board puts the card in a slot, where Lisa OS's own search for cards
 * finds its type, and takes a program's sound through the information call, handing it to the host (the Pi's sound
 * output in the kernel). No Lisa OS runs here: a few 68000 instructions in RAM read the slots and make the calls, as
 * Lisa OS's card search and a Lisa program would, and a stand-in host keeps what it is given. What is checked: the
 * register and the level, the card's type in its slot and a bus error in the empty ones (as a real Lisa's empty slot
 * gives, and Lisa OS looks for), the stock Lisa, a stream started,
 * written in parts with the host's room and the chunk's limit, ended, its status, the volume, a pause, a stop, a bad
 * block, and a reset stopping the sound.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_board.h"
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

static void wrWord(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static void wrLong(uint8_t *p, uint32_t v)
{
    wrWord(p, v >> 16);
    wrWord(p + 2, v);
}

static uint32_t rdWord(const uint8_t *p)
{
    return (uint32_t)p[0] << 8 | p[1];
}

static uint32_t rdLong(const uint8_t *p)
{
    return rdWord(p) << 16 | rdWord(p + 2);
}

#define CODE 0x1000u
#define BLOCK 0x2000u
#define DATA 0x3000u
#define DATA_BYTES 20000u

static uint8_t *ram;

/* runs the words at CODE until the BRA.S to itself at the end; D0's word */
/* a bus error's handler at $1800: the 68000's frame of seven words dropped, and on to the end */
#define BERR_AT 0x1800u

static long runCode(struct LisaMachine *m, const uint16_t *code, unsigned n)
{
    for (unsigned i = 0; i < n; i++) {
        wrWord(ram + CODE + 2 * i, code[i]);
    }
    wrWord(ram + CODE + 2 * n, 0x60fe);
    wrLong(ram + 8, BERR_AT);
    wrWord(ram + BERR_AT, 0x4fef);              /* LEA 14(A7),A7 */
    wrWord(ram + BERR_AT + 2, 14);
    wrWord(ram + BERR_AT + 4, 0x4ef9);          /* JMP the end */
    wrLong(ram + BERR_AT + 6, CODE + 2 * n);
    m68k_set_reg(M68K_REG_SR, 0x2700);
    m68k_set_reg(M68K_REG_A7, 0xf000);
    m68k_set_reg(M68K_REG_PC, CODE);
    lisaRun(m, 4000);
    check("the code ran to its end", (long)m68k_get_reg(NULL, M68K_REG_PC), CODE + 2 * n);
    return (long)(m68k_get_reg(NULL, M68K_REG_D0) & 0xffffu);
}

static long readRegister(struct LisaMachine *m, unsigned r)
{
    const uint16_t code[] = { 0x303c, (uint16_t)r, 0x71a6 };

    return runCode(m, code, 3);
}

/* MOVEQ #0,D0; MOVE.B (abs.L),D0: a byte of I/O space, as Lisa OS's card search reads it */
static long ioByte(struct LisaMachine *m, uint32_t logical)
{
    const uint16_t code[] = { 0x7000, 0x1039, (uint16_t)(logical >> 16), (uint16_t)logical };
    uint32_t errors = m->bus_errors;
    long got;

    got = runCode(m, code, 4);
    return m->bus_errors != errors ? -1 : got;
}

/* the card's call: MOVE.L #BLOCK,A0; MOVE.W #op,D1; MOVE.W #$8061,D0; the call */
static long soundOp(struct LisaMachine *m, unsigned op)
{
    const uint16_t code[] = { 0x207c, (uint16_t)(BLOCK >> 16), (uint16_t)BLOCK, 0x323c, (uint16_t)op, 0x303c,
                              (uint16_t)(0x8000u | LISA_CALL_SOUND), 0x71a6 };

    return runCode(m, code, 8);
}

/* ---------------- the stand-in host ---------------- */

static struct {
    int ops[64];
    int nops;
    struct LisaSound last;
    uint8_t got[DATA_BYTES];
    uint32_t got_n;
    uint32_t room;          /* what a write may take */
    int ended, paused, stopped;
} host;

static int hostSound(struct LisaMachine *m, int op, struct LisaSound *s, const uint8_t *data, uint32_t n)
{
    (void)m;
    if (host.nops < 64) {
        host.ops[host.nops++] = op;
    }
    switch (op) {
    case LISA_SOUND_START:
        host.last = *s;
        host.got_n = 0;
        host.ended = 0;
        break;
    case LISA_SOUND_WRITE:
        s->taken = n < host.room ? n : host.room;
        if (host.got_n + s->taken > DATA_BYTES) {
            return 0;
        }
        memcpy(host.got + host.got_n, data, s->taken);
        host.got_n += s->taken;
        break;
    case LISA_SOUND_END:
        host.ended = 1;
        break;
    case LISA_SOUND_STOP:
        host.stopped++;
        break;
    case LISA_SOUND_PAUSE:
        host.paused = 1;
        break;
    case LISA_SOUND_RESUME:
        host.paused = 0;
        break;
    case LISA_SOUND_VOLUME:
        host.last.vol_left = s->vol_left;
        host.last.vol_right = s->vol_right;
        break;
    case LISA_SOUND_STATUS:
        s->state = host.paused ? LISA_SOUND_S_PAUSED : LISA_SOUND_S_PLAYING;
        s->error = 0;
        s->pos_ms = 1234;
        s->length_ms = 98765;
        s->s_rate = 44100;
        s->s_channels = 2;
        s->bitrate = 192;
        s->room = host.room;
        s->buffered = host.got_n;
        s->out_kind = LISA_SOUND_OUT_HDMI;
        s->out_rate = 48000;
        s->underruns = 7;
        break;
    default:
        return 0;
    }
    return 1;
}

int main(void)
{
    static uint8_t rom[16384];
    struct LisaMachine *m = calloc(1, sizeof(*m));
    struct LisaSegment *s;
    uint8_t *b;
    uint32_t sent = 0;
    int same = 1;

    ram = calloc(1, LISA_RAM_MAX);
    if (m == 0 || ram == 0) {
        return 1;
    }
    lisaInit(m, ram, rom, 0, 0);
    lisaReset(m);
    m->mmu.setup = 0;
    s = &m->mmu.segment[0][0];
    s->base = 0;
    s->wrap = 0x1fffff;
    s->first_page = 0;
    s->last_page = 255;
    s->kind = LISA_SEG_RAM_RW;
    s->writable = 1;
    s = &m->mmu.segment[0][126];        /* the I/O space, at $FC0000 as Lisa OS has it */
    s->base = 0;
    s->wrap = 0x1fffff;
    s->first_page = 0;
    s->last_page = 255;
    s->kind = LISA_SEG_IO;
    s->writable = 1;
    b = ram + BLOCK;

    check("level 15", readRegister(m, LISA_CALL_VERSION_LEVEL), 15);
    check("no card: the register", readRegister(m, LISA_CALL_SOUND), 0);
    check("no card: slot 2 is a bus error", ioByte(m, 0xfc4001), -1);
    check("no card: the call refused", soundOp(m, LISA_SOUND_STATUS), 0);

    m->sound_slot = 2;
    m->sound = hostSound;
    host.room = 5000;
    check("the card: its slot", readRegister(m, LISA_CALL_SOUND), 2);
    check("slot 2: the type's high byte", ioByte(m, 0xfc4001), LISA_SOUND_ID >> 8);
    check("slot 2: the type's low byte", ioByte(m, 0xfc4003), LISA_SOUND_ID & 0xff);
    check("slot 2: its high-select byte", ioByte(m, 0xfc6001), 0);
    check("slot 1: empty, a bus error", ioByte(m, 0xfc0001), -1);
    check("slot 3: empty, a bus error", ioByte(m, 0xfc8003), -1);
    check("the Lisa's own I/O past the slots: no bus error", ioByte(m, 0xfcd801) >= 0, 1);

    /* a stream: an MPEG file of DATA_BYTES, its title and volume */
    memset(b, 0, LISA_SOUND_BLOCK);
    wrWord(b + 8, LISA_SOUND_MPEG);
    wrWord(b + 10, 2);
    wrLong(b + 12, 44100);
    wrWord(b + 16, 16);
    wrWord(b + 18, LISA_SOUND_LE);
    wrLong(b + 20, DATA_BYTES);
    wrWord(b + 24, 256);
    wrWord(b + 26, 128);
    b[28] = 5;
    memcpy(b + 29, "Chime", 5);
    check("started", soundOp(m, LISA_SOUND_START), 1);
    check("the host: its format", host.last.format, LISA_SOUND_MPEG);
    check("its channels", host.last.channels, 2);
    check("its rate", (long)host.last.rate, 44100);
    check("its bits", host.last.bits, 16);
    check("its flags", host.last.flags, LISA_SOUND_LE);
    check("its length", (long)host.last.data_bytes, DATA_BYTES);
    check("the volume left", host.last.vol_left, 256);
    check("the volume right", host.last.vol_right, 128);
    check("the title", strcmp(host.last.title, "Chime"), 0);
    check("the board knows a stream is on", m->sound_on, 1);

    for (uint32_t i = 0; i < DATA_BYTES; i++) {
        ram[DATA + i] = (uint8_t)(i * 7 + i / 251);
    }
    /* written from where the last write left off: at most the host's room, at most a chunk */
    for (int turn = 0; turn < 20 && sent < DATA_BYTES; turn++) {
        wrLong(b, DATA + sent);
        wrLong(b + 4, DATA_BYTES - sent);
        host.room = turn == 1 ? 0 : turn == 2 ? 100000 : 5000;
        check("a write", soundOp(m, LISA_SOUND_WRITE), 1);
        if (turn == 1) {
            check("no room: none taken", (long)rdLong(b + 4), 0);
        }
        if (turn == 2) {
            check("room for all: a chunk taken", (long)rdLong(b + 4), LISA_SOUND_CHUNK);
        }
        sent += rdLong(b + 4);
    }
    check("everything sent", (long)sent, DATA_BYTES);
    check("everything received", (long)host.got_n, DATA_BYTES);
    for (uint32_t i = 0; i < DATA_BYTES; i++) {
        if (host.got[i] != ram[DATA + i]) {
            same = 0;
        }
    }
    check("in order and whole", same, 1);
    check("counted", (long)m->sound_bytes, DATA_BYTES);
    check("ended", soundOp(m, LISA_SOUND_END), 1);
    check("the host has the end", host.ended, 1);

    host.room = 4321;
    check("the status", soundOp(m, LISA_SOUND_STATUS), 1);
    check("state", (long)rdWord(b), LISA_SOUND_S_PLAYING);
    check("error", (long)rdWord(b + 2), 0);
    check("played", (long)rdLong(b + 4), 1234);
    check("length", (long)rdLong(b + 8), 98765);
    check("rate", (long)rdLong(b + 12), 44100);
    check("channels", (long)rdWord(b + 16), 2);
    check("kilobits", (long)rdWord(b + 18), 192);
    check("room", (long)rdLong(b + 20), 4321);
    check("held", (long)rdLong(b + 24), DATA_BYTES);
    check("the output", (long)rdWord(b + 28), LISA_SOUND_OUT_HDMI);
    check("its rate", (long)rdLong(b + 32), 48000);
    check("underruns", (long)rdLong(b + 36), 7);
    check("the slot", (long)rdWord(b + 40), 2);

    check("paused", soundOp(m, LISA_SOUND_PAUSE), 1);
    check("the host is paused", host.paused, 1);
    check("status: paused", soundOp(m, LISA_SOUND_STATUS) == 1 && rdWord(b) == LISA_SOUND_S_PAUSED, 1);
    check("resumed", soundOp(m, LISA_SOUND_RESUME), 1);
    check("the host plays again", host.paused, 0);
    memset(b, 0, LISA_SOUND_BLOCK);
    wrWord(b + 24, 64);
    wrWord(b + 26, 32);
    check("the volume", soundOp(m, LISA_SOUND_VOLUME), 1);
    check("left", host.last.vol_left, 64);
    check("right", host.last.vol_right, 32);
    check("an operation that is none", soundOp(m, 99), 0);
    check("operation 0", soundOp(m, 0), 0);

    /* a write from bytes that are not in RAM: refused, nothing taken */
    wrLong(b, 0x7f0000);
    wrLong(b + 4, 100);
    host.got_n = 0;
    check("bytes outside RAM: refused", soundOp(m, LISA_SOUND_WRITE), 0);
    check("nothing taken", (long)host.got_n, 0);

    check("stopped", soundOp(m, LISA_SOUND_STOP), 1);
    check("the host stopped", host.stopped, 1);
    check("the board: no stream", m->sound_on, 0);
    lisaReset(m);
    check("a reset with nothing playing stops nothing more", host.stopped, 1);

    /* a reset while a stream plays stops it */
    m->mmu.setup = 0;
    memset(b, 0, LISA_SOUND_BLOCK);
    wrWord(b + 8, LISA_SOUND_PCM);
    check("a second stream", soundOp(m, LISA_SOUND_START), 1);
    lisaReset(m);
    check("a reset stops it", host.stopped, 2);
    check("and the board forgets it", m->sound_on, 0);

    /* a stock Lisa: no card, no call */
    m->mmu.setup = 0;
    m->stock = 1;
    check("stock: slot 2 empty, a bus error", ioByte(m, 0xfc4001), -1);
    m->stock = 0;

    printf("%d checks, %d failed\n", checks, failures);
    return failures != 0;
}
