/* SPDX-License-Identifier: MPL-2.0
 *
 * sonytest.c — the Lisa Sony drive's tracks (emu68/src/lisa/lisa_sony.c) made from an image and decoded back.
 *
 * Backstory (13 December 2026): written with the drive. Each track is read bit by bit as the head would see it,
 * the image's copy of that track is wiped, the bits are written back as the controller would write them, and the
 * decoder must give the sectors and their tags back unchanged. Usage: sonytest [IMAGE] (DiskCopy 4.2 of 400 or
 * 800 KB; without one a pattern is used, once as a 400 KB and once as an 800 KB disk). Later the same day: both
 * sides of an 800 KB disk, and side 1 of a 400 KB one must read as unformatted.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_sony.h"

static uint8_t file[900000];
static uint8_t orig_data[819200], orig_tags[19200];
static uint8_t bits[LISA_SONY_TRACK_BITS];

static void pattern(uint32_t dsize)
{
    uint32_t tsize = dsize / 512 * 12, i;

    memset(file, 0, sizeof(file));
    file[0] = 4;
    memcpy(file + 1, "test", 4);
    for (i = 0; i < 4; i++) {
        file[64 + i] = (uint8_t)(dsize >> (24 - 8 * i));
        file[68 + i] = (uint8_t)(tsize >> (24 - 8 * i));
    }
    file[82] = 1;
    for (i = 84; i < 84 + dsize + tsize; i++) {
        file[i] = (uint8_t)(i * 7 + (i >> 9));
    }
}

static int run(uint32_t size)
{
    static struct LisaSony s;
    uint8_t *data, *tags;
    int t, head, sides, fails = 0;

    sides = lisaSonyImage(file, size, &data, &tags);
    if (!sides || !tags) {
        fprintf(stderr, "sonytest: not a DiskCopy 4.2 image of 400 or 800 KB with tags\n");
        return 2;
    }
    memcpy(orig_data, data, (size_t)sides * 409600);
    memcpy(orig_tags, tags, (size_t)sides * 9600);
    lisaSonyInit(&s);
    lisaSonyInsert(&s, data, tags, sides, 1);
    s.motor = 1;
    for (head = 0; head < 2; head++) {
        for (t = 0; t < LISA_SONY_TRACKS; t++) {
            uint32_t i, n, ones = 0;
            int count = lisaSonySectorsOnTrack(t);
            int first = sides == 2 ? 2 * lisaSonyFirstSector(t) + head * count : lisaSonyFirstSector(t);

            s.track = (uint8_t)t;
            s.sel = (uint8_t)head;
            lisaSonyBit(&s, 0);
            n = s.nbits;
            for (i = 0; i < n; i++) {
                bits[i] = (uint8_t)lisaSonyBit(&s, i + 12345u * n);
                ones += bits[i];
            }
            if (head >= sides) {
                if (ones) {
                    printf("side %d track %d: a 400 KB disk's side 1 has flux changes\n", head, t);
                    fails++;
                }
                continue;
            }
            memset(data + first * 512, 0, (size_t)count * 512);
            memset(tags + first * 12, 0, (size_t)count * 12);
            for (i = 0; i < n; i++) {
                lisaSonyWriteBit(&s, i + 12345u * n, bits[i]);
            }
            lisaSonyFlush(&s);
            if (memcmp(data + first * 512, orig_data + first * 512, (size_t)count * 512) ||
                memcmp(tags + first * 12, orig_tags + first * 12, (size_t)count * 12)) {
                printf("side %d track %d: sectors differ after the round trip\n", head, t);
                fails++;
            }
        }
    }
    if (memcmp(data, orig_data, (size_t)sides * 409600) || memcmp(tags, orig_tags, (size_t)sides * 9600)) {
        printf("%d KB: the image differs after all tracks\n", sides * 400);
        fails++;
    }
    return fails;
}

int main(int argc, char **argv)
{
    int fails = 0;

    if (argc > 1) {
        FILE *f = fopen(argv[1], "rb");
        uint32_t size;

        if (!f) {
            perror(argv[1]);
            return 2;
        }
        size = (uint32_t)fread(file, 1, sizeof(file), f);
        fclose(f);
        fails += run(size);
    } else {
        pattern(409600);
        fails += run(84 + 409600 + 9600);
        pattern(819200);
        fails += run(84 + 819200 + 19200);
    }
    if (lisaSonyFirstSector(79) + lisaSonySectorsOnTrack(79) != LISA_SONY_SECTORS) {
        printf("geometry: %d sectors\n", lisaSonyFirstSector(79) + lisaSonySectorsOnTrack(79));
        fails++;
    }
    printf("sonytest: %s\n", fails ? "FAILED" : "ALL OK");
    return fails != 0;
}
