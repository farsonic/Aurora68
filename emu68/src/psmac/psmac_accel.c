/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_accel.c - the 68k at the speed of a period accelerator card (mac.accel=, docs/08 item 185).
 *
 * Backstory (8 December 2026). The owner asked: "Is it worth having some period correct options to slow the
 * accelerator down and let people pretend they are using some specific vintage accelerator card variant?", then
 * "list the 030 cards of the period as options, enabling MMU, FPU etc". Under Emu68 the Pi runs the Mac's 68k code
 * as fast as it can, tens to hundreds of times an SE. A game written for 1990 can be unplayable at that speed, and
 * the point of an old machine is sometimes to feel it as it was.
 *
 * How it works. The translated code counts the 68k instructions it runs (EMU68_INSN_COUNTER: v20, written back to
 * M68KState.INSN_COUNT). After each block, the JIT loop (ExecutionLoop.c) hands the count to psmac_accel_wait,
 * which knows when, at the card's rate, that many instructions would have been done, and waits on the kernel's
 * clock until then. It stops waiting as soon as a new interrupt is posted, so the VIA's and the VBL's interrupts
 * are taken on time, and the rest of the wait comes after the next block. When the Mac falls behind (a STOP, a
 * wait on the SE's bus, a disk transfer), up to SLACK_US of the lost time is made up at full speed and the rest is
 * forgotten, so the Mac never races to catch up.
 *
 * What a card is. Its clock, its processor and its memory. Until 8 December a card was a rate of instructions (a
 * 68030 one in four clocks, the SE's 68000 one in ten, whatever they did). Now the translator counts what each
 * instruction costs on the card in its quarter clocks, its memory included (psmac_memcost.c): the 68000's four clocks
 * a bus word, the 68030's caches, the SE's 16-bit RAM for the cards that ran from it (mem 0 below) and their own RAM's
 * clocks for the others. The block counts those, and the wait here keeps them to the card's clock. On a typical
 * application's mix that makes the SE 0.63 million instructions a second, a 16 MHz card on the SE's RAM 3.1 times
 * that, the SE/30 4.1 times; Speedometer on the owner's SE is the calibration, and mac.accel.scale= (percent)
 * corrects the result without a new kernel. Its FPU is the default for mac.fpu=
 * (psmac_option, psmac_bus.c): exact (a 68882) for a card that came with one (Bolle's, the Gemini, the VANDAL, the
 * SE/30), none for the others, most of which had a socket for an optional one (Classic mode's "FPU socket"
 * box, psmac_classic.c). Words in cmdline.txt win: mac.fpu=exact puts a 68882 on any card. The Mac always sees a 68030 (CPUFlag 3),
 * as Aurora68 always presents one, so the stock SE's word gives its speed only. Every 68030 had its MMU; the
 * emulated one (mac.mmu=full, docs/23-mmu.md) stays a separate choice, as it is still experimental.
 *
 * The cards are those of docs/02-prior-art.md, "The accelerators of the compact Macs". Their clocks are the ones
 * the record there gives; where a card came in several speeds, mac.accel.mhz= picks another.
 *
 * Changing card while the Mac runs (the Aurora68 Accelerator control panel, mac/accelcp). The panel asks through
 * a block in the input page (struct alice_accel_set, alice_psmac.h), which core 3 reads (psmac_accel_poll). The
 * change itself is made on core 0, between two 68k blocks, where nothing of the old rate is in use: core 3 posts
 * it and sets psmac_accel_next to 0, so the JIT loop calls psmac_accel_wait at once. Two things are decided when
 * a block is translated, the inner loop (M68k_Translator.c), a dbf's timer reads and each instruction's cost on the
 * card: changing card drops every translated block (psmac_jit_purge_all), and the Mac translates again what it runs,
 * in a few milliseconds. TimeDBRA, the delay loops' count a millisecond, is written again in the Mac's low memory. The
 * choice is kept in aurora68-accel.txt on the card ("card=mercury khz=0 scale=100", khz 0 the card's own clock)
 * and wins over cmdline.txt's mac.accel= from the next start's first second; the FPU and the MMU stay as
 * cmdline.txt set them, as on a real Mac, where they are found at the start. The panel's Disk page keeps its drive in
 * the same file (disk=WORD, psmac_disktime.c).
 */
#include <stdint.h>
#include "psmac.h"
#include "../alice/alice_psmac.h"
#include "psmac_memcost.h"

void kprintf(const char *format, ...);
const char *psmac_option(const char *key);
uint64_t psmac_counter(void);
uint32_t psmac_jit_purge_all(void);                          /* M68k_Translator.c */
uint32_t psmac_mbox_time_dbra(void);                         /* psmac_mbox.c: TimeDBRA as the calibration has it */
int psmac_boot_mac_talking(void);
uint8_t *psmac_mac_ram_ptr(void);
int psmac_card_put_file(const char *name, const char *text, uint32_t len);
int32_t psmac_card_read_file(const char *name, uint8_t *buf, uint32_t max);
int psmac_card_writable(void);
uint32_t psmac_card_cluster_bytes(void);
uint64_t psmac_insns_run(void);                               /* psmac_bus.c: M68KState.PSMAC_INSNS */
extern uint32_t psmac_dbf_slow;
int psmac_classic_on(void);                                   /* psmac_classic.c */
void psmac_disktime_from_file(const char *word);              /* psmac_disktime.c */
const char *psmac_disktime_saved_word(void);

#define SLACK_US 2000u                      /* lost time made up at full speed, at most */
#define CHECK_US 50u                        /* the clock is read once in this much of the card's time */
#define MAX_WAIT_US 100000u                 /* one wait, at most (a block of a long loop at the slowest rate) */
#define REBASE_COUNT (1ull << 30)           /* quarter clocks after which the reckoning starts again from here */
#define KHZ_MIN 1000u
#define KHZ_MAX 200000u
#define SCALE_MIN 10u
#define SCALE_MAX 1000u
#define SETTINGS_FILE "aurora68-accel.txt"

struct psmac_accel_card {
    const char *word;                       /* mac.accel=WORD */
    const char *name;
    const char *label;                      /* the panel's list (at most 31 characters) */
    uint32_t khz;                           /* the clock, in kHz */
    uint8_t cpu;                            /* 0 the logic board's 68000, 3 a 68030 */
    uint8_t fpu;                            /* 0 none, 1 a 68882 came with it (the default for mac.fpu), 2 a socket for one */
    uint16_t year;                          /* Classic mode (psmac_classic.c): when it came out, */
    uint16_t ram_max_mb;                    /* the most memory a Mac with it had, */
    uint16_t os_max;                        /* the newest System it ran, as SysVersion (0x0710: 7.1), */
    uint16_t price;                         /* and what it cost then, in US dollars */
    uint8_t mem;                            /* psmac_memcost.c: 0 it ran from the SE's RAM; else its own RAM's clocks
                                               for one access, in quarter clocks (estimates from the clock and the
                                               DRAM of the period: 5 for the SE/30 and at 25 to 33 MHz, 6 at 40,
                                               7 at 50, 3 with DayStar's cache) */
};

/* The facts are from the period's magazines and makers' papers, as docs/08 item 186 lists them with their sources
   (MacUser August 1990 and April 1993, Macworld August 1990, December 1991 and June 1993, the VANDAL user's guide,
   DayStar's 1994 catalogue, Steve Taylor's survey of 68k accelerators, Apple's notes on System 7.6). The SE's own board
   takes 4 MB, and its ROM is not 32-bit clean, so no SE ever had 32-bit addressing: the cards with SIMM sockets of
   their own took 16 MB, which the Mac reached above 4 MB only through Connectix's Compact Virtual (here it is plain
   memory). System 7.5 changed the Memory Manager in a way most of these cards' software could not follow, so 7.1 was
   their last System unless the maker said otherwise (DayStar certified 7.5.1); 7.5.5 was the SE's own last, and the
   SE/30's (Apple's 7.6 wants a 32-bit clean ROM and leaves both out). Prices are the period's list or mail-order
   figures for the configuration named, some of them from 1993. */
static const struct psmac_accel_card cards[] = {
    { "se", "Macintosh SE, no accelerator: its 68000", "Macintosh SE, no card (68000)", 7834, 0, 0, 1987, 4, 0x0755,
      2900, 0 },
    { "mercury", "Total Systems Mercury 030", "Total Systems Mercury 030", 16000, 3, 2, 1990, 4, 0x0710, 695, 0 },
    { "performer", "MicroMac Performer", "MicroMac Performer", 16000, 3, 2, 1995, 4, 0x0755, 249, 0 },
    { "marathon", "Dove MaraThon Racer 030", "Dove MaraThon Racer 030", 16000, 3, 2, 1990, 4, 0x0710, 695, 0 },
    { "bolle", "Bolle's SE 68030 (the MacEffects remake)", "Bolle SE 68030 (MacEffects)", 25000, 3, 1, 2024, 4, 0x0755,
      165, 0 },
    { "transwarp", "Applied Engineering TransWarp SE (Warp 030)", "Applied Engineering TransWarp", 25000, 3, 2, 1991, 16,
      0x0710, 829, 20 },
    { "gemini", "Total Systems Gemini Integra", "Total Systems Gemini Integra", 33000, 3, 1, 1992, 16, 0x0710, 1893,
      20 },
    { "powercache", "DayStar PowerCache SE/Classic adapter", "DayStar PowerCache", 33000, 3, 2, 1992, 16, 0x0751, 999,
      12 },
    { "quik30", "Novy Quik30, RailGun 030, Mobius 030", "Novy Quik30, RailGun, Mobius", 40000, 3, 2, 1990, 16, 0x0710,
      1490, 24 },
    { "vandal", "Extreme Systems VANDAL/SE", "Extreme Systems VANDAL/SE", 50000, 3, 1, 1992, 16, 0x0710, 999, 28 },
    { "se30", "Macintosh SE/30, for comparison: its 68030 and 68882", "Macintosh SE/30 (comparison)", 15667, 3, 1,
      1989, 128, 0x0755, 4400, 20 },
};

#define CARD_COUNT ((int)(sizeof cards / sizeof cards[0]))
_Static_assert(sizeof cards / sizeof cards[0] <= ALICE_ACC_CARDS, "the panel's block lists every card");

volatile uint32_t psmac_accel_on;           /* nonzero: the 68k is kept to a card's speed */
uint64_t psmac_accel_next = ~0ull;          /* ExecutionLoop.c: at this INSN_COUNT, call psmac_accel_wait */
volatile uint64_t psmac_accel_waited;      /* every tick spent waiting, for the heartbeat (psmac_bus.c) */

/* core 0's reckoning */
static uint64_t ticks_per_unit_q16;         /* the kernel clock's ticks for one of the card's quarter clocks, 16.16 */
static uint64_t slack_ticks;
static uint64_t max_wait_ticks;
static uint64_t base_time;                  /* when base_count quarter clocks were due */
static uint64_t base_count;
static uint64_t check_count;                /* the card's quarter clocks in CHECK_US */

/* what runs (written on core 0, or at the start before the 68k; read by core 3) */
static volatile int cur_index = -1;         /* cards[], or -1 */
static volatile uint32_t cur_khz_asked;     /* 0: the card's own clock */
static volatile uint32_t cur_khz, cur_scale = 100, card_per_ms, cur_per_second;
static int boot_index = -1;
static uint32_t boot_khz_asked, boot_scale = 100;
static uint32_t dbf_slow_boot;              /* psmac_dbf_slow as cmdline.txt left it */
static int dbf_given;                       /* mac.dbfslow= was given: a card leaves it alone */
static int fpu_present, mmu_full;

/* a change from core 3 for core 0 */
static volatile uint32_t req_posted, req_taken;
static volatile int req_index;
static volatile uint32_t req_khz, req_scale;
static const char *req_from;                /* for the log: the panel or the file */

static inline uint64_t counter_frequency(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(v));
    return v & 0xffffffffu;
}

static inline void barrier(void)
{
    __asm__ volatile("dmb ish" ::: "memory");
}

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

static uint32_t number(const char *s, uint32_t *fraction_digits)
{
    uint32_t n = 0;
    uint32_t digits = 0;
    int after_point = 0;
    for (; s && *s; s++) {
        if (*s == '.' && !after_point) {
            after_point = 1;
            continue;
        }
        if (*s < '0' || *s > '9' || n > 100000000u) {
            break;
        }
        n = n * 10u + (uint32_t)(*s - '0');
        if (after_point) {
            digits++;
        }
    }
    *fraction_digits = digits;
    return n;
}

static int card_index(const char *word)
{
    if (!word) {
        return -1;
    }
    for (int i = 0; i < CARD_COUNT; i++) {
        if (same_word(word, cards[i].word)) {
            return i;
        }
    }
    return -1;
}

/* psmac_option's answer for a key cmdline.txt does not give: the card's own setting, or NULL */
const char *psmac_accel_default(const char *key)
{
    if (!same_word(key, "mac.fpu")) {
        return 0;
    }
    int i = card_index(psmac_option("mac.accel"));
    if (i < 0) {
        return 0;
    }
    return cards[i].fpu == 1 ? "exact" : "none";
}

/* for Classic mode (psmac_classic.c) */
int psmac_accel_card_find(const char *word)
{
    return card_index(word);
}
const char *psmac_accel_card_word(int i)
{
    return i >= 0 && i < CARD_COUNT ? cards[i].word : 0;
}
const char *psmac_accel_card_name(int i)
{
    return i >= 0 && i < CARD_COUNT ? cards[i].name : 0;
}
int psmac_accel_card_facts(int i, uint32_t *ram_max_mb, uint32_t *os_max, int *fpu)
{
    if (i < 0 || i >= CARD_COUNT) {
        return -1;
    }
    *ram_max_mb = cards[i].ram_max_mb;
    *os_max = cards[i].os_max;
    *fpu = cards[i].fpu;
    return 0;
}
int psmac_accel_running(void)
{
    return cur_index;
}

/* index -1: full speed; khz_asked 0: the card's own clock. At the start, or on core 0 between two blocks. */
static void configure(int index, uint32_t khz_asked, uint32_t scale)
{
    if (index < 0 || index >= CARD_COUNT) {
        psmac_accel_on = 0;
        card_per_ms = 0;
        cur_per_second = 0;
        cur_index = -1;
        psmac_dbf_slow = dbf_slow_boot;
        psmac_accel_next = ~0ull;
        return;
    }
    const struct psmac_accel_card *card = &cards[index];
    uint32_t khz = khz_asked >= KHZ_MIN && khz_asked <= KHZ_MAX ? khz_asked : card->khz;
    if (scale < SCALE_MIN || scale > SCALE_MAX) {
        scale = 100;
    }
    /* the translator counts the card's quarter clocks (psmac_memcost.c); the instructions a second are those of a
       typical application's mix, for the log and the panel; a dbf that loops, TimeDBRA's, costs its own */
    psmac_memcost_card(card->cpu, khz, fpu_present, card->mem);
    uint64_t units = (uint64_t)khz * 4000u * scale / 100u;
    uint64_t per_second = (uint64_t)khz * 1000u * 256u / psmac_memcost_mix_q8() * scale / 100u;
    static const uint16_t dbf[2] = { 0x51c8, 0xfffe };
    uint64_t frequency = counter_frequency();
    ticks_per_unit_q16 = (frequency << 16) / units;
    slack_ticks = frequency / 1000000u * SLACK_US;
    max_wait_ticks = frequency / 1000000u * MAX_WAIT_US;
    check_count = units * CHECK_US / 1000000u + 1u;
    card_per_ms = (uint32_t)(units / 1000u / psmac_memcost_insn(dbf, 2));
    cur_per_second = (uint32_t)per_second;
    cur_index = index;
    cur_khz = khz;
    cur_khz_asked = khz == card->khz ? 0 : khz;
    cur_scale = scale;
    /* A dbf that loops on itself reads the system timer at each turn (M68k_LINE5.c, mac.dbfslow), so that a delay
       loop takes time under the JIT. With a card the wait here paces it, and the read would only make a fast card's
       loops slower than the card: it is left out unless cmdline.txt asks for it. TimeDBRA is then the card's own
       turns a millisecond (psmac_mbox.c), as the ROM of a Mac with that card would have measured. */
    if (!dbf_given) {
        psmac_dbf_slow = 0;
    }
    base_time = 0;
    base_count = 0;
    psmac_accel_on = 1;
    psmac_accel_next = 0;
}

static void log_choice(const char *from)
{
    if (cur_index < 0) {
        kprintf("[PSMAC] accelerator: none, the 68k at full speed (%s)\n", from);
        return;
    }
    const struct psmac_accel_card *card = &cards[cur_index];
    uint32_t mix = psmac_memcost_mix_q8();
    kprintf("[PSMAC] accelerator: %s at %u.%03u MHz (%s), %s; about %u thousand 68k instructions a second on a "
            "typical mix, %u.%02u clocks each%s; FPU %s; MMU %s\n",
            card->name, cur_khz / 1000u, cur_khz % 1000u, from,
            card->cpu == 0 ? "the SE's bus" : card->mem ? "its own RAM" : "the SE's RAM", cur_per_second / 1000u,
            mix / 256u, (mix % 256u) * 100u / 256u, cur_scale != 100 ? " (scaled)" : "",
            fpu_present ? "a 68882" : "none",
            mmu_full ? "emulated (mac.mmu=full)" : "the ROM's own use only (mac.mmu=full for the 68030's)");
}

void psmac_accel_init(void)
{
    dbf_slow_boot = psmac_dbf_slow;
    dbf_given = psmac_option("mac.dbfslow") != 0;
    const char *fpu = psmac_option("mac.fpu");
    fpu_present = !(fpu && (fpu[0] == 'n' || (fpu[0] == 'o' && fpu[1] == 'f')));
    const char *mmu = psmac_option("mac.mmu");
    mmu_full = mmu && mmu[0] == 'f';

    const char *word = psmac_option("mac.accel");
    int index = card_index(word);
    if (index < 0) {
        if (word && !same_word(word, "off")) {
            kprintf("[PSMAC] mac.accel=%s: not a card this kernel knows; the 68k runs at full speed\n", word);
        }
        configure(-1, 0, 100);
        return;
    }
    uint32_t digits;
    uint32_t khz = 0;
    const char *mhz = psmac_option("mac.accel.mhz");
    if (mhz) {
        uint32_t n = number(mhz, &digits);
        while (digits < 3) {
            n *= 10u;
            digits++;
        }
        while (digits > 3) {
            n /= 10u;
            digits--;
        }
        if (n >= KHZ_MIN && n <= KHZ_MAX) {
            khz = n;
        }
    }
    uint32_t scale = 100;
    const char *scale_word = psmac_option("mac.accel.scale");
    if (scale_word) {
        uint32_t n = number(scale_word, &digits);
        if (digits == 0 && n >= SCALE_MIN && n <= SCALE_MAX) {
            scale = n;
        }
    }
    configure(index, khz, scale);
    boot_index = index;
    boot_khz_asked = cur_khz_asked;
    boot_scale = cur_scale;
    log_choice(psmac_classic_on() ? "Classic mode, aurora68-classic.txt" : "mac.accel in cmdline.txt");
}

/* the card's turns of a dbf that loops on itself in a millisecond (TimeDBRA), or 0 with no card */
uint32_t psmac_accel_per_ms(void)
{
    return psmac_accel_on ? card_per_ms : 0;
}

/* core 0: the change core 3 posted */
static void take_request(void)
{
    uint32_t posted = req_posted;
    barrier();
    uint32_t was_on = psmac_accel_on;
    configure(req_index, req_khz, req_scale);
    uint32_t dropped = 0;
    if (was_on || psmac_accel_on) {
        dropped = psmac_jit_purge_all();    /* each block counts what it costs on the card it was translated for */
    }
    if (psmac_boot_mac_talking()) {
        /* TimeDBRA ($0D00), the count of a dbf delay loop's turns a millisecond, as the ROM measured it at the start */
        uint32_t dbra = psmac_mbox_time_dbra();
        volatile uint8_t *ram = psmac_mac_ram_ptr();
        ram[0xd00] = (uint8_t)(dbra >> 8);
        ram[0xd01] = (uint8_t)dbra;
    }
    log_choice(req_from ? req_from : "the Aurora68 Accelerator panel");
    if (dropped) {
        kprintf("[PSMAC] accelerator: %u translated blocks dropped, to be translated again %s\n", dropped,
                psmac_accel_on ? "with the card's costs" : "without a card's pacing");
    }
    barrier();
    req_taken = posted;
}

/* After a translated block, once count (INSN_COUNT: with a card, its quarter clocks) reaches psmac_accel_next; pending
   is its ctx->INT64. Waits until count quarter clocks are due at the card's clock, or until an interrupt is posted, and
   sets
   the count at which to look again: CHECK_US of the card's time later, so that the clock is not read after every
   block (in QEMU that read cost more than the blocks of a 50 MHz card). */
void psmac_accel_wait(const volatile uint64_t *pending, uint64_t count)
{
    if (req_posted != req_taken) {
        take_request();
    }
    if (!psmac_accel_on) {
        /* no card: not called again until core 3 posts a change, including one posted while this one was taken */
        psmac_accel_next = ~0ull;
        barrier();
        if (req_posted != req_taken) {
            psmac_accel_next = 0;
        }
        return;
    }
    uint64_t now = psmac_counter();
    psmac_accel_next = count + check_count;
    if (base_time == 0 || count - base_count >= REBASE_COUNT) {
        base_time = now;
        base_count = count;
        return;
    }
    uint64_t due = base_time + (((count - base_count) * ticks_per_unit_q16) >> 16);
    if (due <= now) {
        if (now - due > slack_ticks) {
            /* behind: forget all but SLACK_US of it */
            base_time = now - slack_ticks;
            base_count = count;
        }
        return;
    }
    if (due - now > max_wait_ticks) {
        due = now + max_wait_ticks;
        base_time = due;
        base_count = count;
    }
    const uint64_t interrupts = *pending;
    const uint64_t started = now;
    while (now < due && *pending == interrupts) {
        __asm__ volatile("yield");
        now = psmac_counter();
    }
    psmac_accel_waited += now - started;
}

/* ---- core 3: the panel's block and the settings file ---- */

static uint32_t poll_seq;                   /* the panel's request being applied, or 0 */
static int file_done;
static uint64_t meter_time, meter_count, meter_waited;
static uint32_t meter_measured, meter_waited_pm;

static void post(int index, uint32_t khz, uint32_t scale, const char *from)
{
    req_index = index;
    req_khz = khz;
    req_scale = scale;
    req_from = from;
    meter_time = 0;                             /* the meter starts again with the new card */
    barrier();
    req_posted = req_posted + 1u;
    barrier();
    psmac_accel_next = 0;
}

static void copy_text(volatile char *to, const char *from, uint32_t cap)
{
    uint32_t i = 0;
    for (; from[i] && i + 1 < cap; i++) {
        to[i] = from[i];
    }
    for (; i < cap; i++) {
        to[i] = 0;
    }
}

static void publish(volatile struct alice_accel_set *b, int whole)
{
    if (whole) {
        for (int i = 0; i < ALICE_ACC_CARDS; i++) {
            volatile struct alice_accel_card *c = &b->list[i];
            copy_text(c->word, i < CARD_COUNT ? cards[i].word : "", sizeof c->word);
            copy_text(c->label, i < CARD_COUNT ? cards[i].label : "", sizeof c->label);
            c->khz = i < CARD_COUNT ? cards[i].khz : 0;
            c->kind = i < CARD_COUNT ? (uint32_t)cards[i].cpu | (cards[i].fpu == 1 ? ALICE_ACC_KIND_FPU : 0) |
                                           (cards[i].fpu == 2 ? ALICE_ACC_KIND_FPUOPT : 0) : 0;
            c->year = i < CARD_COUNT ? cards[i].year : 0;
            c->ram_max_mb = i < CARD_COUNT ? cards[i].ram_max_mb : 0;
            c->os_max = i < CARD_COUNT ? cards[i].os_max : 0;
            c->price = i < CARD_COUNT ? cards[i].price : 0;
        }
        b->cards = (uint32_t)CARD_COUNT;
        b->cur_fpu = (uint32_t)fpu_present;
        b->cur_mmu = (uint32_t)mmu_full;
        b->boot_card = (uint32_t)(boot_index + 1);
        b->boot_khz = boot_khz_asked;
        b->boot_scale = boot_scale;
    }
    int index = cur_index;
    b->cur_card = (uint32_t)(index + 1);
    b->cur_khz = index >= 0 ? cur_khz : 0;
    b->cur_scale = cur_scale;
    b->rate = index >= 0 ? cur_per_second / 1000u : 0;
    b->measured = index >= 0 ? meter_measured : 0;
    b->waited = index >= 0 ? meter_waited_pm : 0;
    b->version = 2;
    barrier();
    b->magic = ALICE_IN_ACC_MAGIC;
}

/* "card=WORD khz=N scale=N": the value after key=, or NULL */
static const char *file_value(const char *t, uint32_t n, const char *key, char *out, uint32_t cap)
{
    uint32_t kl = 0;
    while (key[kl]) {
        kl++;
    }
    for (uint32_t i = 0; i + kl < n; i++) {
        if ((i == 0 || t[i - 1] == ' ' || t[i - 1] == '\n') && t[i + kl] == '=') {
            uint32_t k = 0;
            while (k < kl && t[i + k] == key[k]) {
                k++;
            }
            if (k < kl) {
                continue;
            }
            uint32_t j = 0;
            for (k = i + kl + 1; k < n && t[k] != ' ' && t[k] != '\n' && t[k] != '\r' && j + 1 < cap; k++) {
                out[j++] = t[k];
            }
            out[j] = 0;
            return out;
        }
    }
    return 0;
}

static void file_load(void)
{
    static char t[256];
    char v[16];
    uint32_t digits;
    int32_t n = psmac_card_read_file(SETTINGS_FILE, (uint8_t *)t, sizeof t - 1);
    file_done = 1;
    if (n <= 0) {
        return;
    }
    if (file_value(t, (uint32_t)n, "disk", v, sizeof v)) {
        psmac_disktime_from_file(v);            /* the Disk page's choice (psmac_disktime.c) */
    }
    const char *word = file_value(t, (uint32_t)n, "card", v, sizeof v);
    if (!word) {
        return;
    }
    int index = card_index(word);
    if (index < 0 && !same_word(word, "off")) {
        kprintf("[PSMAC] %s: card=%s is not a card this kernel knows; left as cmdline.txt has it\n",
                SETTINGS_FILE, word);
        return;
    }
    uint32_t khz = file_value(t, (uint32_t)n, "khz", v, sizeof v) ? number(v, &digits) : 0;
    uint32_t scale = file_value(t, (uint32_t)n, "scale", v, sizeof v) ? number(v, &digits) : 100;
    if (index < 0 && cur_index < 0) {
        return;                                 /* no card either way */
    }
    if (index < 0 && psmac_classic_on()) {
        return;                                 /* Classic mode always has one: the SE's own 68000 at least */
    }
    post(index, khz, scale, SETTINGS_FILE " (the Aurora68 Accelerator panel's choice, over cmdline.txt)");
}

/* aurora68-accel.txt with what runs: 1 written, 2 the card cannot keep it */
static int settings_write(void)
{
    static char t[96];
    const char *word = cur_index >= 0 ? cards[cur_index].word : "off";
    uint32_t k = 0;
    const char *p = "card=";
    while (*p) {
        t[k++] = *p++;
    }
    while (*word) {
        t[k++] = *word++;
    }
    uint32_t values[2] = { cur_index >= 0 ? cur_khz_asked : 0, cur_scale };
    const char *keys[2] = { " khz=", " scale=" };
    for (int i = 0; i < 2; i++) {
        for (p = keys[i]; *p; p++) {
            t[k++] = *p;
        }
        char d[12];
        int nd = 0;
        uint32_t x = values[i];
        do {
            d[nd++] = (char)('0' + x % 10u);
            x /= 10u;
        } while (x);
        while (nd) {
            t[k++] = d[--nd];
        }
    }
    const char *disk = psmac_disktime_saved_word();
    if (disk) {
        for (p = " disk="; *p; p++) {
            t[k++] = *p;
        }
        while (*disk && k < sizeof t - 2) {
            t[k++] = *disk++;
        }
    }
    t[k++] = '\n';
    return psmac_card_writable() && psmac_card_put_file(SETTINGS_FILE, t, k) == 0 ? 1 : 2;
}

static void file_save(volatile struct alice_accel_set *b)
{
    b->saved = (uint32_t)settings_write();
}

/* for the Disk page (psmac_disktime.c, core 3, as this file's own saving) */
int psmac_accel_save_settings(void)
{
    return settings_write();
}
int psmac_accel_current_card(void)
{
    return cur_index;
}
int psmac_accel_card_year(int i)
{
    return i >= 0 && i < CARD_COUNT ? (int)cards[i].year : 1987;
}

static void meter(void)
{
    uint64_t now = psmac_counter();
    uint64_t frequency = counter_frequency();
    if (meter_time == 0) {
        meter_time = now;
        meter_count = psmac_insns_run();
        meter_waited = psmac_accel_waited;
        return;
    }
    uint64_t elapsed = now - meter_time;
    if (elapsed < frequency) {
        return;
    }
    uint64_t count = psmac_insns_run();     /* instructions, counted beside the quarter clocks */
    uint64_t waited = psmac_accel_waited;
    uint64_t ms = elapsed * 1000u / frequency;
    meter_measured = ms && count >= meter_count ? (uint32_t)((count - meter_count) / ms) : 0;
    meter_waited_pm = (uint32_t)((waited - meter_waited) * 1000u / elapsed);
    meter_time = now;
    meter_count = count;
    meter_waited = waited;
}

void psmac_accel_poll(volatile struct alice_accel_set *b)
{
    if (!file_done && psmac_card_cluster_bytes()) {
        file_load();
    }
    meter();
    psmac_classic_poll(b);
    if (!b) {
        return;
    }
    if (b->magic != ALICE_IN_ACC_MAGIC) {
        publish(b, 1);                          /* the first pass, or the window was cleared (a 68k reset) */
    }
    if (req_posted != req_taken) {
        return;                                 /* core 0 has not taken the last change yet */
    }
    publish(b, 0);
    if (poll_seq) {
        file_save(b);
        barrier();
        b->ack_seq = poll_seq;
        poll_seq = 0;
        return;
    }
    uint32_t seq = b->req_seq;
    if (seq == b->ack_seq) {
        return;
    }
    uint32_t card = b->req_card;
    int index = card >= 1 && card <= (uint32_t)CARD_COUNT ? (int)card - 1 : -1;
    if (index < 0 && psmac_classic_on()) {
        index = 0;                              /* full speed is not of the period: the SE's own 68000 */
    }
    uint32_t khz = b->req_khz;
    uint32_t scale = b->req_scale;
    if (khz && (khz < KHZ_MIN || khz > KHZ_MAX)) {
        khz = 0;
    }
    if (scale < SCALE_MIN || scale > SCALE_MAX) {
        scale = 100;
    }
    poll_seq = seq;
    post(index, khz, scale, "the Aurora68 Accelerator panel");
}
