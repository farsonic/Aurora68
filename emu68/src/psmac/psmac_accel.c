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
 * What a card is. Its clock and processor give a rate of instructions, not cycles: Emu68 does not count cycles,
 * so a 68030 is taken to average one instruction in four clocks (its caches on, the card's own memory without
 * wait states) and the SE's 68000 one in ten (four to ten clocks an instruction and a quarter of the bus taken by
 * the screen and the sound). These are averages; Speedometer on the owner's SE is the calibration, and
 * mac.accel.scale= (percent) corrects the result without a new kernel. Its FPU is the default for mac.fpu=
 * (psmac_option, psmac_bus.c): none for the cards sold without one, exact (a 68882) for the SE/30. Words in
 * cmdline.txt win: mac.fpu=exact puts the optional 68882 on any card. The Mac always sees a 68030 (CPUFlag 3),
 * as Aurora68 always presents one, so the stock SE's word gives its speed only. Every 68030 had its MMU; the
 * emulated one (mac.mmu=full, docs/23-mmu.md) stays a separate choice, as it is still experimental.
 *
 * The cards are those of docs/02-prior-art.md, "The accelerators of the compact Macs". Their clocks are the ones
 * the record there gives; where a card came in several speeds, mac.accel.mhz= picks another.
 */
#include <stdint.h>
#include "psmac.h"

void kprintf(const char *format, ...);
const char *psmac_option(const char *key);
uint64_t psmac_counter(void);

#define SLACK_US 2000u                      /* lost time made up at full speed, at most */
#define CHECK_US 50u                        /* the clock is read once in this much of the card's time */
#define MAX_WAIT_US 100000u                 /* one wait, at most (a block of a long loop at the slowest rate) */
#define REBASE_COUNT (1ull << 30)           /* instructions after which the reckoning starts again from here */

struct psmac_accel_card {
    const char *word;                       /* mac.accel=WORD */
    const char *name;
    uint32_t khz;                           /* the clock, in kHz */
    uint8_t cpu;                            /* 0 the logic board's 68000, 3 a 68030 */
    uint8_t fpu;                            /* 1: a 68882 came with it (the default for mac.fpu) */
};

static const struct psmac_accel_card cards[] = {
    { "se", "Macintosh SE, no accelerator: its 68000", 7834, 0, 0 },
    { "mercury", "Total Systems Mercury 030", 16000, 3, 0 },
    { "performer", "MicroMac Performer", 16000, 3, 0 },
    { "marathon", "Dove MaraThon Racer 030", 16000, 3, 0 },
    { "bolle", "Bolle's SE 68030 (the MacEffects remake)", 25000, 3, 0 },
    { "transwarp", "Applied Engineering TransWarp SE (Warp 030)", 25000, 3, 0 },
    { "gemini", "Total Systems Gemini Integra", 33000, 3, 0 },
    { "powercache", "DayStar PowerCache SE/Classic adapter", 33000, 3, 0 },
    { "quik30", "Novy Quik30, RailGun 030, Mobius 030", 40000, 3, 0 },
    { "vandal", "Extreme Systems VANDAL/SE", 50000, 3, 0 },
    { "se30", "Macintosh SE/30, for comparison: its 68030 and 68882", 15667, 3, 1 },
};

#define CARD_COUNT (sizeof cards / sizeof cards[0])

volatile uint32_t psmac_accel_on;           /* nonzero: the 68k is kept to a card's speed */
uint64_t psmac_accel_next = ~0ull;          /* ExecutionLoop.c: at this instruction count, call psmac_accel_wait */

static uint64_t ticks_per_insn_q16;         /* the kernel clock's ticks for one 68k instruction, 16.16 */
static uint64_t slack_ticks;
static uint64_t max_wait_ticks;
static uint64_t base_time;                  /* when base_count instructions were due */
static uint64_t base_count;
static uint64_t check_count;                /* the card's instructions in CHECK_US */
static uint32_t card_per_ms;                /* the card's instructions in a millisecond, 0 with no card */
volatile uint64_t psmac_accel_waited;      /* every tick spent waiting, for the heartbeat (psmac_bus.c) */

static inline uint64_t counter_frequency(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(v));
    return v & 0xffffffffu;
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

static const struct psmac_accel_card *chosen_card(void)
{
    const char *word = psmac_option("mac.accel");
    if (!word) {
        return 0;
    }
    for (uint32_t i = 0; i < CARD_COUNT; i++) {
        if (same_word(word, cards[i].word)) {
            return &cards[i];
        }
    }
    return 0;
}

/* psmac_option's answer for a key cmdline.txt does not give: the card's own setting, or NULL */
const char *psmac_accel_default(const char *key)
{
    if (!same_word(key, "mac.fpu")) {
        return 0;
    }
    const struct psmac_accel_card *card = chosen_card();
    if (!card) {
        return 0;
    }
    return card->fpu ? "exact" : "none";
}

void psmac_accel_init(void)
{
    const char *word = psmac_option("mac.accel");
    const struct psmac_accel_card *card = chosen_card();
    psmac_accel_on = 0;
    card_per_ms = 0;
    if (!card) {
        if (word && !same_word(word, "off")) {
            kprintf("[PSMAC] mac.accel=%s: not a card this kernel knows; the 68k runs at full speed\n", word);
        }
        return;
    }

    uint32_t khz = card->khz;
    uint32_t digits;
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
        if (n >= 1000u && n <= 200000u) {
            khz = n;
        }
    }
    uint32_t scale = 100;
    const char *scale_word = psmac_option("mac.accel.scale");
    if (scale_word) {
        uint32_t n = number(scale_word, &digits);
        if (digits == 0 && n >= 10u && n <= 1000u) {
            scale = n;
        }
    }

    /* instructions a second: a 68030 one in four clocks, the compact Mac's 68000 one in ten (above) */
    uint64_t per_second = (uint64_t)khz * 1000u / (card->cpu == 0 ? 10u : 4u) * scale / 100u;
    uint64_t frequency = counter_frequency();
    ticks_per_insn_q16 = (frequency << 16) / per_second;
    slack_ticks = frequency / 1000000u * SLACK_US;
    max_wait_ticks = frequency / 1000000u * MAX_WAIT_US;
    check_count = per_second * CHECK_US / 1000000u + 1u;
    card_per_ms = (uint32_t)(per_second / 1000u);
    /* A dbf that loops on itself reads the system timer at each turn (M68k_LINE5.c, mac.dbfslow), so that a delay
       loop takes time under the JIT. With a card the wait here paces it, and the read would only make a fast card's
       loops slower than the card: it is left out unless cmdline.txt asks for it. TimeDBRA is then the card's own
       turns a millisecond (psmac_mbox.c), as the ROM of a Mac with that card would have measured. */
    if (!psmac_option("mac.dbfslow")) {
        extern uint32_t psmac_dbf_slow;
        psmac_dbf_slow = 0;
    }
    base_time = 0;
    base_count = 0;
    psmac_accel_on = 1;
    psmac_accel_next = 0;

    const char *fpu = psmac_option("mac.fpu");
    int has_fpu = !(fpu && (fpu[0] == 'n' || (fpu[0] == 'o' && fpu[1] == 'f')));
    const char *mmu = psmac_option("mac.mmu");
    kprintf("[PSMAC] accelerator: %s at %u.%03u MHz (mac.accel=%s), about %u thousand 68k instructions a second"
            "%s; FPU %s; MMU %s\n", card->name, khz / 1000u, khz % 1000u, card->word, (uint32_t)(per_second / 1000u),
            scale != 100 ? " (mac.accel.scale)" : "", has_fpu ? "a 68882" : "none",
            mmu && mmu[0] == 'f' ? "emulated (mac.mmu=full)" : "the ROM's own use only (mac.mmu=full for the 68030's)");
}

/* the card's 68k instructions in a millisecond (a self-looping dbf's turns, TimeDBRA), or 0 with no card */
uint32_t psmac_accel_per_ms(void)
{
    return psmac_accel_on ? card_per_ms : 0;
}

/* After a translated block, once count (the 68k's instruction count) reaches psmac_accel_next; pending is its
   ctx->INT64. Waits until count instructions are due at the card's rate, or until an interrupt is posted, and sets
   the count at which to look again: CHECK_US of the card's time later, so that the clock is not read after every
   block (in QEMU that read cost more than the blocks of a 50 MHz card). */
void psmac_accel_wait(const volatile uint64_t *pending, uint64_t count)
{
    uint64_t now = psmac_counter();
    psmac_accel_next = count + check_count;
    if (base_time == 0 || count - base_count >= REBASE_COUNT) {
        base_time = now;
        base_count = count;
        return;
    }
    uint64_t due = base_time + (((count - base_count) * ticks_per_insn_q16) >> 16);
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
