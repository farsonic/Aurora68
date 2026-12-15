/* SPDX-License-Identifier: MPL-2.0
 *
 * mandcore.h - rows of the Mandelbrot set, a bit a pixel, for Aurora68's Mandelbrot tool on the Lisa
 * (a68mand.pas): the half the Pi's ARM runs (mandarm.c), and what lisarun runs in its place on a PC.
 *
 * Backstory (14 December 2026). The owner asked for a program to show the new CPU speeds off and for the
 * Lisa to reach the Pi's ARM as the Macintosh does. This is the same picture the tool's 68000 routine draws
 * (mandrow.asm), counted the same way, so the two can be timed against each other: the 68000 with 16-bit
 * sums, 12 bits after the point, this with double precision, which is why it can go on zooming where the
 * 68000 has to stop.
 *
 * Numbers come as the tool keeps them, 32 bits with 28 after the point. A pixel is black (1) when its point
 * stays inside after max_iter rounds, or left after an odd number of them: the bands of a one-bit picture.
 *
 * 15 December 2026, for the picture in colour (the owner: "might as well update the mandelbrot demo for colour"):
 * mandCounts gives a byte a pixel instead, 0 for a point still inside and otherwise 1 + the rounds it stayed,
 * taken modulo 254 (an even number, so a count's oddness is kept), as the 68000's M68Cnt does (mandrow.asm).
 */
#ifndef MANDCORE_H
#define MANDCORE_H
#include <stdint.h>

static void mandRows(uint8_t *dst, uint32_t width, uint32_t height, int32_t x0, int32_t y0, int32_t step,
                     uint32_t max_iter)
{
    const double unit = 1.0 / 268435456.0;

    for (uint32_t row = 0; row < height; row++) {
        double ci = (double)((int64_t)y0 + (int64_t)row * step) * unit;
        uint8_t bits = 0;

        for (uint32_t column = 0; column < width; column++) {
            double cr = (double)((int64_t)x0 + (int64_t)column * step) * unit;
            double zr = 0.0;
            double zi = 0.0;
            uint32_t n = 0;

            while (n < max_iter) {
                double rr = zr * zr;
                double ii = zi * zi;

                if (rr + ii >= 4.0) {
                    break;
                }
                zi = 2.0 * zr * zi + ci;
                zr = rr - ii + cr;
                n++;
            }
            bits = (uint8_t)(bits << 1 | (n == max_iter || (n & 1u)));
            if ((column & 7u) == 7u) {
                *dst++ = bits;
            }
        }
    }
}

/* the rounds the point (cr, ci) stays inside, max_iter when it never leaves */
static uint32_t mandRounds(double cr, double ci, uint32_t max_iter)
{
    double zr = 0.0;
    double zi = 0.0;
    uint32_t n = 0;

    while (n < max_iter) {
        double rr = zr * zr;
        double ii = zi * zi;

        if (rr + ii >= 4.0) {
            break;
        }
        zi = 2.0 * zr * zi + ci;
        zr = rr - ii + cr;
        n++;
    }
    return n;
}

static void mandCounts(uint8_t *dst, uint32_t width, uint32_t height, int32_t x0, int32_t y0, int32_t step,
                       uint32_t max_iter)
{
    const double unit = 1.0 / 268435456.0;

    for (uint32_t row = 0; row < height; row++) {
        double ci = (double)((int64_t)y0 + (int64_t)row * step) * unit;

        for (uint32_t column = 0; column < width; column++) {
            double cr = (double)((int64_t)x0 + (int64_t)column * step) * unit;
            uint32_t n = mandRounds(cr, ci, max_iter);

            *dst++ = n == max_iter ? 0 : (uint8_t)(1 + n % 254u);
        }
    }
}

#endif
