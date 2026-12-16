/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_patch.h — a few changed stretches of a disk image, checked and put in place (docs/28-lisa.md, section 82).
 *
 * Backstory (16 December 2026). The owner pushed a rebuilt Aurora68 Terminal to the Lisa on a Pi 3 A+ with
 * `aurora68.py lisa put` and was told "404: this Lisa has no ProFile to replace (or no memory was kept for one
 * coming in)": with a 100 MB ProFile and 128 MB for the Lisa, the Pi had no room left for a second 100 MB copy
 * of the image to come in. They asked "Why can't we just delete and upload a new file to the lisa profile while it
 * is running ?", and to the answer that only the blocks that changed need to travel, "yes". Replacing one file
 * changes a few dozen blocks; aurora68.py compares the image it took from the Pi with the one it made, and sends
 * those stretches alone, each with the bytes it expects to find there, so a Pi whose image moved on meanwhile
 * changes nothing.
 *
 * The patch, all numbers big-endian:
 *   "A68P"; the image's size in bytes; the number of stretches; then each stretch: its offset in the image, its
 *   length, the bytes it holds now, the bytes it is to hold.
 * Stretches come in order of offset and do not overlap; none is empty. Every stretch is checked before any is
 * written, so a patch is put in whole or not at all.
 */
#ifndef LISA_PATCH_H
#define LISA_PATCH_H

#include <stdint.h>

#define LISA_PATCH_HEAD 12      /* "A68P", the image's size, the number of stretches */

enum LisaPatchResult {
    LISA_PATCH_OK = 0,
    LISA_PATCH_NOT_ONE,         /* not "A68P", or shorter than its head */
    LISA_PATCH_OTHER_SIZE,      /* made for an image of another size */
    LISA_PATCH_BROKEN,          /* a stretch empty, out of order or past the end, or the patch's length wrong */
    LISA_PATCH_MOVED_ON         /* the image no longer holds what a stretch expects: it changed since it was taken */
};

/* checks a patch against an image; with LISA_PATCH_OK, the number of stretches and of bytes they change */
enum LisaPatchResult lisaPatchCheck(const uint8_t *patch, uint32_t patch_bytes, const uint8_t *image,
                                    uint32_t image_bytes, uint32_t *stretches, uint32_t *changed,
                                    uint32_t *where);

/* puts a checked patch in place, calling touched (if any) for each stretch written */
void lisaPatchApply(const uint8_t *patch, uint8_t *image,
                    void (*touched)(void *context, uint32_t offset, uint32_t length), void *context);

/* a few words for each result, for a log or an answer */
const char *lisaPatchSays(enum LisaPatchResult result);

#endif
