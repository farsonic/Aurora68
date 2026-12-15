/* SPDX-License-Identifier: MPL-2.0
 *
 * mandarm.c - the ARM half of Aurora68's Mandelbrot tool on the Lisa: an image for native calls
 * (sdk/native/a68arm.h, emu68/src/lisa/lisa_board.h), carried inside the Lisa program as data.
 *
 * Backstory (14 December 2026): the owner asked for the Pi's ARM to be reachable from the Lisa as it is from
 * the Macintosh, and for something to show the speed with. Selector 1 draws rows of the set into the Lisa
 * program's own buffer (mandcore.h).
 *
 *   selector 1: a[0] the buffer's address in the Lisa program, a[1] the width in pixels (a multiple of 8) in
 *   the low word and the rows in the high word, a[2] and a[3] the first pixel's point, a[4] the step, a[5] the
 *   most rounds. The answer is 0.
 *
 *   selector 2 (15 December 2026, the picture in colour): the same, a byte a pixel (mandCounts): the buffer is
 *   width times rows bytes and the width need not be a multiple of 8.
 */
#include "a68arm.h"
#include "mandcore.h"

A68_MAIN(env, sel, a)
{
    if (sel == 1) {
        uint32_t width = a[1] & 0xffffu;
        uint32_t height = a[1] >> 16;
        uint8_t *dst;

        if (width == 0 || (width & 7u) != 0 || height == 0) {
            return A68_BAD_ADDRESS;
        }
        dst = a68_mac(env, a[0], width / 8 * height);
        if (dst == 0) {
            return A68_BAD_ADDRESS;
        }
        mandRows(dst, width, height, (int32_t)a[2], (int32_t)a[3], (int32_t)a[4], a[5]);
        return 0;
    }
    if (sel == 2) {
        uint32_t width = a[1] & 0xffffu;
        uint32_t height = a[1] >> 16;
        uint8_t *dst;

        if (width == 0 || height == 0) {
            return A68_BAD_ADDRESS;
        }
        dst = a68_mac(env, a[0], width * height);
        if (dst == 0) {
            return A68_BAD_ADDRESS;
        }
        mandCounts(dst, width, height, (int32_t)a[2], (int32_t)a[3], (int32_t)a[4], a[5]);
        return 0;
    }
    return A68_BAD_SELECTOR;
}
