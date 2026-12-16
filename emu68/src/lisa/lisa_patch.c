/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_patch.c — a few changed stretches of a disk image, checked and put in place (lisa_patch.h, docs/28-lisa.md
 * section 82).
 *
 * Backstory (16 December 2026): written so that `aurora68.py lisa put` can change a file on a 100 MB ProFile
 * on a Pi that has no room for a second copy of the image; lisa_patch.h says what a patch holds. Nothing here
 * knows the board, so tools/lisa/patchtest.c tries it on the host.
 */
#include "lisa_patch.h"

#include <string.h>

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

enum LisaPatchResult lisaPatchCheck(const uint8_t *patch, uint32_t patch_bytes, const uint8_t *image,
                                    uint32_t image_bytes, uint32_t *stretches, uint32_t *changed,
                                    uint32_t *where)
{
    uint32_t count, at = LISA_PATCH_HEAD, end = 0, total = 0;

    *where = 0;
    if (patch_bytes < LISA_PATCH_HEAD || memcmp(patch, "A68P", 4) != 0) {
        return LISA_PATCH_NOT_ONE;
    }
    if (be32(patch + 4) != image_bytes) {
        return LISA_PATCH_OTHER_SIZE;
    }
    count = be32(patch + 8);
    for (uint32_t i = 0; i < count; i++) {
        uint32_t offset, length;

        if (patch_bytes - at < 8) {
            return LISA_PATCH_BROKEN;
        }
        offset = be32(patch + at);
        length = be32(patch + at + 4);
        at += 8;
        *where = offset;
        /* in order, not empty, inside the image, and both copies of its bytes inside the patch */
        if (length == 0 || offset < end || offset > image_bytes || length > image_bytes - offset ||
            length > (patch_bytes - at) / 2) {
            return LISA_PATCH_BROKEN;
        }
        if (memcmp(image + offset, patch + at, length) != 0) {
            return LISA_PATCH_MOVED_ON;
        }
        at += 2 * length;
        end = offset + length;
        total += length;
    }
    if (at != patch_bytes) {
        return LISA_PATCH_BROKEN;
    }
    *stretches = count;
    *changed = total;
    return LISA_PATCH_OK;
}

void lisaPatchApply(const uint8_t *patch, uint8_t *image,
                    void (*touched)(void *context, uint32_t offset, uint32_t length), void *context)
{
    uint32_t count = be32(patch + 8), at = LISA_PATCH_HEAD;

    for (uint32_t i = 0; i < count; i++) {
        uint32_t offset = be32(patch + at), length = be32(patch + at + 4);

        memcpy(image + offset, patch + at + 8 + length, length);
        if (touched != 0) {
            touched(context, offset, length);
        }
        at += 8 + 2 * length;
    }
}

const char *lisaPatchSays(enum LisaPatchResult result)
{
    switch (result) {
    case LISA_PATCH_OK:
        return "put in place";
    case LISA_PATCH_NOT_ONE:
        return "not a patch (it starts A68P)";
    case LISA_PATCH_OTHER_SIZE:
        return "made for an image of another size";
    case LISA_PATCH_BROKEN:
        return "broken: a stretch is empty, out of order or past the end, or the patch's length is wrong";
    case LISA_PATCH_MOVED_ON:
        return "the image changed since it was taken: take it again and make the patch anew";
    }
    return "?";
}
