/* SPDX-License-Identifier: MPL-2.0
 *
 * colourtest.c — the test of the colour plane (emu68/src/lisa/lisa_board.h, LISA_CALL_COLOUR, lisaSetColour), on
 * the host.
 *
 * Backstory (15 December 2026). The owner asked how colour could come to Lisa OS without breaking any existing
 * software, and then for a prototype: the screen stays one bit a pixel, and the host keeps a pair of colours for
 * each pixel, given to the pixels that change while a program has said which pair it draws with. No Lisa OS runs
 * here: a few 68000 instructions in RAM make the information call as a Lisa program would, and the test writes
 * the screen's bits itself where LisaGraf would draw. What is checked: the register and the level, the offer and
 * its refusals, a pair stamped at the next call and at a retrace, pixels cleared taking the background, the
 * lease, a moved screen starting the plane again, a reset, the line counts and the colours.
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

#define CODE 0x1000u

static uint8_t *ram;

/* runs the words at CODE until the BRA.S to itself at the end, for at least cycles; D0's word */
static long runFor(struct LisaMachine *m, const uint16_t *code, unsigned n, uint64_t cycles)
{
    for (unsigned i = 0; i < n; i++) {
        wrWord(ram + CODE + 2 * i, code[i]);
    }
    wrWord(ram + CODE + 2 * n, 0x60fe);
    m68k_set_reg(M68K_REG_SR, 0x2700);
    m68k_set_reg(M68K_REG_PC, CODE);
    lisaRun(m, cycles);
    check("the code ran to its end", (long)m68k_get_reg(NULL, M68K_REG_PC), CODE + 2 * n);
    return (long)(int16_t)(m68k_get_reg(NULL, M68K_REG_D0) & 0xffffu);
}

static long readRegister(struct LisaMachine *m, unsigned r)
{
    const uint16_t code[] = { 0x303c, (uint16_t)r, 0x71a6 };

    return runFor(m, code, 3, 2000);
}

/* the colour call with D1.W = value; D0 */
static long setPair(struct LisaMachine *m, unsigned value)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_COLOUR, 0x323c, (uint16_t)value, 0x71a6 };

    return runFor(m, code, 5, 2000);
}

/* the Lisa left running on the spot for a while: its retraces come and go */
static void idle(struct LisaMachine *m, uint64_t cycles)
{
    runFor(m, 0, 0, cycles);
}

static uint8_t *screenBits(struct LisaMachine *m)
{
    int width = 0;
    int height = 0;

    return (uint8_t *)(uintptr_t)lisaScreen(m, &width, &height);
}

static long pairAt(struct LisaMachine *m, int x, int y)
{
    const uint8_t *plane = lisaColourPlane(m, 720, 364);

    return plane != 0 ? plane[y * 720 + x] : -1;
}

#define FRAME 90000u        /* more than one retrace's worth of machine cycles (60 a second of 5.09 MHz) */

int main(void)
{
    static uint8_t rom[16384];
    struct LisaMachine *m = calloc(1, sizeof(*m));
    uint8_t *buffer = malloc(LISA_COLOUR_BYTES);
    struct LisaSegment *s;
    uint8_t *bits;
    uint32_t count;

    ram = calloc(1, LISA_RAM_MAX);
    if (m == 0 || ram == 0 || buffer == 0) {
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

    check("level 8", readRegister(m, LISA_CALL_VERSION_LEVEL), 8);
    check("not offered without a buffer", readRegister(m, LISA_CALL_COLOUR), 0);
    check("the call not taken without one", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_RED, LISA_COLOUR_WHITE)), 0);
    check("a buffer too small: refused", lisaSetColour(m, buffer, LISA_COLOUR_BYTES - 1), 0);
    m->stock = 1;
    check("a stock Lisa: refused", lisaSetColour(m, buffer, LISA_COLOUR_BYTES), 0);
    m->stock = 0;
    check("offered", lisaSetColour(m, buffer, LISA_COLOUR_BYTES), 1);
    check("the register says so", readRegister(m, LISA_CALL_COLOUR), 1);
    check("no plane before a colour is used", pairAt(m, 0, 0), -1);
    check("black on white is taken", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("and starts nothing", pairAt(m, 0, 0), -1);
    check("a code past 7: not taken", setPair(m, 0x08), 0);
    check("nor a third nibble", setPair(m, 0x0104), 0);
    check("still nothing", pairAt(m, 0, 0), -1);

    /* red on white: the plane starts, every pixel black on white */
    check("red on white", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_RED, LISA_COLOUR_WHITE)), 1);
    check("the plane is there", pairAt(m, 0, 0), LISA_COLOUR_DEFAULT);
    check("the pair", m->colour_pair, 0x04);
    bits = screenBits(m);
    count = lisaColourRow(m, 10);
    bits[10 * 90] = 0xff;                   /* a red line's first 8 pixels */
    bits[10 * 90 + 1] = 0x80;
    check("black on white again", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("drawn in red: pixel 0", pairAt(m, 0, 10), 0x04);
    check("drawn in red: pixel 8", pairAt(m, 8, 10), 0x04);
    check("not drawn: pixel 9", pairAt(m, 9, 10), LISA_COLOUR_DEFAULT);
    check("another line untouched", pairAt(m, 0, 11), LISA_COLOUR_DEFAULT);
    check("the line's count moved", lisaColourRow(m, 10) != count, 1);
    check("red shows for a black pixel", (long)lisaColourOf(0x04, 1), 0xdd0806);
    check("white for a white one", (long)lisaColourOf(0x04, 0), 0xffffff);
    check("blue background", (long)lisaColourOf(LISA_COLOUR_PAIR(LISA_COLOUR_BLACK, LISA_COLOUR_BLUE), 0), 0x0000d4);

    /* a retrace scans: blue drawn and left set */
    check("blue on white", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE)), 1);
    bits[20 * 90 + 2] = 0x0f;
    idle(m, FRAME);
    check("blue at the retrace", pairAt(m, 20, 20), 0x07);
    check("its neighbour not", pairAt(m, 19, 20), LISA_COLOUR_DEFAULT);
    /* the red pixels cleared while blue is set: white on blue's background (white), and a pixel set again later
     * in black takes black */
    bits[10 * 90] = 0x00;
    idle(m, FRAME);
    check("cleared under blue", pairAt(m, 0, 10), 0x07);
    check("pixel 8 kept its red", pairAt(m, 8, 10), 0x04);

    /* the lease: two seconds of the Lisa's time on, the pair is black on white again */
    idle(m, (uint64_t)LISA_COLOUR_LEASE * 5093760u + 2 * FRAME);
    check("the lease ran out", m->colour_pair, LISA_COLOUR_DEFAULT);
    bits[30 * 90] = 0xff;
    idle(m, FRAME);
    check("drawn after the lease: black", pairAt(m, 0, 30), LISA_COLOUR_DEFAULT);
    check("blue stays where it was drawn", pairAt(m, 20, 20), 0x07);

    /* the pointer passes over the red pixel 8 of line 10: cleared, then put back, a small change each time */
    bits[10 * 90 + 1] = 0x00;
    bits[12 * 90 + 2] = 0x3c;               /* the pointer's own pixels, a line or two away */
    idle(m, FRAME);
    check("under the pointer: still red", pairAt(m, 8, 10), 0x04);
    check("the pointer's pixels: black on white", pairAt(m, 18, 12), LISA_COLOUR_DEFAULT);
    bits[10 * 90 + 1] = 0x80;
    bits[12 * 90 + 2] = 0x00;
    idle(m, FRAME);
    check("the pointer gone: red again", pairAt(m, 8, 10), 0x04);
    /* two places at once, far apart: the pointer's old place and its new */
    bits[10 * 90 + 1] = 0x00;
    bits[300 * 90 + 80] = 0xff;
    idle(m, FRAME);
    check("two small places: kept", pairAt(m, 8, 10), 0x04);
    bits[300 * 90 + 80] = 0x00;
    bits[10 * 90 + 1] = 0x80;
    idle(m, FRAME);
    /* three places: drawing, not the pointer */
    bits[10 * 90 + 1] = 0x00;
    bits[100 * 90 + 40] = 0xff;
    bits[300 * 90 + 80] = 0xff;
    idle(m, FRAME);
    check("three places: black on white", pairAt(m, 8, 10), LISA_COLOUR_DEFAULT);
    bits[100 * 90 + 40] = 0x00;
    bits[300 * 90 + 80] = 0x00;
    idle(m, FRAME);
    /* a line drawn across: drawing */
    check("blue on white again", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE)), 1);
    bits[40 * 90] = 0x01;
    check("and black on white", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("a blue pixel", pairAt(m, 7, 40), 0x07);
    memset(bits + 40 * 90, 0xff, 90);
    idle(m, FRAME);
    check("a pixel that stays black keeps its pair", pairAt(m, 7, 40), 0x07);
    check("the line drawn across it: black on white", pairAt(m, 100, 40), LISA_COLOUR_DEFAULT);
    memset(bits + 40 * 90, 0x00, 90);
    idle(m, FRAME);
    check("the line erased: black on white", pairAt(m, 7, 40), LISA_COLOUR_DEFAULT);

    /* a green background: pixels cleared take it */
    check("black on green", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_BLACK, LISA_COLOUR_GREEN)), 1);
    bits[30 * 90] = 0x0f;
    check("back to the default", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("cleared on green", pairAt(m, 0, 30), 0x61);
    check("the green background", (long)lisaColourOf((uint8_t)pairAt(m, 0, 30), 0), 0x1fb714);
    check("still black where it stayed black", pairAt(m, 7, 30), LISA_COLOUR_DEFAULT);

    /* the screen moved: the plane starts again */
    m->video.base = 0x3e;
    idle(m, FRAME);
    check("a moved screen: black on white", pairAt(m, 20, 20), LISA_COLOUR_DEFAULT);
    check("still in use", lisaColourPlane(m, 720, 364) != 0, 1);
    check("a plane of another size is not given", lisaColourPlane(m, 1024, 768) == 0, 1);

    /* a reset: black and white until a program sets a pair */
    count = lisaColourRow(m, 0);
    lisaReset(m);
    check("after a reset: no plane", pairAt(m, 0, 0), -1);
    check("the lines' counts moved", lisaColourRow(m, 0) != count, 1);
    check("still offered", m->colour_offered, 1);

    check("withdrawn", lisaSetColour(m, 0, 0), 1);
    check("not offered", m->colour_offered, 0);

    printf("%d checks, %d failed\n", checks, failures);
    return failures != 0;
}
