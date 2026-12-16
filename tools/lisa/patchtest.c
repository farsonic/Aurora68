/* SPDX-License-Identifier: MPL-2.0
 *
 * patchtest.c — checks lisa_patch.c: a patch is put in place whole, and one that is not a patch, is for another
 * size, is broken (an empty stretch, stretches out of order or overlapping, one past the image's end, a patch cut
 * short or with bytes left over) or expects bytes the image no longer holds changes nothing.
 *   patchtest                      the cases above, on a made-up image
 *   patchtest OLD NEW PATCH        also: PATCH (from aurora68.py's lisa_patch) on OLD gives NEW byte for byte,
 *                                  and on NEW it is refused (the image moved on)
 *
 * Backstory (16 December 2026): written with lisa_patch.c, the changed-blocks push that lets `aurora68.py lisa
 * put` change a file on a Pi with no room for a second copy of its ProFile (docs/28-lisa.md section 82).
 */
#include "lisa_patch.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

/* a patch of n stretches (offset, length) from old to new; its length */
static uint32_t make(uint8_t *patch, uint32_t size, const uint8_t *old, const uint8_t *new, const uint32_t *s, int n)
{
    uint32_t at = LISA_PATCH_HEAD;

    memcpy(patch, "A68P", 4);
    put32(patch + 4, size);
    put32(patch + 8, (uint32_t)n);
    for (int i = 0; i < n; i++) {
        put32(patch + at, s[2 * i]);
        put32(patch + at + 4, s[2 * i + 1]);
        memcpy(patch + at + 8, old + s[2 * i], s[2 * i + 1]);
        memcpy(patch + at + 8 + s[2 * i + 1], new + s[2 * i], s[2 * i + 1]);
        at += 8 + 2 * s[2 * i + 1];
    }
    return at;
}

static void expect(const char *what, enum LisaPatchResult got, enum LisaPatchResult want)
{
    if (got != want) {
        printf("FAIL %s: %s, not %s\n", what, lisaPatchSays(got), lisaPatchSays(want));
        failures++;
    } else {
        printf("ok   %s: %s\n", what, lisaPatchSays(got));
    }
}

static uint32_t touched_bytes;

static void touched(void *context, uint32_t offset, uint32_t length)
{
    (void)context;
    (void)offset;
    touched_bytes += length;
}

static uint8_t *load(const char *name, uint32_t *size)
{
    FILE *f = fopen(name, "rb");
    uint8_t *b;
    long n;

    if (f == 0 || fseek(f, 0, SEEK_END) != 0 || (n = ftell(f)) < 0 || fseek(f, 0, SEEK_SET) != 0 ||
        (b = malloc((size_t)n + 1)) == 0 || fread(b, 1, (size_t)n, f) != (size_t)n) {
        printf("FAIL cannot read %s\n", name);
        exit(1);
    }
    fclose(f);
    *size = (uint32_t)n;
    return b;
}

static void files(const char *old_name, const char *new_name, const char *patch_name)
{
    uint32_t old_size, new_size, patch_size, stretches = 0, changed = 0, where;
    uint8_t *old = load(old_name, &old_size), *new = load(new_name, &new_size), *patch = load(patch_name, &patch_size);
    enum LisaPatchResult r;

    expect("the new image, which the patch does not expect", lisaPatchCheck(patch, patch_size, new, new_size,
           &stretches, &changed, &where), new_size == old_size ? LISA_PATCH_MOVED_ON : LISA_PATCH_OTHER_SIZE);
    r = lisaPatchCheck(patch, patch_size, old, old_size, &stretches, &changed, &where);
    expect("the old image", r, LISA_PATCH_OK);
    if (r == LISA_PATCH_OK) {
        touched_bytes = 0;
        lisaPatchApply(patch, old, touched, 0);
        printf("%s: %u stretches, %u bytes changed, a patch of %u bytes for an image of %u\n", patch_name, stretches,
               changed, patch_size, old_size);
        if (old_size != new_size || memcmp(old, new, old_size) != 0 || touched_bytes != changed) {
            printf("FAIL the patched image is not the new one\n");
            failures++;
        } else {
            printf("ok   the patched image is the new one, byte for byte\n");
        }
    }
    free(old);
    free(new);
    free(patch);
}

int main(int argc, char **argv)
{
    enum { SIZE = 64 * 1024 };
    static uint8_t old[SIZE], new[SIZE], image[SIZE], patch[4 * SIZE];
    uint32_t stretches, changed, where, n;

    for (uint32_t i = 0; i < SIZE; i++) {
        old[i] = (uint8_t)(i * 7 + (i >> 9));
    }
    memcpy(new, old, SIZE);
    memset(new + 512, 0xA5, 1024);
    memset(new + 20000, 0x5A, 532);
    new[SIZE - 1] ^= 0xFF;

    {
        const uint32_t s[] = {512, 1024, 20000, 532, SIZE - 1, 1};

        n = make(patch, SIZE, old, new, s, 3);
        memcpy(image, old, SIZE);
        expect("three stretches, the last at the image's end", lisaPatchCheck(patch, n, image, SIZE, &stretches,
               &changed, &where), LISA_PATCH_OK);
        touched_bytes = 0;
        lisaPatchApply(patch, image, touched, 0);
        if (memcmp(image, new, SIZE) != 0 || stretches != 3 || changed != 1557 || touched_bytes != 1557) {
            printf("FAIL the patched image is not the new one (%u stretches, %u bytes)\n", stretches, changed);
            failures++;
        }
        expect("the same patch again, on the image it made", lisaPatchCheck(patch, n, image, SIZE, &stretches,
               &changed, &where), LISA_PATCH_MOVED_ON);
        expect("one byte short", lisaPatchCheck(patch, n - 1, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        expect("its head only", lisaPatchCheck(patch, LISA_PATCH_HEAD, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        expect("for an image a block longer", lisaPatchCheck(patch, n, old, SIZE - 512, &stretches, &changed, &where),
               LISA_PATCH_OTHER_SIZE);
        patch[0] = 'B';
        expect("not A68P", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where), LISA_PATCH_NOT_ONE);
        expect("shorter than a head", lisaPatchCheck(patch, 11, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_NOT_ONE);
    }
    {
        const uint32_t s[] = {20000, 532, 512, 1024};

        n = make(patch, SIZE, old, new, s, 2);
        expect("out of order", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where), LISA_PATCH_BROKEN);
    }
    {
        const uint32_t s[] = {512, 1024, 1000, 600};

        n = make(patch, SIZE, old, new, s, 2);
        expect("overlapping", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where), LISA_PATCH_BROKEN);
    }
    {
        const uint32_t s[] = {512, 0};

        n = make(patch, SIZE, old, new, s, 1);
        expect("an empty stretch", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
    }
    {
        const uint32_t s[] = {512, 1024};

        n = make(patch, SIZE, old, new, s, 1);
        put32(patch + LISA_PATCH_HEAD, SIZE - 10);      /* the stretch now runs past the end */
        expect("past the end", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where), LISA_PATCH_BROKEN);
        put32(patch + LISA_PATCH_HEAD, 0xFFFFFF00u);    /* and an offset that wraps a 32-bit sum */
        expect("an offset past 4 GB's wrap", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        put32(patch + LISA_PATCH_HEAD, 512);
        put32(patch + LISA_PATCH_HEAD + 4, 0x80000000u);    /* a length the patch cannot hold twice */
        expect("a length past the patch", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        put32(patch + LISA_PATCH_HEAD + 4, 1024);
        put32(patch + 8, 2);                            /* says two stretches, holds one */
        expect("a stretch missing", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        put32(patch + 8, 0);                            /* says none, holds one: bytes left over */
        expect("bytes left over", lisaPatchCheck(patch, n, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_BROKEN);
        memcpy(image, old, SIZE);
        image[600] ^= 1;
        put32(patch + 8, 1);
        expect("a byte the image no longer holds", lisaPatchCheck(patch, n, image, SIZE, &stretches, &changed, &where),
               LISA_PATCH_MOVED_ON);
        if (where != 512) {
            printf("FAIL the stretch refused is at %u, not 512\n", where);
            failures++;
        }
    }
    {
        memcpy(patch, "A68P", 4);
        put32(patch + 4, SIZE);
        put32(patch + 8, 0);
        expect("no stretches at all", lisaPatchCheck(patch, LISA_PATCH_HEAD, old, SIZE, &stretches, &changed, &where),
               LISA_PATCH_OK);
    }
    if (argc == 4) {
        files(argv[1], argv[2], argv[3]);
    } else if (argc != 1) {
        printf("patchtest [OLD NEW PATCH]\n");
        return 2;
    }
    printf("%s\n", failures == 0 ? "patchtest: ALL OK" : "patchtest: FAILED");
    return failures != 0;
}
