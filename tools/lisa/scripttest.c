/* SPDX-License-Identifier: MPL-2.0
 *
 * scripttest.c — the test of the script mode's blink rule (lisascript.c, lisaScriptBlinkSpot), on the host.
 *
 * Backstory (14 December 2026). The owner asked for the Lisa's software to be put on the disk the one-command
 * build makes. The Office System copies a tool when its icon's duplicate is dragged to the hard disk, and the
 * duplicate lies where that disk's window was last arranged, different for every disk; what marks it is that
 * it blinks. The script mode therefore learned to find what blinks, and this checks where it takes hold: in
 * the shape, in the topmost one, whatever stands beside it. The shapes here are rectangles of ours, not icons.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "lisascript.h"

static uint8_t before[90 * 364], after[90 * 364];
static int failures;

static void block(int x, int y, int w, int h)
{
    for (int row = y; row < y + h; row++) {
        for (int col = x; col < x + w; col++) {
            after[row * 90 + col / 8] ^= (uint8_t)(0x80 >> (col & 7));
        }
    }
}

static void fresh(void)
{
    for (int i = 0; i < 90 * 364; i++) {
        before[i] = (uint8_t)(i / 90 % 2 ? 0x55 : 0xaa);       /* a desktop's grey */
    }
    memcpy(after, before, sizeof(after));
}

static void check(const char *what, int want, int x0, int y0, int x1, int y1)
{
    int x = -1, y = -1;
    int got = lisaScriptBlinkSpot(before, after, &x, &y);

    if (got != want || (want && (x < x0 || x >= x1 || y < y0 || y >= y1))) {
        printf("FAILED: %s: %d at %d,%d, wanted %d within %d,%d to %d,%d\n", what, got, x, y, want, x0, y0, x1, y1);
        failures++;
    }
}

int main(void)
{
    fresh();
    check("nothing differs", 0, 0, 0, 0, 0);

    fresh();
    block(231, 206, 30, 28);
    check("one shape", 1, 231, 206, 261, 234);

    fresh();                                    /* four in two rows, as a tool's disk shows them */
    block(231, 206, 30, 28);
    block(345, 212, 38, 22);
    block(465, 206, 32, 28);
    block(358, 258, 28, 24);
    check("four shapes: the first of the top row", 1, 231, 206, 261, 234);

    fresh();                                    /* the higher one is on the right */
    block(231, 214, 30, 28);
    block(465, 206, 32, 28);
    check("the left one where both reach", 1, 231, 214, 261, 242);

    fresh();                                    /* a tab on top, the body below and wider: a folder's outline */
    block(350, 206, 12, 4);
    block(345, 210, 38, 20);
    check("a tab and a body", 1, 345, 210, 383, 230);

    fresh();
    block(600, 100, 20, 4);
    check("four rows high", 1, 600, 100, 620, 104);

    fresh();
    block(700, 350, 20, 14);
    check("in the corner", 1, 700, 350, 720, 364);

    fresh();                                    /* a disk's icon come to the desktop, its name under it and wider */
    block(645, 186, 26, 22);
    block(608, 211, 100, 9);
    check("an icon over its name", 1, 645, 186, 671, 208);

    if (failures) {
        printf("scripttest: %d FAILED\n", failures);
        return 1;
    }
    printf("scripttest: ALL OK\n");
    return 0;
}
