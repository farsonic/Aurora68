/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_period.c - the period machine: a Macintosh SE with an accelerator card of its time, as it was (docs/08 item
 * 186).
 *
 * Backstory (8 December 2026). With the accelerator cards' speeds in (psmac_accel.c, item 185), the owner asked for
 * the rest of the machine to follow: "be able to disable things such as BT, Wifi etc that aren't period accurate",
 * "restrict them from running specific amounts of RAM as well as restrictions on realistic OS versions when in period
 * correct mode", and to make the control panel "as user friendly and comprehensive as possible". Aurora68 gives the
 * SE 128 MB, a second screen, 16-bit sound, WiFi, Bluetooth and USB; a 1990 owner with a Mercury card had 4 MB, the
 * SE's own screen and speaker, and System 6 or 7.
 *
 * What it does. The Aurora68 Accelerator panel (mac/accelcp) writes aurora68-period.txt on the SD card, one line:
 *     period=on ram=4 os=enforce fpu=no off=wifi,bt,hdmi,sound,hdmiaudio,video,usbdisk,exchange,remote,pointer
 * At the next start, on core 0 before any option is read (psmac_setup_memory, after debug-once.txt), the kernel turns
 * that into options and sets them over cmdline.txt's in the boot arguments it was given, so every part of the kernel
 * that reads an option sees the period machine's, and cmdline.txt itself is never changed (turning period mode off is
 * one word in the file). The card is the accelerator's (aurora68-accel.txt's card, else cmdline.txt's mac.accel=, else
 * the SE's own 68000), and gives the rest:
 *     mac.accel=CARD                    the card from the first instruction;
 *     mac.ram=N                         the memory asked for, at most what a Mac with that card had;
 *     mac.fpu=exact|none                the card's FPU: a 68882 if one came with it, or if its socket was filled;
 *     wifi=off bt=off usb=off eth=off   each of what off= names, as the ALICE_PER_* bits say (alice_psmac.h);
 *     mac.hdmi=mirror mac.sndcard=off mac.audio=off mac.video=off mac.usbdisk=off mac.exchange=off remote=off
 *     mac.pointer=classic mac.wheel=off
 * A start that is going to be Setup and Recovery leaves the file alone (psmac_recovery_expected), so the recovery
 * page, its WiFi and its keyboard menu are always there to turn period mode off. With mac.cpu=ppc nothing is applied:
 * the period machine is a 68k Mac.
 *
 * The System. Each card carries the newest System it ran (psmac_accel.c: 7.1 for most cards, whose makers stopped there, up to
 * the SE/30). Core 3 reads SysVersion ($15A) as each start of the Mac goes on (it is zeroed at each 68k RESET, so the
 * first value after that is the System starting). One newer than the machine's: with os=warn, the panel and the log
 * say so; with os=enforce (the default) the Mac is not started from it, as an SE would not have been. The disk it came
 * from is known by its boot blocks (psmac_mbox.c's boot_note: the last image whose 'LK' the Start Manager read); its
 * 'LK' is hidden from then until the Pi restarts and the 68k restarts at once, so the Start Manager passes over it to
 * the next disk, and the File Manager mounts it as a data disk. When no other System starts within LENIENT_S (no
 * other startup disk: the Mac would sit at the question-mark disk), the refused one is started after all, with the
 * panel saying so, rather than leaving a Mac that can do nothing. A disk that is not one of the card's images (a real
 * SCSI disk, BlueSCSI) cannot be passed over this way: it is named in the panel and the log, as with os=warn.
 */
#include <stdint.h>
#include "psmac.h"
#include "psmac_cmdline.h"
#include "../alice/alice_psmac.h"
#include "devicetree.h"
#include "M68k.h"

void kprintf(const char *format, ...);
const char *psmac_option(const char *key);
uint64_t psmac_counter(void);
uint8_t *psmac_mac_ram_ptr(void);
uint32_t psmac_mac_ram_mb(void);
int psmac_card_early(void);
int psmac_card_put_file(const char *name, const char *text, uint32_t len);
int32_t psmac_card_read_file(const char *name, uint8_t *buf, uint32_t max);
int psmac_card_writable(void);
int psmac_recovery_expected(void);
int psmac_ppc_active(void);
int psmac_mbox_boot_dev(char *name, uint32_t cap);
void psmac_mbox_boot_hide(int bi, int hide);
int psmac_accel_card_find(const char *word);
const char *psmac_accel_card_word(int i);
const char *psmac_accel_card_name(int i);
int psmac_accel_card_facts(int i, uint32_t *ram_max_mb, uint32_t *os_max, int *fpu);
extern volatile uint32_t psmac_input_seen;
extern struct M68KState *__m68k_state;

#define PERIOD_FILE "aurora68-period.txt"
#define ACCEL_FILE "aurora68-accel.txt"
#define LENIENT_S 45u                       /* after a refusal, the seconds within which another System must start */
#define RAM_MAX_MB 128u
#define OFF_ALL ((1u << ALICE_PER_COUNT) - 1u)
/* the default when period mode is turned on: everything the Pi adds, but a wired port (the SE's Ethernet cards) */
#define OFF_DEFAULT (OFF_ALL & ~ALICE_PER_ETH)

struct period_settings {
    uint32_t on, ram_mb, off, os, fpu;      /* ram_mb 0: the most the card took */
};

/* the names in off=, in ALICE_PER_* bit order, and the options each sets */
static const char *const feature_word[ALICE_PER_COUNT] = {
    "wifi", "bt", "usb", "eth", "hdmi", "sound", "hdmiaudio", "video", "usbdisk", "exchange", "remote", "pointer"
};
struct overlay_word {
    const char *key;
    const char *value;
};
static const struct overlay_word feature_options[ALICE_PER_COUNT][2] = {
    { { "wifi", "off" }, { 0, 0 } },
    { { "bt", "off" }, { 0, 0 } },
    { { "usb", "off" }, { 0, 0 } },
    { { "eth", "off" }, { 0, 0 } },
    { { "mac.hdmi", "mirror" }, { 0, 0 } },
    { { "mac.sndcard", "off" }, { 0, 0 } },
    { { "mac.audio", "off" }, { 0, 0 } },
    { { "mac.video", "off" }, { 0, 0 } },
    { { "mac.usbdisk", "off" }, { 0, 0 } },
    { { "mac.exchange", "off" }, { 0, 0 } },
    { { "remote", "off" }, { 0, 0 } },
    { { "mac.pointer", "classic" }, { "mac.wheel", "off" } },
};

/* what the file holds (saved), what this start runs (running) */
static struct period_settings saved = { 0, 0, OFF_DEFAULT, ALICE_PER_OS_ENFORCE, 0 };
static struct period_settings running;
static int running_card = -1;               /* psmac_accel.c's index */
static uint32_t running_limit;              /* the newest System of running_card */
static uint32_t flags;                      /* ALICE_PER_F_* */
static char boot_args[4096];                /* the boot arguments with the period machine's options */

/* the System's watch (core 3), and core 0's mark of each 68k RESET */
static volatile uint32_t resets;
static uint32_t resets_seen = ~0u;
static uint32_t sysversion;                 /* this start's, 0 not yet */
static uint32_t refused;                    /* a SysVersion refused since the Pi started */
static char refused_disk[32];
static int refused_dev = -1;
static uint64_t refused_at;                 /* when the 68k was restarted after the refusal; 0 none pending */
static uint32_t lenient;                    /* no other System started: the refused one was let through */

/* the panel's requests */
static uint32_t ack_seq, file_state;        /* file_state: 1 written to the card, 2 it cannot be */

static inline uint64_t counter_frequency(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(v));
    return v & 0xffffffffu;
}

static uint32_t text_length(const char *s)
{
    uint32_t n = 0;
    while (s[n]) {
        n++;
    }
    return n;
}

static int same_text(const char *a, uint32_t an, const char *b)
{
    uint32_t i = 0;
    for (; i < an && b[i]; i++) {
        char x = a[i];
        if (x >= 'A' && x <= 'Z') {
            x = (char)(x - 'A' + 'a');
        }
        if (x != b[i]) {
            return 0;
        }
    }
    return i == an && b[i] == 0;
}

static uint32_t decimal(const char *s)
{
    uint32_t n = 0;
    while (*s >= '0' && *s <= '9' && n < 100000u) {
        n = n * 10u + (uint32_t)(*s++ - '0');
    }
    return n;
}

/* SysVersion as text: 0x0755 -> "7.5.5", 0x0710 -> "7.1" */
static void version_text(uint32_t v, char *out)
{
    uint32_t k = 0;
    uint32_t major = (v >> 8) & 0xffu;
    if (major >= 0x10) {
        out[k++] = (char)('0' + (major >> 4));
    }
    out[k++] = (char)('0' + (major & 15u));
    out[k++] = '.';
    out[k++] = (char)('0' + ((v >> 4) & 15u));
    if (v & 15u) {
        out[k++] = '.';
        out[k++] = (char)('0' + (v & 15u));
    }
    out[k] = 0;
}

/* ---- the file ---- */

static void parse_off(const char *v, uint32_t *off)
{
    uint32_t mask = 0;
    while (*v) {
        const char *w = v;
        while (*v && *v != ',') {
            v++;
        }
        for (int i = 0; i < ALICE_PER_COUNT; i++) {
            if (same_text(w, (uint32_t)(v - w), feature_word[i])) {
                mask |= 1u << i;
            }
        }
        if (same_text(w, (uint32_t)(v - w), "none")) {
            mask = 0;
        }
        if (*v == ',') {
            v++;
        }
    }
    *off = mask;
}

static void settings_parse(const char *t, uint32_t n, struct period_settings *s)
{
    char v[160];
    if (pcl_get(t, n, "period", v, sizeof v) == 1) {
        s->on = same_text(v, text_length(v), "on") || same_text(v, text_length(v), "1");
    }
    if (pcl_get(t, n, "ram", v, sizeof v) == 1) {
        s->ram_mb = decimal(v);
        if (s->ram_mb > RAM_MAX_MB) {
            s->ram_mb = RAM_MAX_MB;
        }
    }
    if (pcl_get(t, n, "os", v, sizeof v) == 1) {
        uint32_t l = text_length(v);
        s->os = same_text(v, l, "off") ? ALICE_PER_OS_OFF : same_text(v, l, "warn") ? ALICE_PER_OS_WARN
                                                                                        : ALICE_PER_OS_ENFORCE;
    }
    if (pcl_get(t, n, "fpu", v, sizeof v) == 1) {
        s->fpu = same_text(v, text_length(v), "yes") || same_text(v, text_length(v), "1");
    }
    if (pcl_get(t, n, "off", v, sizeof v) == 1) {
        parse_off(v, &s->off);
    }
}

static uint32_t settings_text(const struct period_settings *s, char *t, uint32_t cap)
{
    uint32_t k = 0;
#define PUT(str)                                                                                                       \
    do {                                                                                                               \
        for (const char *p_ = (str); *p_ && k + 1 < cap; p_++) {                                                       \
            t[k++] = *p_;                                                                                              \
        }                                                                                                              \
    } while (0)
    PUT("period=");
    PUT(s->on ? "on" : "off");
    PUT(" ram=");
    char d[12];
    int nd = 0;
    uint32_t x = s->ram_mb;
    do {
        d[nd++] = (char)('0' + x % 10u);
        x /= 10u;
    } while (x);
    while (nd && k + 1 < cap) {
        t[k++] = d[--nd];
    }
    PUT(" os=");
    PUT(s->os == ALICE_PER_OS_OFF ? "off" : s->os == ALICE_PER_OS_WARN ? "warn" : "enforce");
    PUT(" fpu=");
    PUT(s->fpu ? "yes" : "no");
    PUT(" off=");
    int any = 0;
    for (int i = 0; i < ALICE_PER_COUNT; i++) {
        if (s->off & (1u << i)) {
            if (any) {
                PUT(",");
            }
            PUT(feature_word[i]);
            any = 1;
        }
    }
    if (!any) {
        PUT("none");
    }
    PUT("\n");
#undef PUT
    t[k] = 0;
    return k;
}

/* ---- core 0, before any option is read ---- */

static int compact_board(const char *args, uint32_t n)
{
    char v[16];
    if (pcl_get(args, n, "mac.board", v, sizeof v) != 1) {
        return 0;
    }
    uint32_t l = text_length(v);
    return same_text(v, l, "se") || same_text(v, l, "plus") || same_text(v, l, "512ke") || same_text(v, l, "512k") ||
           same_text(v, l, "128k");
}

static int set_word(uint32_t *len, const char *key, const char *value)
{
    static char tmp[sizeof boot_args];
    int r = pcl_set(boot_args, *len, tmp, sizeof boot_args - 1, key, value);
    if (r < 0) {
        kprintf("[PERIOD] %s=%s could not be set (%s)\n", key, value, r == -1 ? "the boot arguments are full" : "bad");
        return -1;
    }
    for (int i = 0; i < r; i++) {
        boot_args[i] = tmp[i];
    }
    boot_args[r] = 0;
    *len = (uint32_t)r;
    return 0;
}

/* the card of the period machine: aurora68-accel.txt's, else cmdline.txt's, else the SE's own 68000 */
static int period_card(void)
{
    static char t[256];
    char v[16];
    int32_t n = psmac_card_read_file(ACCEL_FILE, (uint8_t *)t, sizeof t - 1);
    int index = -1;
    if (n > 0 && pcl_get(t, (uint32_t)n, "card", v, sizeof v) == 1) {
        index = psmac_accel_card_find(v);
    }
    if (index < 0) {
        index = psmac_accel_card_find(psmac_option("mac.accel"));
    }
    if (index < 0) {
        index = psmac_accel_card_find("se");
    }
    return index;
}

void psmac_period_early(const void *initramfs, uint32_t len)
{
    const uint8_t *p = initramfs;
    const char *o = psmac_option("mac.cardearly");
    int container = len > 6 && p[0] == '0' && p[1] == '7' && p[2] == '0' && p[3] == '7' && p[4] == '0' && p[5] == '1';
    if ((!container && !(o && o[0] == '1')) || psmac_card_early()) {
        return;                             /* no card to read (a bare-ROM testbed run, psmac_hdmi_early's rule) */
    }
    static char t[512];
    int32_t n = psmac_card_read_file(PERIOD_FILE, (uint8_t *)t, sizeof t - 1);
    if (n <= 0) {
        return;
    }
    t[n] = 0;
    settings_parse(t, (uint32_t)n, &saved);
    if (!saved.on) {
        kprintf("[PERIOD] %s: period mode is off\n", PERIOD_FILE);
        return;
    }
    if (psmac_ppc_active()) {
        flags |= ALICE_PER_F_PPC;
        kprintf("[PERIOD] %s asks for the period machine, but mac.cpu=ppc: it is a 68k Mac, not applied\n", PERIOD_FILE);
        return;
    }
    if (psmac_recovery_expected()) {
        flags |= ALICE_PER_F_RECOVERY;
        kprintf("[PERIOD] a recovery start: the period machine is not applied (WiFi and the rest stay as cmdline.txt "
                "has them)\n");
        return;
    }
    of_node_t *c = dt_find_node("/chosen");
    of_property_t *pp = c ? dt_find_property(c, "bootargs") : 0;
    if (!pp || !pp->op_value) {
        kprintf("[PERIOD] no boot arguments to set the period machine's options in\n");
        return;
    }
    const char *args = pp->op_value;
    uint32_t an = text_length(args);
    if (an + 1 > sizeof boot_args) {
        return;
    }
    for (uint32_t i = 0; i <= an; i++) {
        boot_args[i] = args[i];
    }
    if (compact_board(boot_args, an)) {
        flags |= ALICE_PER_F_COMPACT;
    }
    int card = period_card();
    uint32_t ram_max = 4, limit = 0x0755;
    int fpu = 0;
    psmac_accel_card_facts(card, &ram_max, &limit, &fpu);
    uint32_t ram = saved.ram_mb ? saved.ram_mb : ram_max;
    if (ram > ram_max) {
        ram = ram_max;
    }
    if (ram < 1) {
        ram = 1;
    }
    char ram_text[8];
    {
        uint32_t k = 0, x = ram;
        char d[8];
        int nd = 0;
        do {
            d[nd++] = (char)('0' + x % 10u);
            x /= 10u;
        } while (x);
        while (nd) {
            ram_text[k++] = d[--nd];
        }
        ram_text[k] = 0;
    }
    int with_fpu = fpu == 1 || (fpu == 2 && saved.fpu);
    int bad = set_word(&an, "mac.accel", psmac_accel_card_word(card));
    bad |= set_word(&an, "mac.ram", ram_text);
    bad |= set_word(&an, "mac.fpu", with_fpu ? "exact" : "none");
    for (int i = 0; i < ALICE_PER_COUNT; i++) {
        if (!(saved.off & (1u << i))) {
            continue;
        }
        if (i == 4 && !(flags & ALICE_PER_F_COMPACT)) {
            continue;                       /* the HDMI screen is the only one off a compact Mac */
        }
        for (int k = 0; k < 2 && feature_options[i][k].key; k++) {
            bad |= set_word(&an, feature_options[i][k].key, feature_options[i][k].value);
        }
    }
    if (bad) {
        kprintf("[PERIOD] the period machine is not applied: cmdline.txt's options stay as they are\n");
        return;
    }
    pp->op_value = boot_args;
    pp->op_length = an + 1;
    running = saved;
    running.ram_mb = ram;
    running.fpu = (uint32_t)with_fpu;
    running_card = card;
    {   /* mac.period.limit=0700 (hexadecimal SysVersion): a lower limit, for testing os= with the System at hand */
        const char *l = psmac_option("mac.period.limit");
        uint32_t v = 0;
        for (; l && *l; l++) {
            uint32_t d = *l >= '0' && *l <= '9' ? (uint32_t)(*l - '0') : *l >= 'a' && *l <= 'f' ? (uint32_t)(*l - 'a' + 10) : 99;
            if (d > 15) {
                break;
            }
            v = v * 16 + d;
        }
        if (v) {
            limit = v;
        }
    }
    running_limit = limit;
    char sv[8];
    version_text(limit, sv);
    char shown[96];
    uint32_t k = 0;
    shown[0] = 0;
    for (int i = 0; i < ALICE_PER_COUNT && k + 12 < sizeof shown; i++) {
        if (saved.off & (1u << i)) {
            for (const char *w = feature_word[i]; *w; w++) {
                shown[k++] = *w;
            }
            shown[k++] = ' ';
        }
    }
    shown[k ? k - 1 : 0] = 0;
    kprintf("[PERIOD] the period machine (%s): %s, %u MB, FPU %s, System up to %s (%s); off: %s\n", PERIOD_FILE,
            psmac_accel_card_name(card), ram, with_fpu ? "a 68882" : "none", sv,
            saved.os == ALICE_PER_OS_OFF ? "not looked at" : saved.os == ALICE_PER_OS_WARN ? "named if newer"
                                                                                           : "a newer one not started",
            k ? shown : "nothing");
}

/* core 0, at each 68k RESET (psmac_bus.c, through psmac_startup_reset): a new start of the Mac, whose System is not
   known until it sets SysVersion again */
void psmac_period_reset(void)
{
    if (!running.on) {
        return;
    }
    volatile uint8_t *ram = psmac_mac_ram_ptr();
    if (ram) {
        ram[0x15a] = 0;
        ram[0x15b] = 0;
    }
    __atomic_store_n(&resets, resets + 1u, __ATOMIC_RELEASE);
}

int psmac_period_on(void)
{
    return (int)running.on;
}

/* ---- core 3 ---- */

static void restart_mac(void)
{
    if (__m68k_state) {
        __atomic_store_n(&__m68k_state->INTF.RESET, 1, __ATOMIC_RELEASE);
    }
}

static void watch_system(void)
{
    uint32_t r = __atomic_load_n(&resets, __ATOMIC_ACQUIRE);
    if (r != resets_seen) {
        resets_seen = r;
        sysversion = 0;
    }
    volatile uint8_t *ram = psmac_mac_ram_ptr();
    uint32_t v = ram ? (uint32_t)ram[0x15a] << 8 | ram[0x15b] : 0;
    if (refused_at && !sysversion && v == 0) {
        uint64_t f = counter_frequency();
        if (psmac_counter() - refused_at > (uint64_t)LENIENT_S * f) {
            /* nothing else started: the refused disk after all */
            char rv[8];
            version_text(refused, rv);
            kprintf("[PERIOD] no other System started within %u s: %s (System %s) is started after all; the panel says "
                    "so\n", LENIENT_S, refused_disk, rv);
            lenient = 1;
            refused_at = 0;
            psmac_mbox_boot_hide(refused_dev, 0);
            restart_mac();
        }
        return;
    }
    if (sysversion || v < 0x0100 || v > 0x0fff || (v & 0xf0u) > 0x90u || (v & 0x0fu) > 9u) {
        return;                             /* known already, or not a System's version yet */
    }
    sysversion = v;
    refused_at = 0;
    char sv[8], lim[8];
    version_text(v, sv);
    version_text(running_limit, lim);
    if (v <= running_limit || running.os == ALICE_PER_OS_OFF) {
        kprintf("[PERIOD] System %s starting%s\n", sv, v <= running_limit ? "" : " (newer than the machine's, not looked at)");
        return;
    }
    char disk[32];
    int dev = psmac_mbox_boot_dev(disk, sizeof disk);
    if (running.os == ALICE_PER_OS_WARN || lenient || dev < 0) {
        kprintf("[PERIOD] System %s is newer than %s ran (%s at most)%s%s\n", sv, psmac_accel_card_name(running_card),
                lim, dev < 0 && running.os == ALICE_PER_OS_ENFORCE && !lenient
                         ? ": its disk is not one of the card's images, so it cannot be passed over (named only)"
                         : "",
                lenient ? ": started all the same (no other startup disk)" : "");
        if (!lenient) {
            refused = v;
            refused_dev = -1;
            for (uint32_t i = 0; i < sizeof refused_disk; i++) {
                refused_disk[i] = dev >= 0 ? disk[i] : 0;
            }
        }
        return;
    }
    refused = v;
    refused_dev = dev;
    for (uint32_t i = 0; i < sizeof refused_disk; i++) {
        refused_disk[i] = disk[i];
    }
    kprintf("[PERIOD] System %s on %s is newer than %s ran (%s at most): not started from, as the SE would not have "
            "been. The disk stays as a data disk until the Pi restarts; the Mac starts again\n",
            sv, disk, psmac_accel_card_name(running_card), lim);
    psmac_mbox_boot_hide(dev, 1);
    refused_at = psmac_counter();
    restart_mac();
}

static void take_request(volatile struct alice_accel_set *b)
{
    uint32_t seq = b->preq_seq;
    if (seq == ack_seq) {
        return;
    }
    struct period_settings s;
    s.on = b->preq_on ? 1u : 0u;
    s.ram_mb = b->preq_ram_mb > RAM_MAX_MB ? RAM_MAX_MB : b->preq_ram_mb;
    s.off = b->preq_off & OFF_ALL;
    s.os = b->preq_os <= ALICE_PER_OS_ENFORCE ? b->preq_os : ALICE_PER_OS_ENFORCE;
    s.fpu = b->preq_fpu ? 1u : 0u;
    static char t[256];
    uint32_t n = settings_text(&s, t, sizeof t);
    int ok = psmac_card_writable() && psmac_card_put_file(PERIOD_FILE, t, n) == 0;
    if (ok) {
        saved = s;
    }
    file_state = ok ? 1u : 2u;
    t[n ? n - 1 : 0] = 0;
    kprintf("[PERIOD] from the next start (the Aurora68 Accelerator panel): %s%s\n", t,
            ok ? "" : " - not kept: no writable SD card");
    ack_seq = seq;
}

void psmac_period_poll(volatile struct alice_accel_set *b)
{
    if (running.on) {
        watch_system();
    }
    if (!b) {
        return;
    }
    if (b->magic != ALICE_IN_ACC_MAGIC) {
        ack_seq = b->preq_seq;              /* a fresh block (a 68k reset): nothing asked */
    }
    take_request(b);
    b->p_on = running.on;
    b->p_card = (uint32_t)(running.on ? running_card + 1 : 0);
    b->p_ram_mb = running.on ? running.ram_mb : 0;
    b->p_off = running.on ? running.off : 0;
    b->p_os = running.on ? running.os : 0;
    b->p_fpu = running.on ? running.fpu : 0;
    b->p_sysversion = sysversion;
    b->p_limit = running_limit;
    b->p_refused = refused;
    for (uint32_t i = 0; i < sizeof b->p_refused_disk; i++) {
        b->p_refused_disk[i] = refused_disk[i];
    }
    b->p_lenient = lenient;
    b->p_input = psmac_input_seen;
    b->p_flags = flags | (psmac_card_writable() ? 0 : ALICE_PER_F_NOCARD);
    b->p_ram_now = psmac_mac_ram_mb();
    b->s_on = saved.on;
    b->s_ram_mb = saved.ram_mb;
    b->s_off = saved.off;
    b->s_os = saved.os;
    b->s_fpu = saved.fpu;
    b->p_saved = file_state;
    __asm__ volatile("dmb ish" ::: "memory");
    b->pack_seq = ack_seq;
}
