/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_lisa.c — the Lisa mode of the Aurora68 kernel (mac.cpu=lisa): an Apple Lisa 2/5 on the bare Pi, in
 * place of the 68k Macintosh (docs/28-lisa.md, section 11).
 *
 * Backstory (13 December 2026). The owner wants the Lisa and the Lisa Office System first and foremost (the
 * Macintosh is already there, so MacWorks matters little), bare metal, and the 68000's speed set from inside
 * the Lisa. The board (src/lisa/, Musashi for the 68000) first booted on the host (tools/lisa/lisarun.c); this
 * runs it in the kernel the way AuroraPPC runs its PowerPC (psmac_ppc.cpp): core 0 runs the machine, paced
 * to real time; core 1 starts USB; core 2 sends the serial log and a heartbeat; core 3 polls USB and
 * Bluetooth and draws the Lisa's screen on HDMI. F12 opens a panel over the Lisa's screen that sets the
 * 68000's speed (1x, 2x, 4x, 8x or as fast as the Pi goes) while the rest of the Lisa keeps its own time;
 * lisa.speed= in cmdline.txt sets it at the start.
 *
 * The ROMs are the user's, in the initramfs container (tools/mkcontainer.py): the boot ROM's two halves
 * 341-0175 (high bytes) and 341-0176 (low bytes), the floppy controller's 341-0290 and, if there, the video
 * state ROM 341-0229, found by their part numbers in the file names. Nothing here carries any.
 */
#include <stdint.h>

#include "support.h"
#include "psmac.h"

#include "../lisa/lisa_board.h"

#define KERNEL_ALIAS 0xffffff9000000000ull

/* Aurora68's card window (as psmac_ppc.cpp keeps it): Bluetooth keeps its state in the network board there */
#define CARD_WINDOW_BYTES 0x100000u
#define NET_BOARD_OFFSET 0x20000u
#define STATUS_PAGE_OFFSET 0x50000u

#define SLICE_CYCLES (LISA_CPU_HZ / 1000)       /* machine time between two looks at the input: 1 ms */
#define MAX_LAG_MS 50                           /* further behind than this is given up, not caught up */
#define HEARTBEAT_SECONDS 5
#define SPEED_MAX_16 (16u * 64)                 /* "as fast as the Pi goes" stops at 64 times the Lisa's own */
#define RING_SLOTS 256

/* The picture: the Lisa's pixels are taller than wide (720 by 364 on a screen of about 3:2), so each row is
 * shown once or twice in turn, 364 rows making 546 */
#define LISA_W 720
#define LISA_H 364
#define OUT_H 546
#define ROW_BYTES (LISA_W / 8)

/* The speed panel, in the picture's pixels */
#define PANEL_W 432
#define PANEL_H 112
#define PANEL_X ((LISA_W - PANEL_W) / 2)
#define PANEL_Y 160

enum LisaEvent {
    EVENT_KEY = 1,          /* alice_psmac.h: a HID usage (0: the modifiers in c), b 1 down 0 up 2 repeat */
    EVENT_MOUSE = 2,        /* a, b movement, c buttons or -1 */
};

struct InputEvent {
    uint32_t type;
    int32_t a;
    int32_t b;
    int32_t c;
};

/* kernel functions this file uses */
int memcmp(const void *a, const void *b, size_t size);
const char *psmac_option(const char *key);
void psmac_boot_mark(const char *format, ...);
void psmac_splash_status(const char *format, ...);
void psmac_splash_alert(int kind, const char *format, ...);
void psmac_hdmi_early(const void *initramfs, uint32_t length);
void psmac_hdmi_init(uint32_t width, uint32_t height);
extern uint32_t fb_width;
extern uint32_t fb_height;
uint32_t psmac_vc_setup(uint32_t width, uint32_t height, uint32_t depth, void **frame, uint32_t *pitch);
void psmac_display_recovery(void);
extern uint32_t psmac_vc_pixel_order;
void psmac_usb_start(void);
void psmac_usb_core1(void) __attribute__((noreturn));
void psmac_usb_poll(void);
void psmac_usb_report(void);
void psmac_card_poll(void);
void bt_pi_poll(void);
void bt_pi_uart_pump(void);
void bt_pi_report(void);
void alice_net_attach(void *base);
void alice_status_attach(void *page);
int alice_fw_preload(const char *name, const uint8_t *data, uint32_t length);
void psmac_log_attach(uint8_t *window);
extern const uint8_t topaz8_chardata[];
extern const uint32_t topaz8_charloc[];
extern const int modulo;

static int active = -1;
static struct LisaMachine *machine;
static uint8_t *card_window;
static volatile uint32_t services_ready;
static const char *volatile park_reason;

/* input: core 3 (and core 1 at an enumeration) put events in, core 0 takes them out */
static struct InputEvent ring[RING_SLOTS];
static volatile uint32_t ring_head;
static volatile uint32_t ring_tail;
static volatile uint8_t producer_busy;
static uint8_t hid_modifiers;
static uint8_t alpha_lock;
static uint32_t keys_given;
static uint32_t mouse_given;
static uint32_t dropped;

/* speed: what was asked (16 the Lisa's own, 0 as fast as the Pi goes) and what runs */
static volatile uint32_t speed_wanted = 16;
static volatile uint32_t speed_running = 16;
static volatile uint32_t panel_open;
static volatile uint32_t panel_sequence;    /* changes whenever the panel's look changes */
static volatile uint32_t busy_percent;      /* the share of real time core 0 spends running the Lisa */
static volatile uint64_t lost_ms;
static const uint32_t speed_choices[5] = {16, 32, 64, 128, 0};

/* the display, core 3's */
static uint8_t *frame;
static uint32_t frame_pitch;
static uint32_t frame_depth;
static uint32_t frame_x;
static uint32_t frame_y;
static int frame_swap;
static uint8_t shown[LISA_H][ROW_BYTES];
static uint8_t row_valid[LISA_H];
static uint32_t panel_drawn = ~0u;
static uint64_t next_frame;
static uint32_t frames;

static inline uint64_t counterFrequency(void)
{
    uint64_t value;

    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(value));
    return value;
}

static int textEqual(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == 0 && *b == 0;
}

static int optionIs(const char *key, const char *value)
{
    const char *option = psmac_option(key);

    return option != 0 && textEqual(option, value);
}

/* Takes `size` bytes of the Pi's memory away from the kernel's pool, in 2 MiB granules (psmac_ppc.cpp's) */
static uintptr_t carve(uintptr_t size)
{
    uintptr_t base = (sys_memory[0].mb_Base + 0x1fffff) & ~(uintptr_t)0x1fffff;
    uintptr_t end = (base + size + 0x1fffff) & ~(uintptr_t)0x1fffff;

    if (end > sys_memory[0].mb_Base + sys_memory[0].mb_Size) {
        return 0;
    }
    sys_memory[0].mb_Size -= end - sys_memory[0].mb_Base;
    sys_memory[0].mb_Base = end;
    return base;
}

static void park(const char *why) __attribute__((noreturn));
static void park(const char *why)
{
    kprintf("[LISA] %s\n", why);
    psmac_splash_alert(0, "%s", why);
    park_reason = why;
    for (;;) {
        __asm__ volatile("wfe");
    }
}

/* ---------------- the ROMs from the container ---------------- */

struct LisaRoms {
    const uint8_t *hi;
    const uint8_t *lo;
    const uint8_t *io;
    const uint8_t *vsrom;
};

static uint32_t hex8(const uint8_t *p)
{
    uint32_t value = 0;

    for (int i = 0; i < 8; i++) {
        uint8_t c = p[i];
        value = value * 16 + (uint32_t)(c >= 'a' ? c - 'a' + 10 : c >= 'A' ? c - 'A' + 10 : c - '0');
    }
    return value;
}

/* Whether the name holds the part number's four digits (341-0175-H, 3410175H.BIN, ...) */
static int hasPart(const char *name, const char *digits)
{
    for (const char *p = name; *p; p++) {
        int i = 0;
        while (digits[i] && p[i] == digits[i]) {
            i++;
        }
        if (digits[i] == 0) {
            return 1;
        }
    }
    return 0;
}

static int findRoms(const uint8_t *image, uint32_t size, struct LisaRoms *roms)
{
    uint32_t offset = 0;

    if (image == 0 || size < 110 || memcmp(image, "070701", 6) != 0) {
        return 0;
    }
    while (offset + 110 <= size && memcmp(image + offset, "070701", 6) == 0) {
        const uint8_t *header = image + offset;
        uint32_t file_size = hex8(header + 54);
        uint32_t name_size = hex8(header + 94);
        const char *name = (const char *)header + 110;
        uint32_t data = (offset + 110 + name_size + 3) & ~3u;
        const char *base = name;

        if (data + file_size > size || (name_size == 11 && memcmp(name, "TRAILER!!!", 10) == 0)) {
            break;
        }
        for (const char *p = name; *p; p++) {
            if (*p == '/') {
                base = p + 1;
            }
        }
        if (hasPart(base, "0175") && file_size == 8192) {
            roms->hi = image + data;
            kprintf("[LISA] container: %s, the boot ROM's high bytes\n", base);
        } else if (hasPart(base, "0176") && file_size == 8192) {
            roms->lo = image + data;
            kprintf("[LISA] container: %s, the boot ROM's low bytes\n", base);
        } else if (hasPart(base, "0290") && file_size == 4096) {
            roms->io = image + data;
            kprintf("[LISA] container: %s, the floppy controller's ROM\n", base);
        } else if (hasPart(base, "0229") && file_size == 256) {
            roms->vsrom = image + data;
            kprintf("[LISA] container: %s, the video state ROM\n", base);
        } else if (file_size != 0) {
            alice_fw_preload(base, image + data, file_size);
        }
        offset = (data + file_size + 3) & ~3u;
    }
    return roms->hi != 0 && roms->lo != 0;
}

/* ---------------- input ---------------- */

/* USB HID usages to the Lisa keyboard's key codes (the Lisa Hardware Reference Manual's table: row times 16
 * plus column). 0 is no key. The PC's arrows go to the numeric pad's arrow keys, Escape to ` ~. */
static const uint8_t HID_TO_LISA[0x64] = {
    [0x04] = 0x70, [0x05] = 0x6e, [0x06] = 0x6d, [0x07] = 0x7b, [0x08] = 0x60, [0x09] = 0x69, /* A B C D E F */
    [0x0a] = 0x6a, [0x0b] = 0x6b, [0x0c] = 0x53, [0x0d] = 0x54, [0x0e] = 0x55, [0x0f] = 0x59, /* G H I J K L */
    [0x10] = 0x58, [0x11] = 0x6f, [0x12] = 0x5f, [0x13] = 0x44, [0x14] = 0x75, [0x15] = 0x65, /* M N O P Q R */
    [0x16] = 0x76, [0x17] = 0x66, [0x18] = 0x52, [0x19] = 0x6c, [0x1a] = 0x77, [0x1b] = 0x7a, /* S T U V W X */
    [0x1c] = 0x67, [0x1d] = 0x79,                                                             /* Y Z */
    [0x1e] = 0x74, [0x1f] = 0x71, [0x20] = 0x72, [0x21] = 0x73, [0x22] = 0x64,               /* 1 2 3 4 5 */
    [0x23] = 0x61, [0x24] = 0x62, [0x25] = 0x63, [0x26] = 0x50, [0x27] = 0x51,               /* 6 7 8 9 0 */
    [0x28] = 0x48, [0x29] = 0x68, [0x2a] = 0x45, [0x2b] = 0x78, [0x2c] = 0x5c,               /* Return Esc BS Tab Space */
    [0x2d] = 0x40, [0x2e] = 0x41, [0x2f] = 0x56, [0x30] = 0x57, [0x31] = 0x42,               /* - = [ ] \ */
    [0x33] = 0x5a, [0x34] = 0x5b, [0x35] = 0x68, [0x36] = 0x5d, [0x37] = 0x5e, [0x38] = 0x4c, /* ; ' ` , . / */
    [0x4c] = 0x45,                                                                            /* Delete: Backspace */
    [0x4f] = 0x23, [0x50] = 0x22, [0x51] = 0x2b, [0x52] = 0x27,                               /* right left down up */
    [0x53] = 0x20, [0x54] = 0x27, [0x55] = 0x23, [0x56] = 0x21, [0x57] = 0x22, [0x58] = 0x2f, /* Clear / * - + Enter */
    [0x59] = 0x4d, [0x5a] = 0x2d, [0x5b] = 0x2e, [0x5c] = 0x28, [0x5d] = 0x29, [0x5e] = 0x2a, /* pad 1-6 */
    [0x5f] = 0x24, [0x60] = 0x25, [0x61] = 0x26, [0x62] = 0x49, [0x63] = 0x2c,               /* pad 7-9 0 . */
};

#define LISA_SHIFT 0x7e
#define LISA_COMMAND 0x7f
#define LISA_OPTION 0x7c
#define LISA_RIGHT_OPTION 0x4e
#define LISA_ALPHA_LOCK 0x7d
#define LISA_ENTER 0x46
#define HID_CAPS_LOCK 0x39
#define HID_F11 0x44
#define HID_F12 0x45

void psmac_lisa_input(uint32_t type, int32_t a, int32_t b, int32_t c)
{
    while (__atomic_test_and_set(&producer_busy, __ATOMIC_ACQUIRE)) {
        __asm__ volatile("yield");
    }
    uint32_t head = ring_head;
    if (head - __atomic_load_n(&ring_tail, __ATOMIC_ACQUIRE) >= RING_SLOTS) {
        dropped++;
    } else {
        struct InputEvent *event = &ring[head % RING_SLOTS];
        event->type = type;
        event->a = a;
        event->b = b;
        event->c = c;
        __atomic_store_n(&ring_head, head + 1, __ATOMIC_RELEASE);
    }
    __atomic_clear(&producer_busy, __ATOMIC_RELEASE);
}

/* The modifier byte: Shift to Shift, Alt to Option (left and right), the GUI keys to the Apple key */
static void syncModifiers(uint8_t now)
{
    static const struct {
        uint8_t mask;
        uint8_t code;
    } map[] = {
        {0x02 | 0x20, LISA_SHIFT}, {0x04, LISA_OPTION}, {0x40, LISA_RIGHT_OPTION}, {0x08 | 0x80, LISA_COMMAND},
    };

    for (unsigned i = 0; i < sizeof(map) / sizeof(map[0]); i++) {
        int was = (hid_modifiers & map[i].mask) != 0;
        int is = (now & map[i].mask) != 0;
        if (was != is) {
            lisaCopsKey(&machine->cops, map[i].code, is);
            keys_given++;
        }
    }
    hid_modifiers = now;
}

static int speedIndex(uint32_t speed16)
{
    for (int i = 0; i < 5; i++) {
        if (speed_choices[i] == speed16) {
            return i;
        }
    }
    return 0;
}

/* The panel's keys: left and right (or 1 to 5) choose, F12, Escape and Return close */
static void panelKey(uint32_t usage)
{
    int i = speedIndex(speed_wanted);

    if (usage == 0x50 && i > 0) {
        i--;
    } else if (usage == 0x4f && i < 4) {
        i++;
    } else if (usage >= 0x1e && usage <= 0x22) {
        i = (int)(usage - 0x1e);
    } else if (usage == HID_F12 || usage == 0x29 || usage == 0x28) {
        panel_open = 0;
        panel_sequence++;
        return;
    }
    if (speed_choices[i] != speed_wanted) {
        speed_wanted = speed_choices[i];
        kprintf("[LISA] the panel: the 68000 at %s\n", i == 4 ? "the Pi's best" : i == 0 ? "the Lisa's own 5 MHz" :
                i == 1 ? "2x" : i == 2 ? "4x" : "8x");
    }
    panel_sequence++;
}

static void inputDrain(void)
{
    uint32_t tail = ring_tail;

    while (tail != __atomic_load_n(&ring_head, __ATOMIC_ACQUIRE)) {
        struct InputEvent *event = &ring[tail % RING_SLOTS];

        if (event->type == EVENT_KEY && event->b != 2) {
            uint32_t usage = (uint32_t)event->a;
            int down = event->b != 0;

            if (usage == 0) {
                syncModifiers((uint8_t)event->c);
            } else if (usage == HID_F12 && down && !panel_open) {
                panel_open = 1;
                panel_sequence++;
            } else if (panel_open) {
                if (down) {
                    panelKey(usage);
                }
            } else if (usage == HID_CAPS_LOCK) {
                if (down) {
                    alpha_lock = !alpha_lock;      /* a locking key on the Lisa: down while locked */
                    lisaCopsKey(&machine->cops, LISA_ALPHA_LOCK, alpha_lock);
                    keys_given++;
                }
            } else if (usage == HID_F11) {
                lisaCopsKey(&machine->cops, LISA_ENTER, down);  /* the Lisa's Enter beside its Return */
                keys_given++;
            } else if (usage < sizeof(HID_TO_LISA) && HID_TO_LISA[usage] != 0) {
                lisaCopsKey(&machine->cops, HID_TO_LISA[usage], down);
                keys_given++;
            }
        } else if (event->type == EVENT_MOUSE) {
            static int button;

            if (event->a != 0 || event->b != 0) {
                lisaCopsMouseMove(&machine->cops, event->a, event->b);
                mouse_given++;
            }
            if (event->c != -1 && ((event->c & 7) != 0) != button) {
                button = (event->c & 7) != 0;
                lisaCopsMouseButton(&machine->cops, button);
            }
        }
        tail++;
        __atomic_store_n(&ring_tail, tail, __ATOMIC_RELEASE);
    }
}

/* ---------------- the run loop, core 0 ---------------- */

static void startEventStream(void)
{
    uint64_t frequency = counterFrequency();
    uint64_t bit = 0;
    uint64_t control;

    while (bit < 15 && ((uint64_t)2 << (bit + 1)) * 1000000 / frequency <= 200) {
        bit++;
    }
    __asm__ volatile("mrs %0, CNTKCTL_EL1" : "=r"(control));
    control = (control & ~0xf0ull) | (bit << 4) | (1u << 2);
    __asm__ volatile("msr CNTKCTL_EL1, %0; isb" : : "r"(control));
}

static void run(void) __attribute__((noreturn));
static void run(void)
{
    uint64_t frequency = counterFrequency();
    uint64_t epoch_counter = psmac_counter();
    uint64_t epoch_cycles = machine->cycles;
    uint64_t check_counter = epoch_counter;
    uint64_t idle_ticks = 0;
    uint64_t lost_us_check = 0;
    uint64_t lost_us = 0;
    uint32_t adaptive = 16;

    startEventStream();
    for (;;) {
        uint32_t wanted = speed_wanted;
        uint32_t speed = wanted != 0 ? wanted : adaptive;

        inputDrain();
        if (speed != machine->speed16) {
            lisaSetSpeed(machine, speed);
            speed_running = speed;
        }
        lisaRun(machine, SLICE_CYCLES);

        /* machine time against real time: ahead, this core sleeps; far behind, the difference is given up */
        uint64_t target = epoch_counter + (machine->cycles - epoch_cycles) * frequency / LISA_CPU_HZ;
        uint64_t now = psmac_counter();
        if (now < target) {
            uint64_t before = now;
            while (now < target && now >= before) {
                __asm__ volatile("wfe");
                now = psmac_counter();
            }
            idle_ticks += now - before;
        } else if (now - target > (uint64_t)MAX_LAG_MS * frequency / 1000) {
            lost_us += (now - target) * 1000000 / frequency;
            epoch_counter = now;
            epoch_cycles = machine->cycles;
        }
        if (now - check_counter >= frequency) {
            /* once a second: how busy, and with lisa.speed=max the 68000 faster while there is time to spare,
             * slower while machine time is lost */
            uint64_t elapsed = now - check_counter;
            uint32_t idle = (uint32_t)(idle_ticks * 100 / elapsed);
            uint64_t lost = lost_us - lost_us_check;

            busy_percent = idle > 100 ? 0 : 100 - idle;
            lost_ms = lost_us / 1000;
            if (wanted == 0) {
                if (lost * 100 > elapsed * 1000000 / frequency * 2) {
                    adaptive -= adaptive / 8 > 2 ? adaptive / 8 : 2;
                } else if (idle > 15) {
                    adaptive += adaptive / 8 > 2 ? adaptive / 8 : 2;
                }
                adaptive = adaptive < 16 ? 16 : adaptive > SPEED_MAX_16 ? SPEED_MAX_16 : adaptive;
            }
            check_counter = now;
            idle_ticks = 0;
            lost_us_check = lost_us;
            epoch_counter = target > now ? target : now;
            epoch_cycles = machine->cycles;
            if (panel_open) {
                panel_sequence++;
            }
        }
    }
}

/* ---------------- the picture, core 3 ---------------- */

static int makeFrame(void)
{
    uint32_t width = LISA_W;
    uint32_t height = OUT_H;
    void *base = 0;
    uint32_t pitch = 0;
    uint32_t depth;

    if (fb_width != 0 && fb_height != 0) {
        if ((uint64_t)fb_width * height > (uint64_t)width * fb_height) {
            width = (uint32_t)(((uint64_t)height * fb_width / fb_height + 1) & ~1ull);
        } else {
            height = (uint32_t)(((uint64_t)width * fb_height / fb_width + 1) & ~1ull);
        }
    }
    depth = psmac_vc_setup(width, height, 32, &base, &pitch);
    if (depth != 32 || pitch < width * 4) {
        psmac_vc_setup(width, height, 16, &base, &pitch);
        depth = 16;
    }
    if (base == 0 || pitch < width * (depth / 8)) {
        kprintf("[LISA] display: the VideoCore gave no frame buffer of %ux%u\n", width, height);
        return 0;
    }
    frame = (uint8_t *)(KERNEL_ALIAS + ((uintptr_t)base & 0x3fffffffull));
    frame_pitch = pitch;
    frame_depth = depth;
    frame_x = (width - LISA_W) / 2;
    frame_y = (height - OUT_H) / 2;
    frame_swap = psmac_vc_pixel_order == 1;
    memset(frame, 0, (size_t)pitch * height);
    arm_flush_cache((uintptr_t)frame, pitch * height);
    psmac_display_recovery();
    kprintf("[LISA] display: the Lisa's 720x364 on HDMI as 720x546 in a buffer of %ux%u, %u bits\n", width, height,
            depth);
    return 1;
}

static void panelText(uint8_t *pixels, int x, int y, const char *text, int inverse)
{
    for (; *text; text++, x += 8) {
        uint8_t c = (uint8_t)*text;
        const uint8_t *data = &topaz8_chardata[(topaz8_charloc[(c >= 32 && c < 128) ? c - 32 : 0] >> 16) >> 3];

        for (int row = 0; row < 8; row++) {
            uint8_t bits = c >= 32 ? data[0] : 0;
            for (int col = 0; col < 8; col++) {
                int on = (bits & (0x80 >> col)) != 0;
                if (x + col < PANEL_W && y + row < PANEL_H) {
                    pixels[(y + row) * PANEL_W + x + col] = (uint8_t)(on != inverse);
                }
            }
            data += modulo;
        }
    }
}

static uint8_t panel_pixels[PANEL_H * PANEL_W];     /* 1 black */

static void appendText(char *out, int *n, const char *text)
{
    while (*text && *n < 63) {
        out[(*n)++] = *text++;
    }
    out[*n] = 0;
}

static void appendNumber(char *out, int *n, uint32_t value, int decimals)
{
    char digits[12];
    int count = 0;

    do {
        digits[count++] = (char)('0' + value % 10);
        value /= 10;
    } while (value != 0 || count <= decimals);
    while (count > 0 && *n < 63) {
        if (count == decimals) {
            out[(*n)++] = '.';
        }
        out[(*n)++] = digits[--count];
    }
    out[*n] = 0;
}

/* The panel's look, in the Lisa's own manner: white, a black frame, a title bar of stripes, the choices as
 * buttons with the chosen one black */
static void drawPanel(void)
{
    static const char *const labels[5] = {"1x", "2x", "4x", "8x", "MAX"};
    int chosen = speedIndex(speed_wanted);
    char line[64];
    int n = 0;

    memset(panel_pixels, 0, sizeof(panel_pixels));
    for (int x = 0; x < PANEL_W; x++) {
        panel_pixels[x] = panel_pixels[PANEL_W + x] = 1;
        panel_pixels[(PANEL_H - 1) * PANEL_W + x] = panel_pixels[(PANEL_H - 2) * PANEL_W + x] = 1;
    }
    for (int y = 0; y < PANEL_H; y++) {
        panel_pixels[y * PANEL_W] = panel_pixels[y * PANEL_W + 1] = 1;
        panel_pixels[y * PANEL_W + PANEL_W - 1] = panel_pixels[y * PANEL_W + PANEL_W - 2] = 1;
    }
    for (int y = 4; y < 18; y += 2) {
        for (int x = 4; x < PANEL_W - 4; x++) {
            panel_pixels[y * PANEL_W + x] = 1;
        }
    }
    panelText(panel_pixels, (PANEL_W - 23 * 8) / 2, 7, " AURORA68  68000 SPEED ", 0);
    for (int y = 6; y < 17; y++) {
        for (int x = (PANEL_W - 23 * 8) / 2; x < (PANEL_W + 23 * 8) / 2; x++) {
            if (y < 7 || y > 14) {
                panel_pixels[y * PANEL_W + x] = 0;
            }
        }
    }
    for (int i = 0; i < 5; i++) {
        int bx = 24 + i * 80;
        int by = 30;
        for (int y = by; y < by + 22; y++) {
            for (int x = bx; x < bx + 64; x++) {
                int edge = y == by || y == by + 21 || x == bx || x == bx + 63;
                panel_pixels[y * PANEL_W + x] = (uint8_t)(i == chosen || edge);
            }
        }
        panelText(panel_pixels, bx + 32 - (int)(i == 4 ? 12 : 8), by + 7, labels[i], i == chosen);
    }
    appendText(line, &n, "68000 at ");
    appendNumber(line, &n, speed_running * 509u / 16u / 10u, 1);   /* in tenths of a MHz */
    appendText(line, &n, " MHz, the Pi busy ");
    appendNumber(line, &n, busy_percent, 0);
    appendText(line, &n, " %");
    panelText(panel_pixels, 24, 66, line, 0);
    panelText(panel_pixels, 24, 84, "<- -> or 1-5 choose, F12 closes", 0);
    panelText(panel_pixels, 24, 96, "The Lisa's clocks keep their time.", 0);
}

/* One of the Lisa's rows into the buffer's one or two rows, the panel over it where it is open */
static void convertRow(const uint8_t *bits, uint32_t y)
{
    uint32_t first = y * 3 / 2;
    uint32_t end = (y + 1) * 3 / 2;
    int in_panel = panel_open && y >= PANEL_Y && y < PANEL_Y + PANEL_H;
    uint32_t black = 0;
    uint32_t white = 0x00ffffffu;

    for (uint32_t out_y = first; out_y < end; out_y++) {
        uint8_t *row = frame + (size_t)(out_y + frame_y) * frame_pitch + (size_t)frame_x * (frame_depth / 8);

        for (uint32_t x = 0; x < LISA_W; x++) {
            int on = (bits[x >> 3] >> (7 - (x & 7))) & 1;
            if (in_panel && x >= PANEL_X && x < PANEL_X + PANEL_W) {
                on = panel_pixels[(y - PANEL_Y) * PANEL_W + x - PANEL_X];
            }
            if (frame_depth == 32) {
                ((uint32_t *)row)[x] = LE32(on ? black : white);
            } else {
                ((uint16_t *)row)[x] = LE16(on ? 0x0000 : 0xffff);
            }
        }
        arm_flush_cache((uintptr_t)row, LISA_W * (frame_depth / 8));
    }
    (void)frame_swap;
}

static void displayService(void)
{
    uint64_t now = psmac_counter();
    uint64_t frequency = counterFrequency();
    const uint8_t *screen;
    uint32_t sequence = panel_sequence;

    if (frame == 0 || now < next_frame) {
        return;
    }
    next_frame = now + frequency / 30;
    if (sequence != panel_drawn) {
        drawPanel();
        for (uint32_t y = PANEL_Y; y < PANEL_Y + PANEL_H; y++) {
            row_valid[y] = 0;
        }
        panel_drawn = sequence;
    }
    screen = lisaScreen(machine, 0, 0);
    for (uint32_t y = 0; y < LISA_H; y++) {
        const uint8_t *bits = screen + (size_t)y * ROW_BYTES;
        if (row_valid[y] && memcmp(bits, shown[y], ROW_BYTES) == 0) {
            continue;
        }
        memcpy(shown[y], bits, ROW_BYTES);
        row_valid[y] = 1;
        convertRow(bits, y);
        if (psmac_counter() - now > frequency / 3000) {     /* a third of a millisecond, then USB's turn */
            next_frame = now;
            break;
        }
    }
    frames++;
}

/* ---------------- the kernel's entry points ---------------- */

int psmac_lisa_active(void)
{
    if (active < 0) {
        const char *choice = psmac_option("mac.cpu");
        active = choice != 0 && choice[0] == 'l';
    }
    return active;
}

/* Core 1: the USB controller's start, then every later enumeration */
void psmac_lisa_core1(void)
{
    while (!__atomic_load_n(&services_ready, __ATOMIC_ACQUIRE)) {
        __asm__ volatile("yield");
    }
    psmac_usb_start();
    psmac_boot_mark("core 1: USB started");
    psmac_usb_core1();
}

/* Core 2, one turn of its loop (psmac_bus.c sends the serial log between turns): the heartbeat */
void psmac_lisa_core2(void)
{
    static uint64_t next;
    static uint64_t last_cycles;
    uint64_t now = psmac_counter();
    uint64_t frequency = counterFrequency();

    if (now < next) {
        __asm__ volatile("yield");
        return;
    }
    next = now + frequency * HEARTBEAT_SECONDS;
    if (!__atomic_load_n(&services_ready, __ATOMIC_ACQUIRE)) {
        if (park_reason != 0) {
            kprintf("[LISA] heartbeat: the Lisa has not started (%s)\n", park_reason);
        }
        return;
    }
    uint64_t cycles = machine->cycles;
    kprintf("[LISA] heartbeat: %u s of Lisa time (+%u ms a second), PC %06x, the 68000 at %u/16, busy %u %%, "
            "%u ms lost | %u keys, %u mouse moves, %u dropped | %u frames\n",
            (uint32_t)(cycles / LISA_CPU_HZ), (uint32_t)((cycles - last_cycles) * 1000 / LISA_CPU_HZ / HEARTBEAT_SECONDS),
            lisaCpuPc(), speed_running, busy_percent, (uint32_t)lost_ms, keys_given, mouse_given, dropped, frames);
    last_cycles = cycles;
    psmac_usb_report();
    bt_pi_report();
}

/* Core 3: USB and Bluetooth input, the SD card, the picture, for ever */
void psmac_lisa_core3(void)
{
    while (!__atomic_load_n(&services_ready, __ATOMIC_ACQUIRE)) {
        __asm__ volatile("yield");
    }
    kprintf("[LISA] core 3: Bluetooth, USB input and the HDMI picture\n");
    if (!optionIs("mac.display", "off")) {
        makeFrame();
    }
    for (;;) {
        psmac_card_poll();
        bt_pi_uart_pump();
        bt_pi_poll();
        bt_pi_uart_pump();
        psmac_usb_poll();
        bt_pi_uart_pump();
        displayService();
        __asm__ volatile("yield");
    }
}

/* Called before the 68k Macintosh is set up; returns 0 without mac.cpu=lisa, and does not return with it */
int psmac_lisa_boot(void *image, uint32_t size)
{
    struct LisaRoms roms = {0};
    static uint8_t rom[16384];
    const char *speed_option;

    if (!psmac_lisa_active()) {
        return 0;
    }
    kprintf("[LISA] mac.cpu=lisa: an Apple Lisa 2/5 instead of the 68k Macintosh (docs/28-lisa.md)\n");
    psmac_counter_use_timer();
    psmac_splash_status("Starting the Lisa...");

    uintptr_t window = carve(CARD_WINDOW_BYTES);
    if (window != 0) {
        card_window = (uint8_t *)(KERNEL_ALIAS + window);
        memset(card_window, 0, CARD_WINDOW_BYTES);
        psmac_log_attach(card_window);
        alice_net_attach(card_window + NET_BOARD_OFFSET);
        alice_status_attach(card_window + STATUS_PAGE_OFFSET);
    }
    if (!findRoms((const uint8_t *)image, size, &roms)) {
        park("No Lisa boot ROM (341-0175 and 341-0176) in the container: the Lisa cannot start");
    }
    if (!optionIs("mac.display", "off")) {
        psmac_hdmi_early(image, size);
        psmac_hdmi_init(fb_width, fb_height);
    }
    uintptr_t state_size = (sizeof(struct LisaMachine) + 0xfff) & ~(uintptr_t)0xfff;
    uintptr_t base = carve(LISA_RAM_MAX + state_size);
    if (base == 0) {
        park("Not enough memory on this Pi for a Lisa");
    }
    uint8_t *ram = (uint8_t *)(KERNEL_ALIAS + base);
    machine = (struct LisaMachine *)(ram + LISA_RAM_MAX);
    memset(ram, 0, LISA_RAM_MAX);
    for (int i = 0; i < 8192; i++) {
        rom[2 * i] = roms.hi[i];
        rom[2 * i + 1] = roms.lo[i];
    }
    lisaInit(machine, ram, rom, roms.io, roms.vsrom);
    if (roms.io == 0) {
        kprintf("[LISA] no floppy controller ROM (341-0290): the Lisa starts without its floppy drive\n");
    }
    speed_option = psmac_option("lisa.speed");
    if (speed_option != 0) {
        if (speed_option[0] == 'm') {
            speed_wanted = 0;
        } else if (speed_option[0] >= '1' && speed_option[0] <= '8') {
            uint32_t factor = (uint32_t)(speed_option[0] - '0');
            speed_wanted = factor >= 8 ? 128 : factor >= 4 ? 64 : factor >= 2 ? 32 : 16;
        }
    }
    kprintf("[LISA] RAM 2 MiB at Pi %p; the 68000 at %s; F12 opens the speed panel\n", (void *)base,
            speed_wanted == 0 ? "the Pi's best (lisa.speed=max)" : speed_wanted == 16 ? "the Lisa's own 5 MHz" :
            speed_wanted == 32 ? "2x" : speed_wanted == 64 ? "4x" : "8x");
    lisaReset(machine);
    psmac_boot_mark("the Lisa's first instruction");
    __atomic_store_n(&services_ready, 1, __ATOMIC_RELEASE);
    run();
}
