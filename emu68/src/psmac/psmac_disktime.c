/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_disktime.c - the disk images at the speed of a period hard disk (mac.drive=, docs/08 item 187).
 *
 * Backstory (8 December 2026). With the 68k at a card's speed (psmac_accel.c) and Classic mode around it
 * (psmac_classic.c), the owner asked: "How can we account for our ram and disk speed being a lot faster than period".
 * The disk is the first half. PiDisk's volumes (the disk images on the SD card or in the container) answer as fast as
 * the Pi reads them: a block in microseconds, megabytes a second. A Mac of 1987 waited tens of milliseconds for its
 * drive to find a block and got the data at a few hundred KB a second, and software of the time, an installer or a
 * game loading its levels, was written for that.
 *
 * How it works. .PiDisk's Prime is synchronous: it posts a command in the block service's slot and spins until the
 * Pi answers (mac/pidisk.s), as the SE's own SCSI Manager waited on its drive. psmac_mbox.c asks here how long the
 * drive would have taken (psmac_disktime_ticks) and holds the answer back until then, counted from when the command
 * was taken, moving the progress word so the driver goes on waiting. Core 3 stays free in the meantime. The time is:
 *   - the command's overhead (the SCSI Manager, the driver and the drive's controller: OVERHEAD_US);
 *   - a seek over the distance from the last block. It grows with the square root of the distance, from
 *     track-to-track for the next cylinder to a full stroke, which is set so that the average over random pairs of
 *     cylinders (8/15 of the way, the mean of the square root of a random distance) is the drive's average seek;
 *   - the wait for the block to come under the head: the platters turn with the kernel's clock, so this is half a turn
 *     on average but exactly what the moment gives, and a Mac slow between two reads misses its sector and waits a
 *     whole turn, as on a drive without a buffer. A drive with a buffer (the ProDrives' 64 KB) reads ahead after a
 *     read, so a read that follows it comes from the buffer at the bus's rate, without seek or wait;
 *   - the transfer, at the drive's own rate or the Mac's SCSI's, whichever is lower.
 * An image larger than the drive is spread over the drive's cylinders, so a seek across it is a full stroke at most.
 * mac.drive.scale= (percent) stretches or shortens it all, for calibration against a real drive.
 *
 * The drives (the facts with their sources in docs/08 item 187). The SE's internal 20 MB drive and Apple's 20SC: a
 * MiniScribe 8425S, 68 ms average access and 5 Mbit/s off the platters in MiniScribe's brochure. Apple's 40SC and 80SC:
 * the Quantum ProDrive 40S and 80S, 19 ms average seek, 6 ms track to track, a 64 KB buffer and 1.25 MB/s off the
 * platters in Quantum's technical reference. Both turned at 3,600 rpm. The 8425S's track-to-track time is not in the
 * brochure: 20 ms is taken, as for the other stepper-motor drives of its class.
 * The Mac's SCSI (MacUser, February 1990, as Low End Mac quotes it): the Plus at most 2,104 kbit/s (263 KB/s), the SE
 * 5,248 kbit/s (656 KB/s), the Mac II 11,200 kbit/s (1,400 KB/s). The cards on the SE kept its SCSI: their 68030
 * still went through the SE's 5380 on the SE's bus.
 *
 * The choice. mac.drive= in cmdline.txt; over it the Aurora68 Accelerator panel's Disk page, which applies at once and
 * is kept in aurora68-accel.txt (disk=WORD, psmac_accel.c); in Classic mode with neither, the drive of the card's time.
 * mac.drive=pi (or nothing) is the Pi's own speed. USB disks are never held: they have their own pace.
 */
#include <stdint.h>
#include "psmac.h"
#include "psmb.h"

void kprintf(const char *format, ...);
const char *psmac_option(const char *key);
uint64_t psmac_counter(void);
int psmac_classic_on(void);                     /* psmac_classic.c */
int psmac_accel_current_card(void);             /* psmac_accel.c: cards[] index, or -1 */
int psmac_accel_card_year(int index);
int psmac_accel_save_settings(void);            /* psmac_accel.c: aurora68-accel.txt again; 1 written, 2 it cannot be */
extern int psmac_board_plus, psmac_board_se, psmac_board_solo;

#define OVERHEAD_US 2000u                       /* a command's overhead: the SCSI Manager, the driver, the controller */
#define BUS_PLUS_KBS 263u                       /* 2,104 kbit/s */
#define BUS_SE_KBS 656u                         /* 5,248 kbit/s */
#define BUS_II_KBS 1400u                        /* 11,200 kbit/s */
#define DEVICES 8                               /* PiDisk units followed (psmb.h: PSMB_MAX_BLKDEV and some) */

struct drive_model {
    const char *word;
    const char *label;
    const char *name;                           /* for the log */
    uint16_t year, mb;
    uint32_t seek_avg_us, seek_t2t_us;
    uint32_t rpm, media_kbs, cache_kb;
    uint32_t cylinders, heads, sectors;         /* the geometry: blocks to cylinders */
};

static const struct drive_model drives[] = {
    { "sc20", "Apple 20 MB, 1987 (MiniScribe)", "Apple's 20 MB drive (MiniScribe 8425S)", 1987, 20, 68000, 20000,
      3600, 625, 0, 615, 4, 17 },
    { "prodrive40", "Apple 40SC, 1988 (Quantum 40S)", "Apple's 40SC (Quantum ProDrive 40S)", 1988, 42, 19000, 6000,
      3600, 1250, 64, 834, 3, 35 },
    { "prodrive80", "Apple 80SC, 1988 (Quantum 80S)", "Apple's 80SC (Quantum ProDrive 80S)", 1988, 84, 19000, 6000,
      3600, 1250, 64, 834, 6, 35 },
};
#define DRIVE_COUNT ((int)(sizeof drives / sizeof drives[0]))
_Static_assert(sizeof drives / sizeof drives[0] <= PSMB_DRIVES_MAX, "the window lists every drive");

static volatile struct psmb_drives *page;
static int cur = -1;                            /* drives[], or -1: the Pi's own speed */
static int from;                                /* as struct psmb_drives.from */
static int explicit_choice;                     /* chosen in the panel or its file: written to aurora68-accel.txt */
static uint32_t bus_kbs = BUS_SE_KBS, scale = 100;
static int started;
static uint32_t poll_seq;

struct head {
    uint32_t next_lba;                          /* the block after the last one moved */
    uint32_t cylinder;
    int known;
    int read;                                   /* the last command was a read: the drive read ahead after it */
};
static struct head heads[DEVICES];

/* the meter: the drive's time and the KB moved in the current second */
static uint64_t meter_start, meter_busy_us, meter_bytes;

static int same_word(const char *a, const char *b)
{
    while (*a && *b) {
        char x = *a++;
        char y = *b++;
        if (x >= 'A' && x <= 'Z') {
            x = (char)(x - 'A' + 'a');
        }
        if (y >= 'A' && y <= 'Z') {
            y = (char)(y - 'A' + 'a');
        }
        if (x != y) {
            return 0;
        }
    }
    return *a == 0 && *b == 0;
}

static uint32_t number(const char *s)
{
    uint32_t n = 0;
    for (; s && *s >= '0' && *s <= '9' && n < 100000000u; s++) {
        n = n * 10u + (uint32_t)(*s - '0');
    }
    return n;
}

static inline uint64_t counter_frequency(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(v));
    return v & 0xffffffffu;
}

static uint32_t isqrt(uint64_t x)
{
    uint64_t r = 0;
    uint64_t bit = 1ull << 62;
    while (bit > x) {
        bit >>= 2;
    }
    while (bit) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return (uint32_t)r;
}

/* drives[] index of WORD, -1 for the Pi's own speed, -2 for a word not known */
static int drive_index(const char *word)
{
    if (!word || same_word(word, "pi") || same_word(word, "off") || same_word(word, "none")) {
        return -1;
    }
    for (int i = 0; i < DRIVE_COUNT; i++) {
        if (same_word(word, drives[i].word)) {
            return i;
        }
    }
    return -2;
}

static void copy_text(volatile char *to, const char *text, uint32_t cap)
{
    uint32_t i = 0;
    for (; text[i] && i + 1 < cap; i++) {
        to[i] = text[i];
    }
    for (; i < cap; i++) {
        to[i] = 0;
    }
}

static void log_choice(const char *why)
{
    if (cur < 0) {
        kprintf("[DISK] the disk images answer at the Pi's own speed (%s)\n", why);
        return;
    }
    const struct drive_model *d = &drives[cur];
    uint32_t rate = d->media_kbs < bus_kbs ? d->media_kbs : bus_kbs;
    kprintf("[DISK] the disk images answer as %s, %u: %u ms average seek, %u rpm, %u KB/s (%s's SCSI takes %u)%s "
            "(%s)\n", d->name, d->year, d->seek_avg_us / 1000u, d->rpm, rate,
            psmac_board_plus ? "the Plus" : (psmac_board_se || psmac_board_solo) ? "the SE" : "this Mac", bus_kbs,
            scale != 100 ? ", scaled" : "", why);
}

static void publish(int whole)
{
    volatile struct psmb_drives *p = page;
    if (!p) {
        return;
    }
    if (whole) {
        for (int i = 0; i < PSMB_DRIVES_MAX; i++) {
            volatile struct psmb_drive *e = &p->list[i];
            const struct drive_model *d = i < DRIVE_COUNT ? &drives[i] : 0;
            copy_text(e->word, d ? d->word : "", sizeof e->word);
            copy_text(e->label, d ? d->label : "", sizeof e->label);
            e->year = d ? d->year : 0;
            e->mb = d ? d->mb : 0;
            e->seek_avg_ms10 = d ? (uint16_t)(d->seek_avg_us / 100u) : 0;
            e->seek_t2t_ms10 = d ? (uint16_t)(d->seek_t2t_us / 100u) : 0;
            e->rpm = d ? (uint16_t)d->rpm : 0;
            e->media_kbs = d ? (uint16_t)d->media_kbs : 0;
            e->cache_kb = d ? (uint16_t)d->cache_kb : 0;
            e->res = 0;
        }
        p->count = (uint32_t)DRIVE_COUNT;
        p->bus_kbs = bus_kbs;
        p->scale = scale;
        p->board = psmac_board_plus ? 1u : (psmac_board_se || psmac_board_solo) ? 2u : 3u;
    }
    p->cur = (uint32_t)(cur + 1);
    p->from = (uint32_t)from;
    p->version = 1;
    __asm__ volatile("dmb ish" ::: "memory");
    p->magic = PSMB_DRIVES_MAGIC;
}

static void set_drive(int index, int why, const char *text)
{
    cur = index;
    from = why;
    for (int i = 0; i < DEVICES; i++) {
        heads[i].known = 0;
    }
    publish(0);
    log_choice(text);
}

/* core 3, once the options and the card's choice are known: mac.drive=, or Classic mode's drive of the card's time */
static void start(void)
{
    started = 1;
    const char *b = psmac_option("mac.drive.bus");
    bus_kbs = psmac_board_plus ? BUS_PLUS_KBS : (psmac_board_se || psmac_board_solo) ? BUS_SE_KBS : BUS_II_KBS;
    if (b && number(b) >= 50u && number(b) <= 100000u) {
        bus_kbs = number(b);
    }
    const char *s = psmac_option("mac.drive.scale");
    if (s && number(s) >= 10u && number(s) <= 1000u) {
        scale = number(s);
    }
    publish(1);
    const char *word = psmac_option("mac.drive");
    int index = drive_index(word);
    if (index == -2) {
        kprintf("[DISK] mac.drive=%s: not a drive this kernel knows (pi, sc20, prodrive40, prodrive80)\n", word);
        index = -1;
    }
    if (word) {
        set_drive(index, 1, "mac.drive in cmdline.txt");
        return;
    }
    if (psmac_classic_on()) {
        int year = psmac_accel_card_year(psmac_accel_current_card());
        int pick = year < 1989 ? 0 : year < 1991 ? 1 : 2;
        set_drive(pick, 3, "Classic mode: the drive of the card's time");
        return;
    }
    publish(0);
}

/* aurora68-accel.txt's disk= (psmac_accel.c, core 3): the panel's last choice, over cmdline.txt and Classic mode */
void psmac_disktime_from_file(const char *word)
{
    if (!started) {
        start();
    }
    int index = drive_index(word);
    if (index == -2) {
        kprintf("[DISK] aurora68-accel.txt: disk=%s is not a drive this kernel knows; left as it is\n", word);
        return;
    }
    explicit_choice = 1;
    set_drive(index, 2, "aurora68-accel.txt, the Aurora68 Accelerator panel's choice");
}

/* for aurora68-accel.txt: the word to keep, or 0 when nothing was chosen in the panel */
const char *psmac_disktime_saved_word(void)
{
    if (!explicit_choice) {
        return 0;
    }
    return cur < 0 ? "pi" : drives[cur].word;
}

/* psmac_mbox.c (core 3): the window's page for the panel */
void psmac_disktime_attach(uint8_t *win)
{
    page = (volatile struct psmb_drives *)(win + PSMB_OFF_DRIVES);
    page->magic = 0;
    if (started) {
        publish(1);
    }
}

/* how long a READ or WRITE of n blocks at lba on PiDisk unit dev (of dev_blocks blocks), taken at t0 (the kernel
   clock), keeps the drive, in the clock's ticks; 0 at the Pi's own speed. Moves the unit's head and the meter. Core 3.
   The platters turn with the kernel's clock, so the half turn is not an average: a command that comes when its sector
   has just gone by waits for it to come round, as a Mac that was slow between two reads did on a drive without a
   buffer (what interleave was for). A drive with a buffer reads ahead after a read: the next blocks, up to the
   buffer's size, come from it at the bus's rate. */
uint64_t psmac_disktime_ticks(int dev, uint32_t dev_blocks, int write, uint32_t lba, uint32_t n, uint64_t t0)
{
    if (!started) {
        start();
    }
    if (cur < 0 || n == 0) {
        return 0;
    }
    const struct drive_model *d = &drives[cur];
    struct head *h = &heads[dev >= 0 && dev < DEVICES ? dev : DEVICES - 1];
    uint64_t frequency = counter_frequency();
    uint64_t drive_blocks = (uint64_t)d->cylinders * d->heads * d->sectors;
    uint64_t span = dev_blocks > drive_blocks ? dev_blocks : drive_blocks;
    uint64_t at = (uint64_t)lba * drive_blocks / span;           /* the block on the drive's own geometry */
    uint32_t cylinder = (uint32_t)(at / ((uint64_t)d->heads * d->sectors));
    uint32_t sector = (uint32_t)(at % d->sectors);
    uint32_t rate = d->media_kbs < bus_kbs ? d->media_kbs : bus_kbs;
    uint64_t us = OVERHEAD_US;
    uint32_t cache_blocks = d->cache_kb * 2u;
    int buffered = !write && h->known && h->read && lba == h->next_lba && n <= cache_blocks;
    if (buffered) {
        rate = bus_kbs;                         /* read ahead into the buffer while the Mac was busy */
    } else {
        uint32_t distance = !h->known ? d->cylinders / 3u
                                      : cylinder > h->cylinder ? cylinder - h->cylinder : h->cylinder - cylinder;
        if (distance) {
            /* full stroke: the average is 8/15 of the way from track-to-track to it */
            uint64_t full = d->seek_t2t_us + (uint64_t)(d->seek_avg_us - d->seek_t2t_us) * 15u / 8u;
            uint64_t fraction = ((uint64_t)(distance - 1u) << 20) / (d->cylinders > 1 ? d->cylinders - 1u : 1u);
            us += d->seek_t2t_us + (full - d->seek_t2t_us) * isqrt(fraction) / 1024u;
        }
        uint64_t turn = 60000000u / d->rpm;
        uint64_t arrive = t0 * 1000000u / frequency + us;        /* when the head is over the track, in microseconds */
        uint64_t under = arrive % turn;                          /* where the platters are then */
        uint64_t wanted = (uint64_t)sector * turn / d->sectors;   /* where the block is */
        us += (wanted + turn - under) % turn;
    }
    us += (uint64_t)n * 512u * 1000000u / ((uint64_t)rate * 1024u);
    us = us * scale / 100u;
    h->known = 1;
    h->read = !write;
    h->next_lba = lba + n;
    h->cylinder = (uint32_t)((uint64_t)(lba + n - 1u) * drive_blocks / span / ((uint64_t)d->heads * d->sectors));
    meter_busy_us += us;
    meter_bytes += (uint64_t)n * 512u;
    if (page) {
        page->cmds++;
        page->blocks += n;
        page->last_us = (uint32_t)us;
        page->last_blocks = n;
    }
    return us * frequency / 1000000u;
}

/* core 3, from psmac_mbox_poll: the panel's choice, and the meter */
void psmac_disktime_poll(void)
{
    if (!started) {
        start();
    }
    volatile struct psmb_drives *p = page;
    if (!p) {
        return;
    }
    if (p->magic != PSMB_DRIVES_MAGIC) {
        publish(1);                             /* the window was cleared (a 68k reset) */
    }
    uint64_t now = psmac_counter();
    uint64_t frequency = counter_frequency();
    if (meter_start == 0 || now < meter_start) {
        meter_start = now;
    } else if (now - meter_start >= frequency) {
        uint64_t us = (now - meter_start) * 1000000u / frequency;
        p->busy_pm = (uint32_t)(meter_busy_us * 1000u / (us ? us : 1u));
        if (p->busy_pm > 1000u) {
            p->busy_pm = 1000u;
        }
        p->kbs_now = (uint32_t)(meter_bytes * 1000000u / 1024u / (us ? us : 1u));
        meter_start = now;
        meter_busy_us = 0;
        meter_bytes = 0;
    }
    if (poll_seq) {
        p->saved = (uint32_t)psmac_accel_save_settings();
        __asm__ volatile("dmb ish" ::: "memory");
        p->ack_seq = poll_seq;
        poll_seq = 0;
        return;
    }
    uint32_t seq = p->req_seq;
    if (seq == p->ack_seq) {
        return;
    }
    uint32_t want = p->req_drive;
    int index = want >= 1 && want <= (uint32_t)DRIVE_COUNT ? (int)want - 1 : -1;
    explicit_choice = 1;
    set_drive(index, 2, "the Aurora68 Accelerator panel");
    poll_seq = seq;                             /* the file on the next pass, then the answer */
}
