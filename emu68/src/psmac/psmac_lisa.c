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
 * lisa.speed= in cmdline.txt sets it at the start, and the panel's last choice (lisa-speed.txt) while that is unchanged.
 *
 * The ROMs are the user's, in the initramfs container (tools/mkcontainer.py) or in the SD card's root: the boot
 * ROM's two halves 341-0175 (high bytes) and 341-0176 (low bytes), the floppy controller's 341-0290, the floppy
 * state machine's PROM 342-0172 and, if there, the video state ROM 341-0229, found by their part numbers in the
 * file names. Nothing here carries any.
 *
 * Later the same day: the Lisa's disks from the card. The floppies (DiskCopy 4.2 or raw 400 KB and 800 KB images,
 * lisa.floppy= or every one in the root, by name) are read into memory and go into the drive one after another,
 * the next two seconds after each eject, as an installation asks for them; what Lisa OS writes to them stays in
 * memory. The ProFile (lisa.profile=, lisa-profile.dc42 by default: a DiskCopy 4.2 image of 532-byte blocks) is
 * read whole and each block Lisa OS writes goes back to the card from core 3. The 64 bytes of parameter memory,
 * which a Lisa's battery keeps, are kept in lisa-pm.bin.
 *
 * 14 December 2026: with lisa.floppywrite=card what Lisa OS writes to a floppy goes back to its image on the
 * card too, the way the ProFile's blocks do (the drive names each block a decoded track changed; core 3 writes
 * those sectors of the file and then a DiskCopy 4.2 header's checksums). It is asked for, not the rule, because
 * Lisa OS writes to every disk it mounts and the images on a card are often the only copies of master disks.
 */
#include <stdint.h>

#include "support.h"
#include "version.h"
#include "psmac.h"

#include "psmac_native.h"
#include "../lisa/lisa_board.h"
#include "../lisa/lisa_date.h"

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
static volatile int power_pressed;          /* F10, the Lisa's soft power switch: core 0 acts on it */
static volatile uint32_t panel_sequence;    /* changes whenever the panel's look changes */
static volatile uint32_t busy_percent;      /* the share of real time core 0 spends running the Lisa */
static volatile uint64_t lost_ms;
static const uint32_t speed_choices[5] = {16, 32, 64, 128, 0};
static const char *const speed_words[5] = {"1x", "2x", "4x", "8x", "max"};
static volatile int speed_save_now;         /* the panel changed the speed: core 3 writes lisa-speed.txt */
static char speed_option_text[16];          /* lisa.speed= as cmdline.txt gives it ("" when not given) */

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
    const uint8_t *prom;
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

static char lowerCase(char c)
{
    return c >= 'A' && c <= 'Z' ? (char)(c - 'A' + 'a') : c;
}

static int hasWord(const char *name, const char *word)
{
    for (const char *p = name; *p; p++) {
        int i = 0;
        while (word[i] && lowerCase(p[i]) == word[i]) {
            i++;
        }
        if (word[i] == 0) {
            return 1;
        }
    }
    return 0;
}

static int endsWith(const char *name, const char *ending)
{
    uint32_t n = 0;
    uint32_t e = 0;

    while (name[n]) {
        n++;
    }
    while (ending[e]) {
        e++;
    }
    if (e > n) {
        return 0;
    }
    return hasWord(name + n - e, ending);
}

/* The floppy state machine's PROM, 342-0172, as MAME and others name it */
static int isProm(const char *name)
{
    return hasPart(name, "0172") || hasWord(name, "statprom") || hasWord(name, "stateprom");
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
        } else if (isProm(base) && file_size == 256) {
            roms->prom = image + data;
            kprintf("[LISA] container: %s, the floppy state machine's PROM\n", base);
        } else if (file_size != 0) {
            alice_fw_preload(base, image + data, file_size);
        }
        offset = (data + file_size + 3) & ~3u;
    }
    return roms->hi != 0 && roms->lo != 0;
}

/* ---------------- the SD card: ROMs, floppies, the ProFile, parameter memory ---------------- */

#define MAX_CARD_FILES 64
#define MAX_FLOPPIES 8
#define FLOPPY_BYTES (84 + 819200 + 1600 * 12 + 512)    /* an 800 KB DiskCopy 4.2 image, with room to spare */
#define FLOPPY_SECTORS ((FLOPPY_BYTES + 511) / 512)
#define PROFILE_MAX_BYTES (21u << 20)                   /* a 10 MB ProFile's image is 10.4 MB */
#define PROFILE_SECTORS (PROFILE_MAX_BYTES / 512)
#define PM_SAVE_SECONDS 2
#define FLOPPY_GAP_MS 2000

int psmac_card_root_files(void (*cb)(const char *name, uint32_t size));
uint32_t psmac_card_root_newest(void);
int32_t psmac_card_read_file(const char *name, uint8_t *buf, uint32_t max);
int psmac_card_ppc_file(const char *name, int writable, uint32_t *size, char *found, uint32_t found_max);
int psmac_card_img_io(int h, int write, uint32_t lba, uint32_t n, void *buf, int wait);
int psmac_card_put_file(const char *name, const char *text, uint32_t len);
int psmac_card_writable(void);

struct CardFile {
    char name[64];
    uint32_t size;
};

static struct CardFile card_files[MAX_CARD_FILES];
static uint32_t card_file_count;

struct Floppy {
    char name[64];
    uint8_t *file;
    uint8_t *data;
    uint8_t *tags;
    int sides;
    int handle;                 /* the image's file on the card, to write to; -1: changes stay in memory */
    uint32_t bytes;
    uint32_t word;              /* core 3: where its search for a written sector goes on */
    uint8_t sums_due;           /* core 3: sectors went to the card since the header's checksums were made */
    uint32_t dirty[(FLOPPY_SECTORS + 31) / 32];
};

static struct Floppy floppies[MAX_FLOPPIES];
static uint32_t floppy_count;
static uint32_t floppy_next;            /* the disk that goes in after the next eject */
static volatile int32_t floppy_in = -1; /* the disk in the drive, -1 none */
static uint64_t floppy_out_at;          /* the counter at the last eject, 0 none waiting */
static int floppy_save;                 /* lisa.floppywrite=card: what Lisa OS writes to a disk goes to its image */
static uint32_t floppy_written_back;
static uint32_t floppy_failed;

static char profile_name[64];
static int profile_handle = -1;
static uint8_t *profile_file;
static uint32_t profile_bytes;
static uint32_t profile_dirty[PROFILE_SECTORS / 32];
static uint32_t profile_written_back;
static uint32_t profile_failed;

static uint8_t pm_saved[LISA_PM_SIZE];
static uint8_t pm_seen[LISA_PM_SIZE];
static uint64_t pm_next;
static uint32_t pm_saves;

static void copyName(char *out, const char *name, uint32_t max)
{
    uint32_t i = 0;

    while (name[i] && i + 1 < max) {
        out[i] = name[i];
        i++;
    }
    out[i] = 0;
}

static void noteCardFile(const char *name, uint32_t size)
{
    if (card_file_count < MAX_CARD_FILES) {
        copyName(card_files[card_file_count].name, name, sizeof(card_files[0].name));
        card_files[card_file_count].size = size;
        card_file_count++;
    }
}

/* the same name without regard to case (FAT's way) */
static int sameName(const char *a, const char *b)
{
    while (*a && lowerCase(*a) == lowerCase(*b)) {
        a++;
        b++;
    }
    return *a == 0 && *b == 0;
}

/* name order without regard to case, for the floppies */
static int nameBefore(const char *a, const char *b)
{
    while (*a && lowerCase(*a) == lowerCase(*b)) {
        a++;
        b++;
    }
    return lowerCase(*a) < lowerCase(*b);
}

/* The ROMs the container did not give, from the card's root */
static void cardRoms(struct LisaRoms *roms)
{
    static uint8_t hi[8192];
    static uint8_t lo[8192];
    static uint8_t io[4096];
    static uint8_t vsrom[256];
    static uint8_t prom[256];
    int hi_from = -1;
    int lo_from = -1;
    int hi_given = roms->hi != 0;
    int lo_given = roms->lo != 0;

    /* the boot ROM: of several revisions (3410175F, 3410175H, ...) the latest, the one whose name sorts last */
    for (uint32_t i = 0; i < card_file_count; i++) {
        const char *name = card_files[i].name;

        if (card_files[i].size == 8192 && hasPart(name, "0175") && !hi_given &&
            (hi_from < 0 || nameBefore(card_files[hi_from].name, name))) {
            hi_from = (int)i;
        } else if (card_files[i].size == 8192 && hasPart(name, "0176") && !lo_given &&
                   (lo_from < 0 || nameBefore(card_files[lo_from].name, name))) {
            lo_from = (int)i;
        }
    }
    for (uint32_t i = 0; i < card_file_count; i++) {
        const char *name = card_files[i].name;
        uint32_t size = card_files[i].size;
        const uint8_t **slot = 0;
        uint8_t *buffer = 0;
        const char *what = 0;

        if ((int)i == hi_from) {
            slot = &roms->hi, buffer = hi, what = "the boot ROM's high bytes";
        } else if ((int)i == lo_from) {
            slot = &roms->lo, buffer = lo, what = "the boot ROM's low bytes";
        } else if (hasPart(name, "0175") || hasPart(name, "0176")) {
            continue;
        } else if (hasPart(name, "0290") && size == 4096 && roms->io == 0) {
            slot = &roms->io, buffer = io, what = "the floppy controller's ROM";
        } else if (hasPart(name, "0229") && size == 256 && roms->vsrom == 0) {
            slot = &roms->vsrom, buffer = vsrom, what = "the video state ROM";
        } else if (isProm(name) && size == 256 && roms->prom == 0) {
            slot = &roms->prom, buffer = prom, what = "the floppy state machine's PROM";
        }
        if (slot != 0) {
            if (psmac_card_read_file(name, buffer, size) == (int32_t)size) {
                *slot = buffer;
                kprintf("[LISA] card: %s, %s\n", name, what);
            } else {
                kprintf("[LISA] card: %s could not be read\n", name);
            }
        }
    }
}

static int isFloppyName(const char *name, uint32_t size)
{
    if (size < 409600 || size > FLOPPY_BYTES || textEqual(name, profile_name)) {
        return 0;
    }
    return endsWith(name, ".dc42") || endsWith(name, ".image") || endsWith(name, ".img") || endsWith(name, ".dsk") ||
           endsWith(name, ".dc") || endsWith(name, ".diskcopy");
}

static void addFloppy(const char *name, uint32_t size)
{
    struct Floppy *f = &floppies[floppy_count];
    uintptr_t base;
    int32_t got;

    if (floppy_count >= MAX_FLOPPIES) {
        kprintf("[LISA] card: %s left out (%u floppies at most)\n", name, MAX_FLOPPIES);
        return;
    }
    base = size <= FLOPPY_BYTES ? carve(FLOPPY_BYTES) : 0;
    if (base == 0) {
        kprintf("[LISA] card: no memory for %s\n", name);
        return;
    }
    f->file = (uint8_t *)(KERNEL_ALIAS + base);
    got = psmac_card_read_file(name, f->file, FLOPPY_BYTES);
    f->sides = got > 0 ? lisaSonyImage(f->file, (uint32_t)got, &f->data, &f->tags) : 0;
    if (f->sides == 0) {
        kprintf("[LISA] card: %s is not a 400 KB or 800 KB disk image (%d bytes read)\n", name, (int)got);
        return;
    }
    copyName(f->name, name, sizeof(f->name));
    f->bytes = (uint32_t)got;
    f->handle = -1;
    if (floppy_save) {
        uint32_t size_now = 0;

        f->handle = psmac_card_ppc_file(name, 1, &size_now, 0, 0);
        if (f->handle >= 0 && size_now != f->bytes) {
            f->handle = -1;
        }
    }
    kprintf("[LISA] card: floppy %u, %s (%s)%s\n", floppy_count + 1, name, f->sides == 2 ? "800 KB" : "400 KB",
            !floppy_save ? "" : f->handle < 0 ? "; its changes stay in memory (no room to serve one more file)" :
            psmac_card_writable() ? "; what Lisa OS writes goes back to the card" :
            "; what Lisa OS writes would go back to the card (but the card is read only)");
    floppy_count++;
}

/* lisa.floppy=A,B,... in that order, or else every disk image in the root by name */
static void cardFloppies(void)
{
    const char *option = psmac_option("lisa.floppy");

    floppy_save = optionIs("lisa.floppywrite", "card");
    if (option != 0 && textEqual(option, "none")) {
        kprintf("[LISA] lisa.floppy=none: the drive stays empty\n");
        return;
    }
    if (option != 0) {
        char list[128];
        char *p = list;

        copyName(list, option, sizeof(list));
        while (*p) {
            char *start = p;
            while (*p && *p != ',') {
                p++;
            }
            if (*p == ',') {
                *p++ = 0;
            }
            int found = 0;
            for (uint32_t i = 0; i < card_file_count && !found; i++) {
                if (sameName(card_files[i].name, start)) {
                    addFloppy(card_files[i].name, card_files[i].size);
                    found = 1;
                }
            }
            if (!found && *start) {
                kprintf("[LISA] lisa.floppy: %s is not in the card's root\n", start);
            }
        }
        return;
    }
    for (;;) {
        int best = -1;

        for (uint32_t i = 0; i < card_file_count; i++) {
            if (card_files[i].size != 0 && isFloppyName(card_files[i].name, card_files[i].size) &&
                (best < 0 || nameBefore(card_files[i].name, card_files[best].name))) {
                best = (int)i;
            }
        }
        if (best < 0) {
            break;
        }
        addFloppy(card_files[best].name, card_files[best].size);
        card_files[best].size = 0;      /* taken */
    }
}

/* the file's sectors that hold bytes [offset, offset + length) are to go to the card */
static void markSectors(uint32_t *dirty, uint32_t offset, uint32_t length)
{
    for (uint32_t s = offset / 512; s <= (offset + length - 1) / 512; s++) {
        __atomic_fetch_or(&dirty[s / 32], 1u << (s % 32), __ATOMIC_RELEASE);
    }
}

/* Core 0: the ProFile's block went into the file's copy in memory; its sectors are to go to the card */
static void profileWritten(void *context, uint32_t block)
{
    struct LisaProfile *p = context;

    markSectors(profile_dirty, (uint32_t)(p->data - profile_file) + block * 512, 512);
    markSectors(profile_dirty, (uint32_t)(p->tags - profile_file) + block * LISA_PROFILE_TAG, LISA_PROFILE_TAG);
}

/* Core 0: a track the Lisa wrote was decoded into the disk image's copy in memory and changed this block */
static void floppyWritten(void *context, uint32_t block)
{
    struct Floppy *f = context;

    if (f->handle < 0) {
        return;
    }
    markSectors(f->dirty, (uint32_t)(f->data - f->file) + block * 512, 512);
    if (f->tags != 0) {
        markSectors(f->dirty, (uint32_t)(f->tags - f->file) + block * 12, 12);
    }
}

static void cardProfile(struct LisaMachine *m)
{
    const char *option = psmac_option("lisa.profile");
    uint32_t size = 0;
    uint8_t *data;
    uint8_t *tags;
    uint32_t blocks;

    copyName(profile_name, option != 0 ? option : "lisa-profile.dc42", sizeof(profile_name));
    if (textEqual(profile_name, "none")) {
        return;
    }
    profile_handle = psmac_card_ppc_file(profile_name, 1, &size, 0, 0);
    if (profile_handle < 0) {
        kprintf("[LISA] card: no %s: the Lisa has no ProFile (copy the empty one from the package to the card)\n",
                profile_name);
        return;
    }
    if (size > PROFILE_MAX_BYTES) {
        kprintf("[LISA] card: %s is too big for a ProFile (%u bytes)\n", profile_name, size);
        profile_handle = -1;
        return;
    }
    uintptr_t base = carve((size + 511) & ~511u);
    if (base == 0) {
        kprintf("[LISA] card: no memory for %s\n", profile_name);
        profile_handle = -1;
        return;
    }
    profile_file = (uint8_t *)(KERNEL_ALIAS + base);
    profile_bytes = size;
    uint32_t sectors = (size + 511) / 512;
    if (psmac_card_img_io(profile_handle, 0, 0, sectors, profile_file, 1) != (int)sectors) {
        kprintf("[LISA] card: %s could not be read\n", profile_name);
        profile_handle = -1;
        return;
    }
    if (!lisaProfileImage(profile_file, size, &data, &tags, &blocks)) {
        kprintf("[LISA] card: %s is not a ProFile image (DiskCopy 4.2 of 532-byte blocks)\n", profile_name);
        profile_handle = -1;
        return;
    }
    lisaProfileAttach(&m->profile, data, tags, blocks);
    m->profile.written = profileWritten;
    m->profile.written_context = &m->profile;
    kprintf("[LISA] card: the ProFile is %s, %u blocks (%u MB); what Lisa OS writes goes back to the card%s\n",
            profile_name, blocks, (blocks * 512 + (1u << 19)) >> 20, psmac_card_writable() ? "" : " (but the card is read only)");
}

static void cardParameterMemory(struct LisaMachine *m)
{
    uint8_t pm[LISA_PM_SIZE];

    if (psmac_card_read_file("lisa-pm.bin", pm, sizeof(pm)) == LISA_PM_SIZE) {
        memcpy(&m->fdc.ram[LISA_PM_OFFSET], pm, LISA_PM_SIZE);
        kprintf("[LISA] card: parameter memory from lisa-pm.bin (the boot device %u)\n", pm[4] >> 4);
    } else {
        kprintf("[LISA] card: no lisa-pm.bin: parameter memory starts empty, as with a flat battery\n");
    }
    memcpy(pm_saved, &m->fdc.ram[LISA_PM_OFFSET], LISA_PM_SIZE);
    memcpy(pm_seen, pm_saved, LISA_PM_SIZE);
}

/* Core 0, between slices: a disk goes in at the start and two seconds after each eject, the next in turn */
static void floppyService(void)
{
    struct LisaSony *drive = &machine->fdc.drive;

    if (floppy_count == 0 || !machine->fdc.have_prom) {
        return;
    }
    if (drive->inserted) {
        return;
    }
    if (floppy_in >= 0) {
        kprintf("[LISA] %s ejected\n", floppies[floppy_in].name);
        floppy_in = -1;
        floppy_out_at = psmac_counter();
        return;
    }
    if (floppy_out_at != 0 && psmac_counter() - floppy_out_at < counterFrequency() * FLOPPY_GAP_MS / 1000) {
        return;
    }
    struct Floppy *f = &floppies[floppy_next];
    lisaSonyInsert(drive, f->data, f->tags, f->sides, 1);
    drive->written = floppyWritten;     /* after the insert: that decodes the last disk's last track first */
    drive->written_context = f;
    floppy_in = (int32_t)floppy_next;
    floppy_out_at = 0;
    kprintf("[LISA] %s in the drive (disk %u of %u)\n", f->name, floppy_next + 1, floppy_count);
    floppy_next = (floppy_next + 1) % floppy_count;
}

/* Core 3: sectors of a file's copy in memory that are marked go to the card, at most *budget of them, the search
 * going on from *word. 0: the card is busy or refused, no more this turn */
static int writeBack(int handle, const uint8_t *file, uint32_t bytes, uint32_t *dirty, uint32_t *word, int *budget,
                     uint32_t *written, uint32_t *failed)
{
    static uint8_t sector[512];
    uint32_t words = ((bytes + 511) / 512 + 31) / 32;

    for (uint32_t n = 0; n < words && *budget > 0; n++, *word = (*word + 1) % words) {
        while (*budget > 0 && __atomic_load_n(&dirty[*word], __ATOMIC_ACQUIRE) != 0) {
            uint32_t bits = __atomic_load_n(&dirty[*word], __ATOMIC_ACQUIRE);
            uint32_t bit = (uint32_t)__builtin_ctz(bits);
            uint32_t s = *word * 32 + bit;

            __atomic_fetch_and(&dirty[*word], ~(1u << bit), __ATOMIC_ACQ_REL);
            memcpy(sector, file + (size_t)s * 512, 512);
            int done = psmac_card_img_io(handle, 1, s, 1, sector, 0);
            if (done != 1) {
                if (done < 0) {
                    (*failed)++;
                }
                __atomic_fetch_or(&dirty[*word], 1u << bit, __ATOMIC_RELEASE);
                return 0;           /* again on the next turn */
            }
            (*written)++;
            (*budget)--;
        }
    }
    return 1;
}

static int anyMarked(const uint32_t *dirty, uint32_t bytes)
{
    uint32_t words = ((bytes + 511) / 512 + 31) / 32;

    for (uint32_t n = 0; n < words; n++) {
        if (__atomic_load_n(&dirty[n], __ATOMIC_ACQUIRE) != 0) {
            return 1;
        }
    }
    return 0;
}

/* Core 3: the ProFile's and the floppies' written sectors to the card, a few at a time; a DiskCopy 4.2 floppy
 * image's checksums once its sectors are there; parameter memory when it has settled */
static void cardService(void)
{
    static uint32_t word;
    int budget = 16;
    int card_free = psmac_card_writable();

    if (card_free && profile_handle >= 0) {
        card_free = writeBack(profile_handle, profile_file, profile_bytes, profile_dirty, &word, &budget,
                              &profile_written_back, &profile_failed);
    }
    for (uint32_t i = 0; i < floppy_count && card_free && budget > 0; i++) {
        struct Floppy *f = &floppies[i];
        uint32_t before = floppy_written_back;

        if (f->handle < 0) {
            continue;
        }
        card_free = writeBack(f->handle, f->file, f->bytes, f->dirty, &f->word, &budget, &floppy_written_back,
                              &floppy_failed);
        if (floppy_written_back != before) {
            f->sums_due = 1;
        }
        if (card_free && f->sums_due && !anyMarked(f->dirty, f->bytes)) {
            /* The header's two checksums are the kernel's to keep (Lisa OS knows nothing of them). They are
             * made here, from memory the Lisa may be writing to: a block that changes meanwhile is marked
             * after it is copied, its sector goes to the card, and the checksums are made again. */
            f->sums_due = 0;
            if (f->data != f->file) {
                uint8_t was[8];

                memcpy(was, f->file + 72, 8);
                lisaSonyDc42Checksums(f->file);
                if (memcmp(was, f->file + 72, 8) != 0) {
                    markSectors(f->dirty, 72, 8);
                }
            }
        }
    }
    uint64_t now = psmac_counter();
    if (now >= pm_next) {
        uint8_t pm[LISA_PM_SIZE];

        pm_next = now + counterFrequency() * PM_SAVE_SECONDS;
        memcpy(pm, &machine->fdc.ram[LISA_PM_OFFSET], LISA_PM_SIZE);
        if (memcmp(pm, pm_seen, LISA_PM_SIZE) != 0) {
            memcpy(pm_seen, pm, LISA_PM_SIZE);      /* changing: saved once it has stayed the same */
        } else if (memcmp(pm, pm_saved, LISA_PM_SIZE) != 0 && psmac_card_writable() &&
                   psmac_card_put_file("lisa-pm.bin", (const char *)pm, LISA_PM_SIZE) == 0) {
            memcpy(pm_saved, pm, LISA_PM_SIZE);
            pm_saves++;
            kprintf("[LISA] parameter memory changed: saved in lisa-pm.bin (the boot device %u)\n", pm[4] >> 4);
        }
    }
}

/* ---------------- the clock ----------------
 * The Pi has no clock of its own, so the real time comes from, in order: lisa.date= (and lisa.time=) in
 * cmdline.txt; otherwise the later of lisa-clock.txt, which this kernel rewrites every few minutes while the
 * Lisa runs, and the newest file on the card (a PC sets its date when it copies one there); otherwise
 * nothing, and the Lisa says its clock is not set. The COPS is given today as lisa_date.h's stand-in year,
 * or, with lisa.years=real (for a Lisa OS built with tools/lisa/edits/years.edits), as the real year.
 * The kernel keeps the real time (clock_base at counter clock_counter) and puts the COPS right when it has
 * drifted; when the Lisa sets its own clock, the real time moves by what the Lisa changed. */

#define CLOCK_CHECK_SECONDS 10
#define CLOCK_SAVE_SECONDS 300

static volatile int64_t clock_base;         /* the real time, seconds from 1970, at clock_counter */
static volatile uint64_t clock_counter;
static volatile int clock_known;
static uint32_t clock_sets_seen;
static uint64_t clock_next_check;
static uint64_t clock_next_save;
static volatile uint32_t clock_saves;
static volatile int clock_save_now;         /* core 0 asks core 3 to save at once (the Lisa set its clock) */

static int64_t clockNow(void)
{
    return clock_base + (int64_t)((psmac_counter() - clock_counter) / counterFrequency());
}

static void clockGive(struct LisaCops *cops, int64_t now)
{
    unsigned nibble, day, hour, minute, second;

    if (lisaDateToClock(now, &nibble, &day, &hour, &minute, &second)) {
        lisaCopsSetClock(cops, nibble, day, hour, minute, second);
    }
}

static int64_t copsSeconds(const struct LisaCops *cops)
{
    return lisaDateFromClock(cops->year, cops->day, cops->hour, cops->minute, cops->second);
}

static void cardClock(struct LisaMachine *m)
{
    const char *date = psmac_option("lisa.date");
    int64_t t = -1;
    const char *from = 0;
    char text[32];

    lisaDateRealYears(optionIs("lisa.years", "real"));

    if (date != 0) {
        t = lisaDateParse(date, psmac_option("lisa.time"));
        from = "lisa.date=";
        if (t < 0) {
            kprintf("[LISA] clock: lisa.date=%s is not a date (YYYY-MM-DD, with lisa.time=HH:MM)\n", date);
        }
    }
    if (t < 0 && card_file_count != 0) {
        int32_t n = psmac_card_read_file("lisa-clock.txt", (uint8_t *)text, sizeof(text) - 1);
        uint32_t stamp = psmac_card_root_newest();

        if (n >= 10) {
            text[n] = 0;
            for (int32_t i = 0; i < n; i++) {
                if (text[i] == '\n' || text[i] == '\r') {
                    text[i] = 0;
                }
            }
            t = lisaDateParse(text, 0);
            from = "lisa-clock.txt";
        }
        if (stamp != 0) {
            unsigned fdate = stamp >> 16, ftime = stamp & 0xffff;
            int64_t f = lisaDateSeconds(1980 + (int32_t)(fdate >> 9), (fdate >> 5) & 15, fdate & 31, ftime >> 11,
                                        (ftime >> 5) & 63, (ftime & 31) * 2);
            if (f > t) {
                t = f;
                from = "the newest file on the card";
            }
        }
    }
    unsigned nibble, day, hour, minute, second;
    if (t > 0 && lisaDateRealYearsOn() && !lisaDateToClock(t, &nibble, &day, &hour, &minute, &second)) {
        kprintf("[LISA] clock: lisa.years=real takes %u-%u only\n", LISA_YEARS_FIRST, LISA_YEARS_FIRST + 15);
    }
    if (t <= 0 || !lisaDateToClock(t, &nibble, &day, &hour, &minute, &second)) {
        kprintf("[LISA] clock: no date (lisa.date=YYYY-MM-DD in cmdline.txt, or set it in the Lisa): the Lisa will say its clock is not set\n");
        return;
    }
    clock_counter = psmac_counter();
    clock_base = t;
    clock_known = 1;
    clockGive(&m->cops, t);
    lisaDateFormat(t, text);
    text[19] = 0;
    if (lisaDateRealYearsOn()) {
        kprintf("[LISA] clock: %s from %s, the real year (lisa.years=real)\n", text, from);
    } else {
        kprintf("[LISA] clock: %s from %s; the Lisa is told %u, day %u, which has the same calendar\n", text,
                from, 1980 + nibble, day);
    }
}

/* Core 0, between slices */
static void clockService(void)
{
    struct LisaCops *cops = &machine->cops;
    uint64_t now = psmac_counter();

    if (cops->setting != 0) {
        return;
    }
    if (cops->clock_sets != clock_sets_seen) {
        char text[24];

        clock_sets_seen = cops->clock_sets;
        if (clock_known) {
            unsigned nibble, day, hour, minute, second;
            int64_t real = clockNow();

            if (lisaDateToClock(real, &nibble, &day, &hour, &minute, &second)) {
                clock_base = real + (copsSeconds(cops) - lisaDateFromClock(nibble, day, hour, minute, second));
                clock_counter = now;
            }
        } else {
            clock_base = copsSeconds(cops);     /* only the stand-in year is known: taken as it is */
            clock_counter = now;
            clock_known = 1;
        }
        lisaDateFormat(clock_base, text);
        text[19] = 0;
        kprintf("[LISA] clock: the Lisa set its clock; the real time is now taken as %s\n", text);
        clock_save_now = 1;
        clock_next_check = now + counterFrequency() * CLOCK_CHECK_SECONDS;
        return;
    }
    if (!clock_known || now < clock_next_check) {
        return;
    }
    clock_next_check = now + counterFrequency() * CLOCK_CHECK_SECONDS;
    unsigned nibble, day, hour, minute, second;
    if (lisaDateToClock(clockNow(), &nibble, &day, &hour, &minute, &second)) {
        int64_t drift = copsSeconds(cops) - lisaDateFromClock(nibble, day, hour, minute, second);

        if (drift > 2 || drift < -2) {
            lisaCopsSetClock(cops, nibble, day, hour, minute, second);   /* behind after a stall, or a new year */
        }
    }
}

/* Core 3: lisa-clock.txt every few minutes, so the next start goes on from about here */
static void clockSave(void)
{
    uint64_t now = psmac_counter();
    char text[24];

    if (!clock_known || !psmac_card_writable() || (!clock_save_now && now < clock_next_save)) {
        return;
    }
    unsigned n = lisaDateFormat(clockNow(), text);
    if (psmac_card_put_file("lisa-clock.txt", text, n) == 0) {
        clock_save_now = 0;
        clock_saves++;
        clock_next_save = now + counterFrequency() * CLOCK_SAVE_SECONDS;
    }
}

/* ---------------- the speed across starts ----------------
 * The speed chosen in the panel is kept in lisa-speed.txt: the choice on its first line, and on its second
 * the lisa.speed= that cmdline.txt had when it was chosen. At the next start the file wins while cmdline.txt
 * still says the same, so editing lisa.speed= in cmdline.txt is never overruled by an older choice. */

static uint32_t speedFromWord(const char *word, int *known)
{
    *known = 1;
    if (word[0] == 'm') {
        return 0;
    }
    if (word[0] >= '1' && word[0] <= '9') {
        uint32_t factor = (uint32_t)(word[0] - '0');
        return factor >= 8 ? 128 : factor >= 4 ? 64 : factor >= 2 ? 32 : 16;
    }
    *known = 0;
    return 16;
}

/* Core 0, at the start: cmdline.txt's lisa.speed=, or the card's lisa-speed.txt while that still agrees */
static const char *cardSpeed(void)
{
    const char *option = psmac_option("lisa.speed");
    const char *from = "the Lisa's own, with no lisa.speed=";
    char text[64];
    int known;
    unsigned n = 0;

    if (option != 0) {
        while (n < sizeof(speed_option_text) - 1 && option[n] > ' ') {
            speed_option_text[n] = option[n];
            n++;
        }
        speed_option_text[n] = 0;
        uint32_t speed = speedFromWord(speed_option_text, &known);
        if (known) {
            speed_wanted = speed;
            from = "lisa.speed=";
        }
    }
    if (card_file_count == 0) {
        return from;
    }
    int32_t got = psmac_card_read_file("lisa-speed.txt", (uint8_t *)text, sizeof(text) - 1);
    if (got <= 0) {
        return from;
    }
    text[got] = 0;
    char *said = 0;
    for (int32_t i = 0; i < got; i++) {
        if (text[i] == '\n' || text[i] == '\r' || text[i] == ' ') {
            text[i] = 0;
        }
    }
    for (int32_t i = 0; i + 11 <= got; i++) {
        if (memcmp(&text[i], "lisa.speed=", 11) == 0) {
            said = &text[i + 11];
            break;
        }
    }
    if (said == 0 || strcmp(said, speed_option_text) != 0) {
        kprintf("[LISA] lisa-speed.txt is for another lisa.speed= than cmdline.txt's: cmdline.txt wins\n");
        return from;
    }
    uint32_t speed = speedFromWord(text, &known);
    if (!known) {
        return from;
    }
    speed_wanted = speed;
    return "lisa-speed.txt (the panel's last choice)";
}

static int speedIndex(uint32_t speed16);

/* Core 3: once the Lisa has turned itself off, a line when everything it wrote is on the card */
static void offService(void)
{
    static int told;
    int psmac_card_idle(void);

    if (machine->cops.power) {
        told = 0;
        return;
    }
    if (told) {
        return;
    }
    for (uint32_t w = 0; w < PROFILE_SECTORS / 32; w++) {
        if (__atomic_load_n(&profile_dirty[w], __ATOMIC_ACQUIRE) != 0) {
            return;
        }
    }
    if (memcmp(&machine->fdc.ram[LISA_PM_OFFSET], pm_saved, LISA_PM_SIZE) != 0) {
        return;                                 /* parameter memory still to be saved */
    }
    if (psmac_card_idle()) {
        told = 1;
        kprintf("[LISA] the Lisa is off and everything is on the card: the Pi can be switched off\n");
    }
}

/* Core 3: lisa-speed.txt when the panel has changed the speed */
static void speedSave(void)
{
    char text[48];
    unsigned n = 0;

    if (!speed_save_now || !psmac_card_writable()) {
        return;
    }
    const char *word = speed_words[speedIndex(speed_wanted)];
    while (*word != 0) {
        text[n++] = *word++;
    }
    text[n++] = '\n';
    memcpy(&text[n], "lisa.speed=", 11);
    n += 11;
    for (const char *o = speed_option_text; *o != 0; o++) {
        text[n++] = *o;
    }
    text[n++] = '\n';
    speed_save_now = 0;
    if (psmac_card_put_file("lisa-speed.txt", text, n) == 0) {
        kprintf("[LISA] the speed saved in lisa-speed.txt\n");
    }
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
#define HID_F10 0x43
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

/* Core 0: a Lisa program (Aurora68's tool on the Office System's disk, tools/lisa/a68info) asked for a speed
 * through the information call. One of the panel's five is taken as the panel's own choice is, and kept in
 * lisa-speed.txt like it; anything else is refused, so a program cannot set what the panel could not undo. */
static void programSpeed(uint32_t asked)
{
    for (int i = 0; i < 5; i++) {
        if (speed_choices[i] == asked) {
            if (asked != speed_wanted) {
                speed_wanted = asked;
                kprintf("[LISA] a Lisa program: the 68000 at %s\n", i == 4 ? "the Pi's best" :
                        i == 0 ? "the Lisa's own 5 MHz" : i == 1 ? "2x" : i == 2 ? "4x" : "8x");
                speed_save_now = 1;
                panel_sequence++;
            }
            return;
        }
    }
    kprintf("[LISA] a Lisa program asked for the 68000 at %u/16 of the Lisa's own: not one of the panel's, left\n",
            asked);
}

/* What the information call says of the computer the Lisa runs on: the Pi's model by its board type, and this
 * kernel's commit */
static void describeHost(struct LisaMachine *m)
{
    extern int psmac_board_type(void);
    static char version[16] = "git:";
    static const struct {
        int type;
        uint16_t model;
        const char *name;
    } boards[] = {
        {0x08, 3, "Raspberry Pi 3 Model B"}, {0x0d, 3, "Raspberry Pi 3 Model B+"},
        {0x0e, 3, "Raspberry Pi 3 Model A+"}, {0x12, 3, "Raspberry Pi Zero 2 W"},
        {0x11, 4, "Raspberry Pi 4 Model B"}, {0x13, 4, "Raspberry Pi 400"},
        {0x14, 4, "Raspberry Pi Compute Module 4"},
    };
    const char *sha = GIT_SHA;
    int type = psmac_board_type();

    for (int i = 0; i < 7 && sha[i] != 0; i++) {
        version[4 + i] = sha[i];
        version[5 + i] = 0;
    }
    m->host_kind = LISA_HOST_PI;
    m->host_model = 0;
    m->host_name = "Raspberry Pi";
    m->host_version = version;
    for (unsigned i = 0; i < sizeof(boards) / sizeof(boards[0]); i++) {
        if (boards[i].type == type) {
            m->host_model = boards[i].model;
            m->host_name = boards[i].name;
        }
    }
}

/* ---------------- native ARM calls from Lisa programs ---------------- */

/* 14 December 2026. The owner asked that the Lisa reach the Pi's ARM as the Macintosh does (psmac_native.c,
 * sdk/native). A Lisa program's parameter block comes through the information call (lisa_board.h,
 * LISA_CALL_NATIVE); the Macintosh's machinery loads and runs the image at EL0 on this core while the Lisa stands
 * still. The Lisa's RAM is mapped once where EL0 reads and writes it, and a program's address is found in it
 * through the Lisa's MMU as the CPU has it at the call. lisa.native=off leaves all of it out;
 * lisa.native.limit=MS is how long one call may run (2000 unless given, 0 for no limit). */
static uint64_t native_ram_at;      /* the Lisa's RAM as EL0 sees it, or 0 */

static int nativeCopy(uint32_t logical, void *buf, uint32_t len, int to_guest)
{
    return lisaGuestCopy(machine, logical, buf, len, to_guest) ? 0 : 1;
}

static uint64_t nativePointer(uint32_t address, uint32_t len)
{
    uint32_t offset;

    if (native_ram_at == 0 || !lisaGuestSpan(machine, address, len, 0, &offset)) {
        return 0;
    }
    return native_ram_at + offset;
}

static int nativeBlock(struct LisaMachine *m, uint8_t *block)
{
    struct a68n_block b;
    int status;

    (void)m;
    memcpy(&b, block, sizeof(b));       /* the 68000's byte order is the kernel's */
    status = psmac_native_block(&b);
    b.status = (int16_t)status;
    memcpy(block, &b, sizeof(b));
    return status;
}

static void nativeStart(struct LisaMachine *m, uintptr_t ram_physical, uint32_t ram_bytes)
{
    static struct psmac_native_guest guest;
    uint32_t limit = 2000;
    const char *limit_option = psmac_option("lisa.native.limit");

    if (optionIs("lisa.native", "off")) {
        kprintf("[LISA] native ARM calls from Lisa programs: off (lisa.native=off)\n");
        return;
    }
    if (limit_option != 0 && limit_option[0] >= '0' && limit_option[0] <= '9') {
        limit = 0;
        for (const char *c = limit_option; *c >= '0' && *c <= '9' && limit < 100000000u; c++) {
            limit = limit * 10 + (uint32_t)(*c - '0');
        }
    }
    guest.copy = nativeCopy;
    guest.ptr = nativePointer;
    guest.ram = ram_bytes;
    psmac_native_guest_set(&guest, 1, limit);
    native_ram_at = psmac_native_guest_map(ram_physical, ram_bytes);
    if (native_ram_at == 0) {
        psmac_native_guest_set(&guest, 0, limit);
        kprintf("[LISA] native ARM calls from Lisa programs: off (no room for the arena)\n");
        return;
    }
    m->native = nativeBlock;
    m->host_native = 1;
    if (limit != 0) {
        kprintf("[LISA] native ARM calls from Lisa programs: on (core 0 at EL0, the Lisa waits; calls stopped after "
                "%u ms)\n", limit);
    } else {
        kprintf("[LISA] native ARM calls from Lisa programs: on (core 0 at EL0, the Lisa waits; no time limit)\n");
    }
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
        speed_save_now = 1;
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
            } else if (usage == HID_F10) {
                if (down) {
                    power_pressed = 1;              /* the power switch on the Lisa's front */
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
    int off_told = 0;

    uint32_t asks_seen = machine->speed_asks;

    startEventStream();
    for (;;) {
        /* a Lisa program asked for a speed through the information call (lisa_board.h) */
        if (machine->speed_asks != asks_seen) {
            asks_seen = machine->speed_asks;
            programSpeed(machine->speed_asked);
        }
        uint32_t wanted = speed_wanted;
        uint32_t speed = wanted != 0 ? wanted : adaptive;

        machine->speed_wanted = wanted;

        inputDrain();
        /* the power switch: on, the COPS tells Lisa OS, which puts everything away and turns the power off;
           off, the Lisa starts again. While it is off nothing runs, and the ProFile goes on to the card. */
        if (power_pressed) {
            power_pressed = 0;
            if (machine->cops.power) {
                lisaCopsPowerButton(&machine->cops);
                kprintf("[LISA] the power switch (F10): Lisa OS puts everything away and turns itself off\n");
            } else {
                lisaReset(machine);
                off_told = 0;
                epoch_counter = psmac_counter();
                epoch_cycles = machine->cycles;
                kprintf("[LISA] the power switch (F10): the Lisa starts\n");
            }
        }
        if (!machine->cops.power) {
            if (!off_told) {
                off_told = 1;
                kprintf("[LISA] the Lisa has turned itself off: the Pi can be switched off once the card is written "
                        "(a few seconds), or F10 starts the Lisa again\n");
            }
            __asm__ volatile("wfe");
            continue;
        }
        if (speed != machine->speed16) {
            lisaSetSpeed(machine, speed);
            speed_running = speed;
        }
        lisaRun(machine, SLICE_CYCLES);
        floppyService();
        clockService();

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
            machine->host_busy = (uint16_t)busy_percent;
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

    psmac_native_watch();       /* stops a native ARM call that runs past lisa.native.limit (psmac_native.c) */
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
    if (profile_handle >= 0 || floppy_count != 0) {
        int32_t in = floppy_in;
        kprintf("[LISA] disks: %s in the drive | ProFile %u blocks read, %u written, %u sectors to the card%s | "
                "parameter memory saved %u times\n", in >= 0 ? floppies[in].name : "nothing",
                machine->profile.reads, machine->profile.writes, profile_written_back,
                profile_failed ? " (the card refused some)" : "", pm_saves);
        if (floppy_save) {
            kprintf("[LISA] floppies: %u sectors of their images to the card%s\n", floppy_written_back,
                    floppy_failed ? " (the card refused some)" : "");
        }
    }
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
        if (card_file_count != 0) {
            cardService();
            clockSave();
            speedSave();
            offService();
        }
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
    const char *speed_from;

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
    findRoms((const uint8_t *)image, size, &roms);
    if (psmac_card_root_files(noteCardFile) == 0) {
        kprintf("[LISA] card: %u files in the root\n", card_file_count);
        cardRoms(&roms);
    } else {
        kprintf("[LISA] no SD card to read: ROMs from the container only, no disks\n");
    }
    if (roms.hi == 0 || roms.lo == 0) {
        park("No Lisa boot ROM (341-0175 and 341-0176) in the container or the card: the Lisa cannot start");
    }
    if (!optionIs("mac.display", "off")) {
        psmac_hdmi_early(image, size);
        psmac_hdmi_init(fb_width, fb_height);
    }
    /* lisa.ram=N (14 December 2026): 3 to 15 MiB in place of the Lisa's 2, for a Lisa OS built with the memory
     * rules (tools/lisa/edits/mem.edits, docs/29-lisa-source.md section 5), which will not start with 2; Apple's
     * own Lisa OS and the boot ROM see the first 2 MiB whatever is given here */
    uint32_t ram_megabytes = LISA_RAM_MAX >> 20;
    const char *ram_option = psmac_option("lisa.ram");
    if (ram_option != 0) {
        unsigned n = 0;

        for (const char *c = ram_option; *c >= '0' && *c <= '9' && n < 100; c++) {
            n = n * 10 + (unsigned)(*c - '0');
        }
        if (n >= LISA_RAM_MAX >> 20 && n <= LISA_RAM_LIMIT >> 20) {
            ram_megabytes = n;
        } else {
            kprintf("[LISA] lisa.ram=%s: 2 to %u (MiB); 2 it is\n", ram_option, LISA_RAM_LIMIT >> 20);
        }
    }
    uint32_t ram_bytes = ram_megabytes << 20;
    uintptr_t state_size = (sizeof(struct LisaMachine) + 0xfff) & ~(uintptr_t)0xfff;
    uintptr_t base = carve(ram_bytes + state_size);
    if (base == 0) {
        park("Not enough memory on this Pi for a Lisa");
    }
    uint8_t *ram = (uint8_t *)(KERNEL_ALIAS + base);
    machine = (struct LisaMachine *)(ram + ram_bytes);
    memset(ram, 0, ram_bytes);
    for (int i = 0; i < 8192; i++) {
        rom[2 * i] = roms.hi[i];
        rom[2 * i + 1] = roms.lo[i];
    }
    if (roms.vsrom != 0 && !optionIs("lisa.vsrom", "on")) {
        /* our reading of the video state ROM's serial number is not yet right: with it the boot ROM waits for ever
         * at $FE2DC6 (docs/28-lisa.md, section 14); without it the board makes the timing up and Lisa OS starts */
        kprintf("[LISA] the video state ROM is left out (lisa.vsrom=on uses it)\n");
        roms.vsrom = 0;
    }
    lisaInit(machine, ram, rom, roms.io, roms.vsrom);
    if (ram_bytes > LISA_RAM_MAX) {
        lisaSetRamSize(machine, ram_megabytes);
    }
    if (roms.io == 0) {
        kprintf("[LISA] no floppy controller ROM (341-0290): the Lisa starts without its floppy drive\n");
    }
    if (roms.prom != 0) {
        lisaFdcSetProm(&machine->fdc, roms.prom);
    } else {
        kprintf("[LISA] no floppy state machine PROM (342-0172): disks read as absent\n");
    }
    if (card_file_count != 0) {
        cardProfile(machine);
        cardFloppies();
        cardParameterMemory(machine);
    }
    cardClock(machine);
    const char *cpu_option = psmac_option("lisa.cpu");
    if (cpu_option != 0) {
        unsigned model = 0;
        const char *c = cpu_option;

        for (; *c >= '0' && *c <= '9'; c++) {
            model = model * 10 + (unsigned)(*c - '0');
        }
        if (model < 1000) {
            model += 68000;     /* lisa.cpu=020 as well as 68020 */
        }
        /* lisa.cpu=68020 gives the chip the 68000's exception frames and MOVE from SR in user mode, without which
         * Lisa OS stops (docs/28-lisa.md, section 15); lisa.cpu=68020-strict is the chip as it is;
         * lisa.cpu=68020-loader keeps the 68000's frames only for Apple's boot loader, for a Lisa OS built for the
         * 68020 (section 21) */
        int strict = (*c == '-' || *c == ',') && c[1] == 's';
        int loader = (*c == '-' || *c == ',') && c[1] == 'l';
        int compat = strict ? 0 : loader ? LISA_COMPAT_LOADER : LISA_COMPAT_ALL;

        if (model != 68000 && lisaSetCpu(machine, model)) {
            lisaSetCpuCompat(machine, compat);
            kprintf("[LISA] a %u in the 68000's place (lisa.cpu=), %s: a test, Lisa OS was written for the 68000\n",
                    model, strict ? "as it is" : loader ? "with the 68000's exception frames for the boot loader" :
                    "with the 68000's exception frames and MOVE from SR");
        } else if (model != 68000) {
            kprintf("[LISA] lisa.cpu=%s: 68000, 68010, 68020 or 68030; the 68000 it is\n", cpu_option);
        }
    }
    speed_from = cardSpeed();
    if (ram_bytes > LISA_RAM_MAX) {
        kprintf("[LISA] lisa.ram=%u: for a Lisa OS built with the memory rules; Apple's sees 2 MiB of it\n",
                ram_megabytes);
    }
    kprintf("[LISA] RAM %u MiB at Pi %p; the 68000 at %s, from %s; F12 opens the speed panel, F10 is the power switch\n",
            ram_megabytes, (void *)base,
            speed_wanted == 0 ? "the Pi's best" : speed_wanted == 16 ? "the Lisa's own 5 MHz" :
            speed_wanted == 32 ? "2x" : speed_wanted == 64 ? "4x" : "8x", speed_from);
    describeHost(machine);
    nativeStart(machine, base, ram_bytes);
    machine->speed_wanted = speed_wanted;
    lisaReset(machine);
    psmac_boot_mark("the Lisa's first instruction");
    __atomic_store_n(&services_ready, 1, __ATOMIC_RELEASE);
    run();
}
