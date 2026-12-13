/* SPDX-License-Identifier: MPL-2.0
 *
 * sonytest.c — the Lisa Sony drive's tracks (emu68/src/lisa/lisa_sony.c) made from an image and decoded back.
 *
 * Backstory (13 December 2026): written with the drive. Each track is read bit by bit as the head would see it,
 * the image's copy of that track is wiped, the bits are written back as the controller would write them, and the
 * decoder must give the sectors and their tags back unchanged. Usage: sonytest [IMAGE] (DiskCopy 4.2 or bare
 * 400 KB; without one a pattern is used).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_sony.h"

static uint8_t file[900000];
static uint8_t orig_data[409600], orig_tags[9600];
static uint8_t bits[LISA_SONY_TRACK_BITS];

int main(int argc, char **argv)
{
    static struct LisaSony s;
    uint8_t *data, *tags;
    uint32_t size = 84 + 409600 + 9600;
    int t, fails = 0;

    if (argc > 1) {
        FILE *f = fopen(argv[1], "rb");

        if (!f) {
            perror(argv[1]);
            return 2;
        }
        size = (uint32_t)fread(file, 1, sizeof(file), f);
        fclose(f);
    } else {
        uint32_t i;

        file[0] = 4;
        memcpy(file + 1, "test", 4);
        file[65] = 0x06;                /* 409600 = 0x00064000 */
        file[66] = 0x40;
        file[71] = 0x80;                /* 9600 = 0x2580 */
        file[70] = 0x25;
        file[82] = 1;
        for (i = 84; i < size; i++) {
            file[i] = (uint8_t)(i * 7 + (i >> 9));
        }
    }
    if (!lisaSonyImage(file, size, &data, &tags) || !tags) {
        fprintf(stderr, "sonytest: not a DiskCopy 4.2 400 KB image with tags\n");
        return 2;
    }
    memcpy(orig_data, data, sizeof(orig_data));
    memcpy(orig_tags, tags, sizeof(orig_tags));
    lisaSonyInit(&s);
    lisaSonyInsert(&s, data, tags, 1);
    s.motor = 1;
    for (t = 0; t < LISA_SONY_TRACKS; t++) {
        uint32_t i, n;
        int first = lisaSonyFirstSector(t), count = lisaSonySectorsOnTrack(t);

        s.track = (uint8_t)t;
        lisaSonyBit(&s, 0);
        n = s.nbits;
        for (i = 0; i < n; i++) {
            bits[i] = (uint8_t)lisaSonyBit(&s, i + 12345u * n);
        }
        memset(data + first * 512, 0, (size_t)count * 512);
        memset(tags + first * 12, 0, (size_t)count * 12);
        for (i = 0; i < n; i++) {
            lisaSonyWriteBit(&s, i + 12345u * n, bits[i]);
        }
        lisaSonyFlush(&s);
        if (memcmp(data + first * 512, orig_data + first * 512, (size_t)count * 512) ||
            memcmp(tags + first * 12, orig_tags + first * 12, (size_t)count * 12)) {
            printf("track %d: sectors differ after the round trip\n", t);
            fails++;
        }
    }
    if (lisaSonyFirstSector(79) + lisaSonySectorsOnTrack(79) != LISA_SONY_SECTORS) {
        printf("geometry: %d sectors\n", lisaSonyFirstSector(79) + lisaSonySectorsOnTrack(79));
        fails++;
    }
    printf("sonytest: %s\n", fails ? "FAILED" : "ALL OK");
    return fails != 0;
}
