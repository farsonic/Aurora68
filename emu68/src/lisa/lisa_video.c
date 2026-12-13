/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_video.c — the video state ROM unrolled into a frame (lisa_video.h says what and why).
 */
#include "lisa_video.h"

#include <string.h>

static int fromRom(struct LisaVideo *video, const uint8_t *vsrom)
{
    uint32_t counter = 0, address = 0, n = 0, x = 0, y = 0;
    uint32_t max_x = 0, max_y = 0;

    for (;;) {
        uint8_t v = vsrom[counter | ((address & 0x100) ? 0x40 : 0) | ((address & 0x4000) ? 0x80 : 0)];
        uint32_t s = address & LISA_VS_ADDRESS;

        if (n >= LISA_VIDEO_MAX_STATES) {
            return -1;
        }
        if (v & 0x02) {
            s |= LISA_VS_VSYNC;
        }
        if (v & 0x40) {
            s |= LISA_VS_HSYNC;
        }
        if (v & 0x10) {
            s |= LISA_VS_CSYNC;
        }
        if (v & 0x04) {
            s |= LISA_VS_DISPLAY;
            if (x + 16 > max_x && (v & 0x02)) {
                max_x = x + 16;
            }
            if (y + 1 > max_y && (v & 0x02)) {
                max_y = y + 1;
            }
        }
        if (!(v & 0x20)) {
            s |= LISA_VS_VINT;
        }
        if (v & 0x80) {
            s |= LISA_VS_SERIAL;
        }
        s |= (uint32_t)(((address & 0x100) ? 1 : 0) | ((address & 0x4000) ? 2 : 0)) << LISA_VS_PAGE_SHIFT;
        video->state[n++] = s;
        if (v & 0x04) {
            address++;
        }
        if (v & 0x08) {
            break;
        }
        if (v & 0x01) {
            counter = 0;
            x = 0;
            y++;
        } else {
            counter = (counter + 1) & 0x3f;
            x += 16;
        }
    }
    video->count = n;
    video->width = (uint16_t)max_x;
    video->height = (uint16_t)max_y;
    return 0;
}

static void builtIn(struct LisaVideo *video)
{
    uint32_t n = 0, address = 0, line, col;

    for (line = 0; line < 371; line++) {
        for (col = 0; col < 56; col++) {
            uint32_t s = address & LISA_VS_ADDRESS;

            if (line < 364 && col < 45) {
                s |= LISA_VS_DISPLAY | LISA_VS_VSYNC;   /* VSYNC: the board's "not in vertical sync" */
                address++;
            }
            if (line >= 364) {
                s |= LISA_VS_VINT;
            }
            video->state[n++] = s;
        }
    }
    video->count = n;
    video->width = 720;
    video->height = 364;
}

/* one block: a circular stream whose only run of ones is the 8-bit sync */
static int validBlock(const uint8_t *bits)
{
    int i, start = -1, runs = 0;

    for (i = 0; i < LISA_SERIAL_BITS; i++) {
        if (!bits[i]) {
            start = i;
            break;
        }
    }
    if (start < 0) {
        return 0;
    }
    for (i = 1; i <= LISA_SERIAL_BITS; i++) {
        int j = (start + i) % LISA_SERIAL_BITS, len = 0;

        while (bits[j] && len < LISA_SERIAL_BITS) {
            len++;
            i++;
            j = (start + i) % LISA_SERIAL_BITS;
        }
        if (len >= 8) {
            if (len != 8) {
                return 0;
            }
            runs++;
        }
    }
    return runs == 1;
}

/* the VSROM's serial number: the first two pages, in frame order from the interrupt, whose first 56 bit 7s
 * form a block. Not yet checked against a real VSROM (docs/28-lisa.md). */
static int serialFromRom(struct LisaVideo *video, const uint8_t *vsrom)
{
    int order[4], found = 0, k, b;
    uint32_t i;

    for (i = 0; i < video->count && found < 4; i++) {
        uint32_t st = video->state[(video->vint_start + i) % video->count];
        int page = (int)((st & LISA_VS_PAGE) >> LISA_VS_PAGE_SHIFT), seen = 0;

        for (k = 0; k < found; k++) {
            seen |= order[k] == page;
        }
        if (!seen) {
            order[found++] = page;
        }
    }
    for (k = 0, b = 0; k < found && b < 2; k++) {
        uint8_t bits[LISA_SERIAL_BITS];

        for (i = 0; i < LISA_SERIAL_BITS; i++) {
            bits[i] = (vsrom[order[k] * 64 + i] >> 7) & 1;
        }
        if (validBlock(bits)) {
            memcpy(video->serial[b++], bits, sizeof(bits));
        }
    }
    return b == 2 ? 0 : -1;
}

static void putNibble(uint8_t *bits, int *at, unsigned n)
{
    int i;

    for (i = 3; i >= 0; i--) {
        bits[(*at)++] = (uint8_t)((n >> i) & 1);
    }
}

void lisaVideoSetSerial(struct LisaVideo *video, const uint8_t digits[20])
{
    /* decoded, each block is $0F $0F (the sync) and 12 nibbles; bytes 24-26 are three decimal digits equal
     * to the sum of bytes 0-23 and 27 less 60 (the two syncs). Byte 27 is 0 here. */
    unsigned sum = 0;
    int i, at, b;
    uint8_t nib[2][12];

    for (i = 0; i < 12; i++) {
        nib[0][i] = (uint8_t)(digits[i] % 10);
    }
    for (i = 0; i < 8; i++) {
        nib[1][i] = (uint8_t)(digits[12 + i] % 10);
    }
    for (i = 0; i < 12; i++) {
        sum += nib[0][i];
    }
    for (i = 0; i < 8; i++) {
        sum += nib[1][i];
    }
    nib[1][8] = (uint8_t)(sum / 100 % 10);
    nib[1][9] = (uint8_t)(sum / 10 % 10);
    nib[1][10] = (uint8_t)(sum % 10);
    nib[1][11] = 0;
    for (b = 0; b < 2; b++) {
        at = 0;
        for (i = 0; i < 8; i++) {
            video->serial[b][at++] = 1;
        }
        for (i = 0; i < 12; i++) {
            putNibble(video->serial[b], &at, nib[b][i]);
        }
    }
    video->serial_from_rom = 0;
}

int lisaVideoSerialRead(struct LisaVideo *video)
{
    uint32_t k = video->serial_reads++ % (2 * LISA_SERIAL_BITS);

    return video->serial[k / LISA_SERIAL_BITS][k % LISA_SERIAL_BITS];
}

int lisaVideoInit(struct LisaVideo *video, const uint8_t *vsrom)
{
    /* made up; the first digit of each block is below 8 and every digit is decimal, so no run of ones
     * but the sync reaches 8 bits */
    static const uint8_t made_up[20] = { 0, 2, 0, 1, 2, 2, 6, 0, 0, 0, 6, 8, 0, 0, 0, 0, 4, 2, 0, 0 };
    uint32_t i;

    memset(video, 0, sizeof(*video));
    if (!vsrom || fromRom(video, vsrom) != 0 || video->count < 1000) {
        builtIn(video);
    }
    /* the interrupt runs from its first state to the end of the frame */
    video->vint_start = video->count;
    for (i = 0; i < video->count; i++) {
        if (video->state[i] & LISA_VS_VINT) {
            video->vint_start = i;
            break;
        }
    }
    for (i = video->vint_start; i < video->count; i++) {
        video->state[i] |= LISA_VS_VINT;
    }
    lisaVideoSetSerial(video, made_up);
    if (vsrom && video->count >= 1000 && serialFromRom(video, vsrom) == 0) {
        video->serial_from_rom = 1;
    }
    video->base = 0x3f;
    video->next_vint = (uint64_t)video->vint_start * 4;
    return 0;
}

int lisaVideoAdvance(struct LisaVideo *video, uint64_t cycle)
{
    int fired = 0;
    uint64_t frame = (uint64_t)video->count * 4;

    while (cycle >= video->next_vint) {
        video->serial_reads = 0;
        if (!video->vtmsk) {
            video->pending = 1;
            fired = 1;
        }
        video->next_vint += frame;
    }
    return fired;
}

void lisaVideoMask(struct LisaVideo *video, int masked)
{
    video->vtmsk = (uint8_t)(masked ? 1 : 0);
    if (masked) {
        video->pending = 0;
    }
}
