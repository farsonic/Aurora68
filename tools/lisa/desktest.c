/* SPDX-License-Identifier: MPL-2.0
 *
 * desktest.c — the test of the larger screen's four words in I/O space (emu68/src/lisa/lisa_board.h,
 * lisaSetDesktop), on the host.
 *
 * Backstory (14 December 2026). The owner: "Let's try the larger desktop". The Lisa's video shows 720 by 364,
 * so the larger screen is Aurora68's own: the machine offers a size, and a Lisa OS built to ask
 * (tools/lisa/edits/desktop.edits) says where in memory it has put such a screen and switches it on. The first
 * Lisa OS that drew on one restarted the Lisa before its desktop was up, because its screen ended where the
 * memory mapped for it ended, and LisaGraf reads a few bytes on; so the largest screen offered is a page short
 * of what an MMU segment holds, and that limit is one of the things checked here, with what is refused, what
 * the words read, and when the machine goes back to the Lisa's own screen by itself. No Lisa OS runs here: the
 * words are read and written as its kernel does it, through the 68000's bus, with segment 126 made I/O space
 * by hand as the boot ROM leaves it.
 *
 * 16 December 2026. The owner: "1920x1080". A screen of 1920 by 720 with the Lisa's pixels, which a 1080-line
 * monitor shows whole, is more than one segment can map. Its first part is seen at the top of segment 124, past
 * that segment's own limit (lisaMmuSetBelow); the second half of this test checks that mapping in every context,
 * what stays a bus error, and that it goes with the screen.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_board.h"

unsigned int m68k_read_memory_8(unsigned int address);
unsigned int m68k_read_memory_16(unsigned int address);
void m68k_write_memory_16(unsigned int address, unsigned int value);

#define WORD_WIDTH 0xfce0e8u
#define WORD_HEIGHT 0xfce0eau
#define WORD_PLACE 0xfce0ecu
#define WORD_ON 0xfce0eeu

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

/* out of setup mode, with segment 126 of the supervisor's context the I/O space: where Lisa OS finds it */
static void ioSpace(struct LisaMachine *m)
{
    struct LisaSegment *s = &m->mmu.segment[0][126];

    m->mmu.setup = 0;
    s->base = 0;
    s->wrap = 0x1fffff;
    s->first_page = 0;
    s->last_page = 255;
    s->kind = LISA_SEG_IO;
    s->writable = 1;
}

static void checkScreen(const char *what, const struct LisaMachine *m, long wide, long high, long offset, long tall)
{
    char text[96];
    int w = 0;
    int h = 0;
    const uint8_t *p = lisaScreen(m, &w, &h);

    snprintf(text, sizeof(text), "%s: the screen's width", what);
    check(text, w, wide);
    snprintf(text, sizeof(text), "%s: the screen's height", what);
    check(text, h, high);
    if (offset >= 0) {
        snprintf(text, sizeof(text), "%s: the screen's place in RAM", what);
        check(text, (long)(p - m->ram), offset);
    }
    snprintf(text, sizeof(text), "%s: the pixels' shape", what);
    check(text, lisaScreenTall(m), tall);
}

int main(void)
{
    static struct LisaMachine m;
    static uint8_t rom[16384];
    uint8_t *ram = calloc(1, LISA_RAM_MAX);
    static const struct {
        unsigned wide, high;
        int taken;
    } sizes[] = {
        {720, 364, 0},          /* the Lisa's own is no larger screen */
        {736, 365, 1},          /* the smallest */
        {1000, 768, 0},         /* not whole words across */
        {1024, 364, 0},
        {1024, 768, 1},         /* 98,304 bytes */
        {1024, 512, 1},
        {1280, 800, 1},         /* 128,000 */
        {1280, 812, 1},         /* 129,920 */
        {1280, 813, 1},         /* 130,080: past one segment, so across two */
        {1440, 720, 1},         /* 129,600 */
        {2048, 508, 1},         /* 130,048: the most in one segment */
        {2048, 512, 1},
        {1920, 720, 1},         /* 172,800 */
        {2048, 764, 1},         /* 195,584: the most */
        {2048, 765, 0},
        {1920, 1080, 0},        /* 259,200 */
        {2064, 400, 0},
        {1024, 1537, 0},
        {704, 1536, 0},
    };

    if (ram == 0) {
        return 1;
    }
    rom[0] = 0x00;              /* a stack and a start for the reset, nothing more */
    rom[2] = 0x04;
    rom[7] = 0x08;
    lisaInit(&m, ram, rom, 0, 0);
    lisaReset(&m);
    ioSpace(&m);

    /* nothing on offer: the words read nothing, and switching on does nothing */
    check("no offer: the width", m68k_read_memory_16(WORD_WIDTH), 0);
    check("no offer: the height", m68k_read_memory_16(WORD_HEIGHT), 0);
    m68k_write_memory_16(WORD_PLACE, 40);
    m68k_write_memory_16(WORD_ON, 1);
    check("no offer: on", m68k_read_memory_16(WORD_ON), 0);
    checkScreen("no offer", &m, 720, 364, -1, 1);

    /* what is offered and what is not */
    for (unsigned i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
        char text[64];

        snprintf(text, sizeof(text), "%u by %u offered", sizes[i].wide, sizes[i].high);
        check(text, lisaSetDesktop(&m, sizes[i].wide, sizes[i].high, 0), sizes[i].taken);
    }
    check("the most is the constant", LISA_DESKTOP_MAX_BYTES, 2048 / 8 * 764);
    check("the offer withdrawn", lisaSetDesktop(&m, 0, 0, 0), 1);
    check("withdrawn: the width", m68k_read_memory_16(WORD_WIDTH), 0);

    /* an offer of square pixels, taken as the kernel takes it */
    check("1024 by 768", lisaSetDesktop(&m, 1024, 768, 0), 1);
    check("the width", m68k_read_memory_16(WORD_WIDTH), 1024);
    check("the height", m68k_read_memory_16(WORD_HEIGHT), 768);
    check("square pixels", m68k_read_memory_16(WORD_PLACE), 0);
    check("a byte of the width", m68k_read_memory_8(WORD_WIDTH), 0x04);
    check("off until switched on", m68k_read_memory_16(WORD_ON), 0);
    checkScreen("offered, not on", &m, 720, 364, -1, 1);
    m68k_write_memory_16(WORD_PLACE, LISA_RAM_MAX >> 15);       /* past the end of memory */
    m68k_write_memory_16(WORD_ON, 1);
    check("a screen outside RAM is not switched on", m68k_read_memory_16(WORD_ON), 0);
    m68k_write_memory_16(WORD_PLACE, (LISA_RAM_MAX >> 15) - 2); /* its last third outside */
    m68k_write_memory_16(WORD_ON, 1);
    check("nor one that ends outside it", m68k_read_memory_16(WORD_ON), 0);
    m68k_write_memory_16(WORD_PLACE, 40);
    m68k_write_memory_16(WORD_ON, 2);
    check("only 1 switches on", m68k_read_memory_16(WORD_ON), 0);
    m68k_write_memory_16(WORD_ON, 1);
    check("on", m68k_read_memory_16(WORD_ON), 1);
    checkScreen("on", &m, 1024, 768, 40 * 32768, 0);
    m68k_write_memory_16(WORD_PLACE, 41);
    checkScreen("its place is not moved while it is on", &m, 1024, 768, 40 * 32768, 0);
    m68k_write_memory_16(WORD_ON, 0);
    check("off", m68k_read_memory_16(WORD_ON), 0);
    checkScreen("off", &m, 720, 364, -1, 1);
    m68k_write_memory_16(WORD_PLACE, 41);
    m68k_write_memory_16(WORD_ON, 1);
    checkScreen("on again, a page further", &m, 1024, 768, 41 * 32768, 0);

    /* the boot ROM over low memory: its screen is the Lisa's */
    m.mmu.setup = 1;
    (void)m68k_read_memory_8(0x000008);
    check("the ROM over low memory switches it off", m.video.big_on, 0);
    checkScreen("the ROM's screen", &m, 720, 364, -1, 1);

    /* a reset: off, the offer stays */
    ioSpace(&m);
    m68k_write_memory_16(WORD_ON, 1);
    check("on before the reset", m68k_read_memory_16(WORD_ON), 1);
    lisaReset(&m);
    check("a reset switches it off", m.video.big_on, 0);
    ioSpace(&m);
    check("the offer outlasts a reset", m68k_read_memory_16(WORD_WIDTH), 1024);

    /* pixels of the Lisa's shape */
    check("1024 by 512, tall", lisaSetDesktop(&m, 1024, 512, 1), 1);
    check("tall pixels", m68k_read_memory_16(WORD_PLACE), 1);
    m68k_write_memory_16(WORD_PLACE, 12);
    m68k_write_memory_16(WORD_ON, 1);
    checkScreen("tall, on", &m, 1024, 512, 12 * 32768, 1);
    m68k_write_memory_16(WORD_ON, 0);

    /* a screen larger than a segment: 1920 by 720, its block 340 pages, ending at $FC0000; its first 84 pages
       (from $F95800) are seen in segment 124 past the 28 pages Lisa OS maps there for its shared libraries */
    check("1920 by 720, tall", lisaSetDesktop(&m, 1920, 720, 1), 1);
    for (int c = 0; c < 4; c++) {
        struct LisaSegment *s = &m.mmu.segment[c][124];

        s->base = 0x40000;
        s->wrap = 0x1fffff;
        s->first_page = 0;
        s->last_page = 27;
        s->kind = LISA_SEG_RAM_RW;
        s->writable = 1;
        m.mmu.segment[c][123] = *s;
    }
    m.mmu.segment[2][124].kind = LISA_SEG_ABSENT;
    {
        uint32_t out = 0;
        uint32_t console = 50 * 32768 - 512;

        check("big: off, past the limit", lisaMmuTranslate(&m.mmu, 0xf95800, 0, 0, &out), LISA_BUS_ERROR);
        m68k_write_memory_16(WORD_PLACE, 50);
        m68k_write_memory_16(WORD_ON, 1);
        checkScreen("big, on", &m, 1920, 720, 50 * 32768, 1);
        check("big: below, in bytes", (long)m.mmu.below, 340 * 512 - 0x20000);
        for (int c = 0; c < 4; c++) {
            char text[80];
            int sup = c == 0;

            m.mmu.seg_bits = (uint8_t)c;
            snprintf(text, sizeof(text), "big, context %d: the block's first byte", c);
            check(text, lisaMmuTranslate(&m.mmu, 0xf95800, 1, sup, &out) == LISA_TO_RAM ? (long)out : -1,
                  (long)console);
            snprintf(text, sizeof(text), "big, context %d: the screen's first byte", c);
            check(text, lisaMmuTranslate(&m.mmu, 0xf95a00, 0, sup, &out) == LISA_TO_RAM ? (long)out : -1,
                  50 * 32768);
            snprintf(text, sizeof(text), "big, context %d: the last byte below segment 125", c);
            check(text, lisaMmuTranslate(&m.mmu, 0xf9ffff, 0, sup, &out) == LISA_TO_RAM ? (long)out : -1,
                  (long)console + 340 * 512 - 0x20000 - 1);
            snprintf(text, sizeof(text), "big, context %d: the page before the block", c);
            check(text, lisaMmuTranslate(&m.mmu, 0xf957ff, 0, sup, &out), LISA_BUS_ERROR);
            if (c != 2) {
                snprintf(text, sizeof(text), "big, context %d: the shared data as mapped", c);
                check(text, lisaMmuTranslate(&m.mmu, 0xf80010, 0, sup, &out) == LISA_TO_RAM ? (long)out : -1,
                      0x40010);
            }
            snprintf(text, sizeof(text), "big, context %d: segment 123 untouched", c);
            check(text, lisaMmuTranslate(&m.mmu, 0xf7ffff, 0, sup, &out), LISA_BUS_ERROR);
        }
        m.mmu.seg_bits = 1;
        m.mmu.segment[1][124].last_page = 200;
        check("big: the segment's own pages come first", lisaMmuTranslate(&m.mmu, 0xf95a00, 0, 0, &out) ==
              LISA_TO_RAM ? (long)out : -1, 0x40000 + 0x15a00);
        m.mmu.segment[1][124].last_page = 27;
        m68k_write_memory_16(WORD_ON, 0);
        check("big: off again, nothing below", (long)m.mmu.below, 0);
        check("big: off, a bus error again", lisaMmuTranslate(&m.mmu, 0xf95800, 0, 0, &out), LISA_BUS_ERROR);
        m68k_write_memory_16(WORD_ON, 1);
        check("big: on for the reset", (long)m.mmu.below != 0, 1);
        lisaReset(&m);
        ioSpace(&m);
        check("big: a reset leaves nothing below", (long)m.mmu.below, 0);
        m68k_write_memory_16(WORD_ON, 1);
        m.mmu.setup = 1;
        (void)m68k_read_memory_8(0x000008);
        check("big: the ROM over low memory leaves nothing below", (long)m.mmu.below, 0);
        ioSpace(&m);
        check("1024 by 768 again", lisaSetDesktop(&m, 1024, 768, 0), 1);
        m68k_write_memory_16(WORD_ON, 1);
        check("one segment's screen: nothing below", (long)m.mmu.below, 0);
        m68k_write_memory_16(WORD_ON, 0);
        check("2048 by 764", lisaSetDesktop(&m, 2048, 764, 0), 1);
        m68k_write_memory_16(WORD_PLACE, 50);       /* the reset forgot the place */
        m68k_write_memory_16(WORD_ON, 1);
        check("the most: half a segment below", (long)m.mmu.below, 0x10000);
        m68k_write_memory_16(WORD_ON, 0);
    }

    /* a Lisa as Apple made it has none of this */
    m.stock = 1;
    check("stock: no width to read", m68k_read_memory_16(WORD_WIDTH) == 1024, 0);
    m68k_write_memory_16(WORD_ON, 1);
    check("stock: nothing to switch on", m.video.big_on, 0);
    check("stock: no offer taken", lisaSetDesktop(&m, 1280, 800, 0), 0);

    if (failures) {
        printf("desktest: %d of %d checks FAILED\n", failures, checks);
        return 1;
    }
    printf("desktest: %d checks, ALL OK\n", checks);
    free(ram);
    return 0;
}
