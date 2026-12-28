// SPDX-License-Identifier: MPL-2.0
// showtest: the kernel's copy of the Lisa's screen to HDMI (psmac_lisa.c, convertRow and displayService), on a PC.
//
// 28 December 2026. On the owner's Pi, with the Christmas Tree animating, parts of windows that had moved stayed on
// the screen below the tree, and the pointer left copies of itself (docs/28-lisa.md section 93). Two faults in the
// loop that core 3 runs while core 0 runs the Lisa: each turn of a third of a millisecond began at row 0, so rows
// that changed all the time took every turn and the rows below them were not drawn again; and a row was drawn from
// the screen itself after the copy it was compared with was taken, so what the 68000 drew between the two (a
// pointer, rubbed out again a moment later) went to HDMI while the copy said it had not. The two functions are
// taken from psmac_lisa.c as they are (build.sh cuts them out into showloop.inc) and run here with stand-ins for
// the board, the clock and the VideoCore, the clock moving as rows are drawn and the "68000" drawing in between.

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define LISA_W 720
#define LISA_H 364
#define W 1920
#define H 720
#define VIEW_BYTES_MAX (W / 8 * H)
#define VIEW_ROWS_MAX H
#define PANEL_X 16
#define PANEL_Y 16
#define PANEL_W 8
#define PANEL_H 8
#define LE32(x) (x)
#define LE16(x) (x)

struct LisaMachine;
static struct LisaMachine *machine;
static uint8_t screen[W / 8 * H];                   // the Lisa's screen, as the 68000 draws it
static uint32_t frame_store[W * (H * 3 / 2)];       // the VideoCore's buffer, 32 bits a pixel
static uint8_t *frame = (uint8_t *)frame_store;
static uint32_t frame_pitch = W * 4;
static uint32_t frame_x;
static uint32_t frame_y;
static uint32_t frame_depth = 32;
static int frame_swap;
static int panel_open;
static uint8_t panel_pixels[PANEL_W * PANEL_H];
static uint32_t panel_sequence;
static uint32_t view_w = W;
static uint32_t view_h = H;
static uint32_t view_bytes = W / 8;
static int view_tall = 1;
static uint8_t shown[VIEW_BYTES_MAX];
static uint8_t row_valid[VIEW_ROWS_MAX];
static uint32_t row_colour[VIEW_ROWS_MAX];
static uint32_t panel_drawn;
static uint32_t scan_row;
static uint64_t next_frame;
static uint32_t frames;
static uint32_t palette[256];

static uint64_t clock_now;                          // in counter ticks; 1,000,000 a second here
static void (*on_flush)(void);                      // the "68000", run as each output row is written

static uint64_t psmac_counter(void)
{
    return clock_now;
}

static uint64_t counterFrequency(void)
{
    return 1000000;
}

static void arm_flush_cache(uintptr_t at, uint32_t length)
{
    (void)at;
    (void)length;
    clock_now += 40;                                // a row of 1920 pixels costs some tens of microseconds on a Pi 3
    if (on_flush != 0) {
        on_flush();
    }
}

static const uint8_t *lisaScreen(struct LisaMachine *m, int *width, int *height)
{
    (void)m;
    *width = W;
    *height = H;
    return screen;
}

static int lisaScreenTall(struct LisaMachine *m)
{
    (void)m;
    return 1;
}

static uint32_t lisaColourRow(struct LisaMachine *m, uint32_t y)
{
    (void)m;
    (void)y;
    return 0;
}

static const uint16_t *lisaColourPlane(struct LisaMachine *m, int width, int height)
{
    (void)m;
    (void)width;
    (void)height;
    return 0;
}

static const uint32_t *lisaColourPalette(struct LisaMachine *m)
{
    (void)m;
    return palette;
}

static uint32_t lisaColourOf(const uint32_t *p, uint16_t pair, int bit)
{
    (void)p;
    (void)pair;
    return bit ? 0 : 0xffffffu;
}

static void viewChange(uint32_t width, uint32_t height, int tall)
{
    (void)width;
    (void)height;
    (void)tall;
}

static void drawPanel(void)
{
}

#include "showloop.inc"

static int failures;

static void check(int good, const char *what)
{
    printf("%s %s\n", good ? "ok  " : "FAIL", what);
    if (!good) {
        failures++;
    }
}

// the pixel HDMI shows for the Lisa's pixel (x, y): 1 black, 0 white, for each output row it makes
static int shownBlack(uint32_t x, uint32_t y)
{
    uint32_t first = y * 3 / 2;
    uint32_t end = (y + 1) * 3 / 2;
    int any = 0;

    for (uint32_t out_y = first; out_y < end; out_y++) {
        any |= frame_store[(size_t)out_y * W + x] == 0;
    }
    return any;
}

static void settle(int turns)
{
    for (int i = 0; i < turns; i++) {
        clock_now += 1000;                          // the USB, the network and the remote take their turns
        displayService();
    }
}

// a piece of the pointer drawn and rubbed out again, by the "68000", while its row is being written: row 301 is
// two rows on HDMI, and the pointer comes between them
static uint32_t pointer_y;
static int pointer_state;

static void pointerFlicker(void)
{
    if (pointer_state == 0) {
        screen[(size_t)pointer_y * (W / 8) + 100] = 0xff;
        pointer_state = 1;
    } else if (pointer_state == 1) {
        screen[(size_t)pointer_y * (W / 8) + 100] = 0;
        pointer_state = 2;
    }
}

// rows 100 to 399 change at every turn, as the tree's lights and snow do
static uint32_t animation;

static void animate(void)
{
    animation++;
    for (uint32_t y = 100; y < 400; y++) {
        screen[(size_t)y * (W / 8) + 200] = (uint8_t)(animation + y);
    }
}

int main(void)
{
    // a first picture, all of it drawn
    memset(screen, 0, sizeof(screen));
    settle(400);
    check(shownBlack(800, 10) == 0 && shownBlack(800, 700) == 0, "the first picture is drawn whole");

    // the pointer drawn and rubbed out while its rows are being copied
    pointer_y = 301;
    pointer_state = 0;
    screen[301 * (W / 8) + 50] = 0x0f;              // the row changes, so it is drawn again
    on_flush = pointerFlicker;
    clock_now += 40000;                             // past the next frame's time
    settle(1);
    on_flush = 0;
    settle(400);
    {
        int left = shownBlack(800, 301);

        check(pointer_state == 2 && !left, "a pointer drawn and rubbed out during the copy leaves nothing on HDMI");
    }

    // an animation in rows 100 to 399, and a window moved below it
    for (uint32_t y = 500; y < 700; y++) {
        memset(screen + (size_t)y * (W / 8), 0xff, W / 8);
    }
    for (int i = 0; i < 400; i++) {
        animate();
        clock_now += 1000;
        displayService();
    }
    check(shownBlack(800, 500) && shownBlack(800, 699), "rows below an animation are drawn while it goes on");
    settle(400);
    {
        int same = 1;

        for (uint32_t y = 100; y < 400; y++) {
            same &= shownBlack(200 * 8, y) == ((screen[(size_t)y * (W / 8) + 200] & 0x80) != 0);
        }
        check(same, "the animation's rows show its last picture once it stops");
    }

    printf("%s\n", failures == 0 ? "showtest: all passed" : "showtest: FAILED");
    return failures != 0;
}
