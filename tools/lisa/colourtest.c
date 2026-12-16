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
 * lease, a moved screen starting the plane again, a reset, the line counts and the colours. Level 9 (the same
 * day, "can we do more than 8 colours?"): codes 8 to 15, the wide pair of any two of 256 colours, the palette
 * register and its refusals, a palette change drawing every line again, a reset setting the palette back. The
 * mouse's boxes: two the size of a pointer keep their pairs, three do not; under the default pair a change
 * larger than a pointer takes each of its lines from the first change to the last, under another pair only
 * what changed.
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

/* level 9: the wide pair, D1.W */
static long setWide(struct LisaMachine *m, unsigned value)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_COLOURS, 0x323c, (uint16_t)value, 0x71a6 };

    return runFor(m, code, 5, 2000);
}

/* level 10: the pointer hidden, D1.W */
static long setHidden(struct LisaMachine *m, unsigned value)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_COLOUR_HIDDEN, 0x323c, (uint16_t)value, 0x71a6 };

    return runFor(m, code, 5, 2000);
}

/* level 11: colour switched on (1) or off (0), D1.W */
static long setOn(struct LisaMachine *m, unsigned value)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_COLOUR_ON, 0x323c, (uint16_t)value, 0x71a6 };

    return runFor(m, code, 5, 2000);
}

/* level 9: a colour of the palette, D1.L (MOVE.L #value,D1) */
static long setPalette(struct LisaMachine *m, uint32_t value)
{
    const uint16_t code[] = { 0x303c, 0x8000 | LISA_CALL_PALETTE, 0x223c, (uint16_t)(value >> 16), (uint16_t)value,
                              0x71a6 };

    return runFor(m, code, 6, 2000);
}

static long rgbOf(struct LisaMachine *m, uint16_t pair, int bit)
{
    return (long)lisaColourOf(lisaColourPalette(m), pair, bit);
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
    const uint16_t *plane = lisaColourPlane(m, 720, 364);

    return plane != 0 ? plane[y * 720 + x] : -1;
}

/* 15 December 2026: in the box x0, y0, w by h, the black dots without the pair (or, plain, the dots not plain) */
static long notPair(struct LisaMachine *m, int x0, int y0, int w, int h, long pair)
{
    const uint8_t *bits = screenBits(m);
    long wrong = 0;

    for (int y = y0; y < y0 + h; y++) {
        for (int x = x0; x < x0 + w; x++) {
            int black = (bits[y * 90 + x / 8] >> (7 - x % 8)) & 1;

            if ((black || pair == LISA_COLOUR_PLAIN) && pairAt(m, x, y) != pair) {
                wrong++;
            }
        }
    }
    return wrong;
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

    check("level 11", readRegister(m, LISA_CALL_VERSION_LEVEL), 11);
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
    check("level 9: 256 colours", readRegister(m, LISA_CALL_COLOURS), 256);
    check("a third nibble: not taken", setPair(m, 0x0104), 0);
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
    check("red shows for a black pixel", rgbOf(m, 0x04, 1), 0xdd0806);
    check("white for a white one", rgbOf(m, 0x04, 0), 0xffffff);
    check("blue background", rgbOf(m, LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_BLUE), 0), 0x0000d4);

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
    /* later the same day: under the default pair, a change larger than a pointer takes its lines from the first
     * change to the last (at first its whole box), so a window or a menu drawn over colours is black and white
     * where its black meets black too */
    check("a pixel that stays black, under a line drawn across: black on white", pairAt(m, 7, 40),
          LISA_COLOUR_DEFAULT);
    check("the line drawn across it: black on white", pairAt(m, 100, 40), LISA_COLOUR_DEFAULT);
    memset(bits + 40 * 90, 0x00, 90);
    idle(m, FRAME);
    check("the line erased: black on white", pairAt(m, 7, 40), LISA_COLOUR_DEFAULT);
    /* under another pair only what changes takes it */
    check("blue on white once more", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE)), 1);
    bits[42 * 90] = 0x01;
    check("red on white", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_RED, LISA_COLOUR_WHITE)), 1);
    memset(bits + 42 * 90, 0xff, 90);
    check("and black on white again", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("drawn across in red, a pixel that stays black keeps blue", pairAt(m, 7, 42), 0x07);
    check("the red line", pairAt(m, 100, 42), 0x04);
    memset(bits + 42 * 90, 0x00, 90);
    idle(m, FRAME);
    /* a shape that is not a rectangle, erased in black on white over red: only its own lines' extent, so the
     * red around it in its box stays (the Colours tool's rings) */
    check("red for a block", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_RED, LISA_COLOUR_WHITE)), 1);
    for (int y = 50; y < 66; y++) {
        memset(bits + y * 90, 0xff, 8);
    }
    check("and the default for a diamond", setPair(m, LISA_COLOUR_DEFAULT), 1);
    for (int y = 50; y < 66; y++) {
        int w = 2 * (y - 50 < 65 - y ? y - 50 : 65 - y) + 1;

        for (int x = 32 - w; x <= 32 + w; x++) {
            bits[y * 90 + x / 8] &= (uint8_t)~(0x80u >> (x % 8));
        }
    }
    idle(m, FRAME);
    check("the diamond erased: black on white", pairAt(m, 32, 57), LISA_COLOUR_DEFAULT);
    check("in its box, beside its second line: still red", pairAt(m, 20, 51), 0x04);
    check("in its box, beside its third line: still red", pairAt(m, 45, 52), 0x04);
    check("outside its box: still red", pairAt(m, 2, 51), 0x04);
    for (int y = 50; y < 66; y++) {
        memset(bits + y * 90, 0x00, 8);
    }
    idle(m, FRAME);

    /* a green background: pixels cleared take it */
    check("black on green", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_BLACK, LISA_COLOUR_GREEN)), 1);
    bits[30 * 90] = 0x0f;
    check("back to the default", setPair(m, LISA_COLOUR_DEFAULT), 1);
    check("cleared on green", pairAt(m, 0, 30), LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_GREEN));
    check("the green background", rgbOf(m, (uint16_t)pairAt(m, 0, 30), 0), 0x1fb714);
    check("still black where it stayed black", pairAt(m, 7, 30), LISA_COLOUR_DEFAULT);

    /* the screen moved: the plane starts again */
    m->video.base = 0x3e;
    idle(m, FRAME);
    check("a moved screen: black on white", pairAt(m, 20, 20), LISA_COLOUR_DEFAULT);
    check("still in use", lisaColourPlane(m, 720, 364) != 0, 1);
    check("a plane of another size is not given", lisaColourPlane(m, 1024, 768) == 0, 1);

    /* level 9: codes 8 to 15 in the nibbles, the wide pair, the palette */
    bits = screenBits(m);
    check("orange on purple, in nibbles", setPair(m, LISA_COLOUR_PAIR(LISA_COLOUR_ORANGE, LISA_COLOUR_PURPLE)), 1);
    bits[50 * 90] = 0xf0;
    check("a wide pair", setWide(m, LISA_COLOUR_WIDE(200, 17)), 1);
    check("the nibbles made wide", pairAt(m, 0, 50), LISA_COLOUR_WIDE(LISA_COLOUR_ORANGE, LISA_COLOUR_PURPLE));
    check("orange", rgbOf(m, (uint16_t)pairAt(m, 0, 50), 1), 0xff6403);
    check("purple", rgbOf(m, (uint16_t)pairAt(m, 0, 50), 0), 0x4600a5);
    bits[51 * 90] = 0xff;
    check("white cannot be set", setPalette(m, 0), 0);
    check("white on white is a pair", setWide(m, LISA_COLOUR_WIDE(0, 0)), 1);
    check("the wide pair stamped", pairAt(m, 3, 51), LISA_COLOUR_WIDE(200, 17));
    check("the cube's colour 200 (5, 0, 4)", rgbOf(m, LISA_COLOUR_WIDE(200, 17), 1), 0xff00cc);
    check("the cube's colour 17", rgbOf(m, LISA_COLOUR_WIDE(200, 17), 0), 0x000033);
    check("a grey", rgbOf(m, LISA_COLOUR_WIDE(255, 0), 1), 0xeeeeee);
    check("dark grey", rgbOf(m, LISA_COLOUR_WIDE(LISA_COLOUR_DARK_GREY, 0), 1), 0x404040);
    check("one colour both ways", rgbOf(m, LISA_COLOUR_WIDE(4, 4), 0), rgbOf(m, LISA_COLOUR_WIDE(4, 4), 1));
    count = lisaColourRow(m, 300);
    check("colour 200 set", setPalette(m, 200u << 24 | 0x123456u), 1);
    check("is so", rgbOf(m, LISA_COLOUR_WIDE(200, 17), 1), 0x123456);
    check("every line drawn again", lisaColourRow(m, 300) != count, 1);
    count = lisaColourRow(m, 300);
    check("set again the same", setPalette(m, 200u << 24 | 0x123456u), 1);
    check("draws nothing again", lisaColourRow(m, 300) == count, 1);
    check("LisaGraf's colours stay", setPalette(m, 7u << 24 | 0x123456u), 0);
    check("blue is blue", rgbOf(m, LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, 0), 1), 0x0000d4);
    check("colour 8 may change", setPalette(m, 8u << 24 | 0xabcdefu), 1);
    check("back to the default", setWide(m, LISA_COLOUR_PLAIN), 1);

    /* the mouse moving: changes in boxes the size of a pointer keep their pairs, two of them (the pointer's old
     * place and its new), but three are drawing and take the pair (a window dragged, later the same day) */
    bits = screenBits(m);
    check("red on white, wide", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_RED, LISA_COLOUR_WHITE)), 1);
    for (int y = 200; y < 210; y++) {
        memset(bits + y * 90 + 20, 0xff, 10);
    }
    check("plain", setWide(m, LISA_COLOUR_PLAIN), 1);
    check("a red block", pairAt(m, 200, 205), LISA_COLOUR_WIDE(LISA_COLOUR_RED, LISA_COLOUR_WHITE));
    check("green on white", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_GREEN, LISA_COLOUR_WHITE)), 1);
    m->cops.mouse_reports++;
    bits[201 * 90 + 21] = 0x00;
    bits[206 * 90 + 27] = 0x00;
    check("plain again", setWide(m, LISA_COLOUR_PLAIN), 1);
    check("the mouse moved, two small places: kept", pairAt(m, 168, 201),
          LISA_COLOUR_WIDE(LISA_COLOUR_RED, LISA_COLOUR_WHITE));
    check("and the other", pairAt(m, 216, 206), LISA_COLOUR_WIDE(LISA_COLOUR_RED, LISA_COLOUR_WHITE));
    check("green on white again", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_GREEN, LISA_COLOUR_WHITE)), 1);
    m->cops.mouse_reports++;
    bits[201 * 90 + 21] = 0xff;
    bits[204 * 90 + 24] = 0x00;
    bits[207 * 90 + 28] = 0x00;
    check("and plain", setWide(m, LISA_COLOUR_PLAIN), 1);
    check("three small places: green", pairAt(m, 168, 201), LISA_COLOUR_WIDE(LISA_COLOUR_GREEN, LISA_COLOUR_WHITE));
    check("all three", pairAt(m, 224, 207), LISA_COLOUR_WIDE(LISA_COLOUR_GREEN, LISA_COLOUR_WHITE));
    check("the rest of the block red", pairAt(m, 200, 205), LISA_COLOUR_WIDE(LISA_COLOUR_RED, LISA_COLOUR_WHITE));

    /* level 10: a program that has hidden the pointer says so, and two small changes while the mouse moves take
     * the pair (a desktop icon's colour layer drawn just after it was dropped) */
    check("offered", readRegister(m, LISA_CALL_COLOUR_HIDDEN), 1);
    check("not under the default pair", setHidden(m, 1), 0);
    check("blue on white", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE)), 1);
    check("the pointer hidden", setHidden(m, 1), 1);
    check("not a value past 1", setHidden(m, 2), 0);
    m->cops.mouse_reports++;
    bits[201 * 90 + 21] = 0x00;
    bits[206 * 90 + 27] = 0xff;
    check("blue on white again", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE)), 1);
    check("hidden still", m->colour_hidden, 1);
    check("plain, and the pointer shown", setWide(m, LISA_COLOUR_PLAIN), 1);
    check("hidden ends with the default pair", m->colour_hidden, 0);
    check("the mouse moved, the pointer hidden: blue", pairAt(m, 168, 201),
          LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE));
    check("and the other place", pairAt(m, 216, 206), LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE));
    check("cyan on white", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_CYAN, LISA_COLOUR_WHITE)), 1);
    m->cops.mouse_reports++;
    bits[201 * 90 + 21] = 0xff;
    check("plain once more", setWide(m, LISA_COLOUR_PLAIN), 1);
    check("not said: the old rule, kept", pairAt(m, 168, 201), LISA_COLOUR_WIDE(LISA_COLOUR_BLUE, LISA_COLOUR_WHITE));
    check("green on white, hidden, and ended", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_GREEN, LISA_COLOUR_WHITE)), 1);
    check("hidden", setHidden(m, 1), 1);
    check("ended sooner", setHidden(m, 0), 1);
    check("not hidden", m->colour_hidden, 0);
    check("back to plain", setWide(m, LISA_COLOUR_PLAIN), 1);

    /* 15 December 2026: what covers colour keeps it (a menu pulled down over a window, put back after), and a
     * window dragged takes its colours along (the bits moved, and the box the move left goes plain) */
    {
        static uint8_t saved[48][10];
        uint32_t seed = 12345;

        bits = screenBits(m);
        check("magenta on white", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 1);
        for (int y = 250; y < 298; y++) {
            for (int i = 10; i < 20; i++) {
                seed = seed * 1103515245u + 12345u;
                bits[y * 90 + i] = (uint8_t)(seed >> 16);
                saved[y - 250][i - 10] = bits[y * 90 + i];
            }
        }
        check("plain for the menu", setWide(m, LISA_COLOUR_PLAIN), 1);
        check("a magenta block", notPair(m, 80, 250, 80, 48, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 0);
        m->cops.mouse_down = 1;     /* a menu is pulled down with the button held */
        for (int y = 240; y < 300; y++) {
            memset(bits + y * 90 + 8, y == 240 || y == 299 ? 0xff : 0x00, 14);
            bits[y * 90 + 8] |= 0x80;
            bits[y * 90 + 21] |= 0x01;
        }
        idle(m, 3 * FRAME);
        check("under the menu: plain", notPair(m, 64, 240, 112, 60, LISA_COLOUR_PLAIN), 0);
        m->cops.mouse_down = 0;
        for (int y = 240; y < 300; y++) {
            memset(bits + y * 90 + 8, 0, 14);
            if (y >= 250 && y < 298) {
                memcpy(bits + y * 90 + 10, saved[y - 250], 10);
            }
        }
        idle(m, 3 * FRAME);
        check("the menu gone: magenta back", notPair(m, 80, 250, 80, 48, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 0);
        check("round it plain", notPair(m, 64, 240, 16, 60, LISA_COLOUR_PLAIN), 0);

        /* the same picture erased and drawn again in black and white, the button up: no put-back, plain */
        for (int y = 250; y < 298; y++) {
            memset(bits + y * 90 + 10, 0, 10);
        }
        idle(m, 3 * FRAME);
        for (int y = 250; y < 298; y++) {
            memcpy(bits + y * 90 + 10, saved[y - 250], 10);
        }
        idle(m, 3 * FRAME);
        check("drawn again plain: plain", notPair(m, 80, 250, 80, 48, LISA_COLOUR_PLAIN), 0);
        check("magenta once more", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 1);
        for (int y = 250; y < 298; y++) {
            memset(bits + y * 90 + 10, 0, 10);
        }
        idle(m, FRAME);
        for (int y = 250; y < 298; y++) {
            memcpy(bits + y * 90 + 10, saved[y - 250], 10);
        }
        check("plain to move it", setWide(m, LISA_COLOUR_PLAIN), 1);
        check("magenta again", notPair(m, 80, 250, 80, 48, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 0);

        /* the block dragged 40 dots right and 20 down */
        for (int y = 250; y < 298; y++) {
            memset(bits + y * 90 + 10, 0, 10);
        }
        for (int y = 270; y < 318; y++) {
            memcpy(bits + y * 90 + 15, saved[y - 270], 10);
        }
        idle(m, 3 * FRAME);
        check("moved: magenta at its new place", notPair(m, 120, 270, 80, 48, LISA_COLOUR_WIDE(LISA_COLOUR_MAGENTA, LISA_COLOUR_WHITE)), 0);
        check("where it was: plain", notPair(m, 80, 250, 40, 20, LISA_COLOUR_PLAIN), 0);
        for (int y = 270; y < 318; y++) {
            memset(bits + y * 90 + 15, 0, 10);
        }
        idle(m, 3 * FRAME);
    }

    /* 16 December 2026: the owner, "Moving a window caused this ... Left rem[n]ants behind". A window whose
     * top rows are white in its colour (the Clock's face), dragged with the button held: what it leaves goes
     * black and white once the move is over, the white rows too, which the window underneath does not change */
    {
        static uint8_t saved[48][10];
        uint32_t seed = 777;

        bits = screenBits(m);
        check("cream: a pair", setWide(m, LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_YELLOW)), 1);
        for (int y = 120; y < 168; y++) {
            memset(bits + y * 90 + 50, 0xff, 10);       /* black first, so that its white is drawn in the pair */
        }
        idle(m, FRAME);
        for (int y = 120; y < 168; y++) {
            for (int i = 50; i < 60; i++) {
                seed = seed * 1103515245u + 12345u;
                bits[y * 90 + i] = y < 132 ? 0x00 : (uint8_t)(seed >> 16);
                saved[y - 120][i - 50] = bits[y * 90 + i];
            }
        }
        check("plain again", setWide(m, LISA_COLOUR_PLAIN), 1);
        check("its white rows in the pair", pairAt(m, 410, 125), LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_YELLOW));
        m->cops.mouse_down = 1;
        idle(m, FRAME);
        m->cops.mouse_down = 0;
        for (int y = 120; y < 168; y++) {           /* moved 40 right and 20 down; white where it was */
            memset(bits + y * 90 + 50, 0, 10);
        }
        for (int y = 140; y < 188; y++) {
            memcpy(bits + y * 90 + 55, saved[y - 140], 10);
        }
        idle(m, 3 * FRAME);
        check("moved: its white rows in the pair", pairAt(m, 450, 145), LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_YELLOW));
        idle(m, 40 * FRAME);
        check("the move over: where it was, plain", notPair(m, 400, 120, 40, 20, LISA_COLOUR_PLAIN), 0);
        check("its white top rows there too", notPair(m, 440, 120, 40, 12, LISA_COLOUR_PLAIN), 0);
        check("still in its pair where it went", notPair(m, 440, 140, 80, 48, LISA_COLOUR_WIDE(LISA_COLOUR_BLACK, LISA_COLOUR_YELLOW)), 0);
        for (int y = 140; y < 188; y++) {
            memset(bits + y * 90 + 55, 0, 10);
        }
        idle(m, 3 * FRAME);
    }

    /* 16 December 2026, level 11: the owner asked, of the Aurora68 tool, for "the ability to disable colour also".
     * Switched off, the plane goes and every line is drawn again; the colour calls are still taken, and change
     * nothing; switched on again, the next pair starts the plane. */
    check("level 11: colour on", readRegister(m, LISA_CALL_COLOUR_ON), 1);
    check("the plane in use", pairAt(m, 0, 0) != -1, 1);
    count = lisaColourRow(m, 0);
    check("switched off", setOn(m, 0), 1);
    check("reads 2 when off", readRegister(m, LISA_CALL_COLOUR_ON), 2);
    check("off: no plane", pairAt(m, 0, 0), -1);
    check("off: every line drawn again", lisaColourRow(m, 0) != count, 1);
    check("off: still offered to programs", readRegister(m, LISA_CALL_COLOUR), 1);
    check("off: a pair still taken", setWide(m, LISA_COLOUR_WIDE(9, 1)), 1);
    check("off: the pointer hidden, taken", setHidden(m, 1), 1);
    idle(m, 3 * LISA_CPU_HZ / 60);
    check("off: and no plane after them", pairAt(m, 0, 0), -1);
    check("only 0 or 1", setOn(m, 2), 0);
    check("switched on", setOn(m, 1), 1);
    check("reads 1 again", readRegister(m, LISA_CALL_COLOUR_ON), 1);
    check("on: no plane until a pair", pairAt(m, 0, 0), -1);
    check("on: a pair taken", setWide(m, LISA_COLOUR_WIDE(9, 1)), 1);
    check("on: the plane again", pairAt(m, 0, 0) != -1, 1);
    check("on: the default pair", setWide(m, LISA_COLOUR_PLAIN), 1);

    /* a reset: black and white until a program sets a pair */
    count = lisaColourRow(m, 0);
    lisaReset(m);
    check("after a reset: no plane", pairAt(m, 0, 0), -1);
    check("the lines' counts moved", lisaColourRow(m, 0) != count, 1);
    check("still offered", m->colour_offered, 1);
    check("colour 200 set back", rgbOf(m, LISA_COLOUR_WIDE(200, 8), 1), 0xff00cc);
    check("colour 8 set back", rgbOf(m, LISA_COLOUR_WIDE(200, 8), 0), 0xff6403);

    /* level 11: switched off, it stays off through a reset (the owner's choice); no code runs after a reset
     * here, so the switch is set as the call would set it */
    m->colour_off = 1;
    lisaReset(m);
    check("still off after it", m->colour_off, 1);

    check("withdrawn", lisaSetColour(m, 0, 0), 1);
    check("not offered", m->colour_offered, 0);

    printf("%d checks, %d failed\n", checks, failures);
    return failures != 0;
}
