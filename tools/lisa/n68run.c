/* SPDX-License-Identifier: MPL-2.0
 *
 * n68run.c — LisaTCP's native provider (Riptide's LisaTCP.n68, built for the 68000) run on the board's 68000, on
 * the host, for Riptide's LisaTCP tests.
 *
 * Backstory (15 December 2026). The owner asked for LisaTCP's step 4: "the native 68000 provider ... detect if ARM
 * is available and use it, otherwise if running on real or simulated Lisa it keeps working", and "highly
 * optimised for use on stock Lisa". Riptide's Makefile.lisa now builds the stack into LisaTCP.n68, an image a
 * Lisa program loads into memory of its own and calls; its frames go through the frame call (LISA_CALL_FRAME,
 * register 23). Riptide already had a conformance test for LisaTCP (tests/lisa/ltcpterm.py), written against
 * its card program as a process (src/lisa/port_host.c: the version-3 block on standard input and output). This
 * program speaks that same protocol, so the same test runs against the 68000 code unchanged: each block's
 * frames become the board's network (net_state, net_recv, net_send, as the Pi's network is on Aurora68), each
 * exchange in the block is handed to the image's exchange entry as the LisaTCP unit will hand it, and between
 * exchanges the image's idle entry runs. The image runs as it will on a Lisa: relocated where it was put,
 * called with C's convention, every instruction a 68000's. At the end the 68000's cycles are written to
 * standard error, so the cost on a Lisa's 5 MHz can be read off.
 *
 *   N68RUN_IMAGE=build/lisa/LisaTCP.n68 n68run [-v]      (what ltcpterm.py starts as its card)
 *   n68run --selftest IMAGE                              (load, relocate, start, a Hello and an Info)
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "lisa_board.h"
#include "lisacard.h"
#include "musashi/m68k.h"

/* where things are in the 68000's memory (the supervisor's context, mapped one to one) */
#define TRAP    0x0f00u         /* where the exceptions go: a BRA.S to itself for each */
#define CODE    0x1000u         /* the call being made */
#define EXCH    0x2000u         /* the exchange */
#define STACK   0x8000u         /* the caller's stack (the image switches to its own) */
#define BASE    0x10000u        /* the image */
#define MAPPED  0x100000u       /* 1 MiB, as a stock Lisa's */

#define CALL_RELOCATE 0
#define CALL_START    8
#define CALL_EXCHANGE 16
#define CALL_IDLE     24
#define CALL_STOP     32

static uint8_t *ram;
static struct LisaMachine *mach;
static int verbose;
static uint64_t calls, exchanges, idles;
static uint64_t reloc_cycles;
static uint32_t *profile;               /* N68RUN_PROFILE: where the image was, every 200 cycles, by 16-byte step */
static uint32_t profile_steps;
static uint64_t op_cycles[32], op_count[32], idle_cycles, start_cycles;     /* the cost, by operation */

static uint32_t rdLong(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static uint32_t rdWord(const uint8_t *p)
{
    return (uint32_t)p[0] << 8 | p[1];
}

static void wrLong(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void wrWord(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static uint32_t nowMs(void)
{
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint32_t)((uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u);
}

/* ---------------- the network: the block's frames ---------------- */

static uint8_t block[LISACARD_FILES_BYTES];
static uint8_t rx[LISACARD_FRAMES];
static uint32_t rx_len, rx_at;
static uint8_t txq[64][LISACARD_FRAME_MAX];     /* frames the image sent that the block has had no room for yet */
static uint32_t txq_len[64];
static unsigned txq_head, txq_tail;
static uint64_t tx_lost;

#define B_HOST_FLAGS 14
#define B_HWADDR     16
#define B_RX_LEN     22
#define B_CARD_FLAGS 24
#define B_OUT_LEN    26
#define B_TX_LEN     28
#define B_RX         (32 + LISACARD_IN + LISACARD_OUT)
#define B_TX         (B_RX + LISACARD_FRAMES)

static uint32_t netState(struct LisaMachine *m, uint8_t *hwaddr)
{
    (void)m;
    memcpy(hwaddr, block + B_HWADDR, 6);
    return rdWord(block + B_HOST_FLAGS) & (LISACARD_H_NET | LISACARD_H_LINK);
}

static uint32_t netRecv(struct LisaMachine *m, uint8_t *frame, uint32_t max)
{
    uint32_t len;

    (void)m;
    if (rx_at + 2 > rx_len) {
        return 0;
    }
    len = rdWord(rx + rx_at);
    if (len < 14 || rx_at + 2 + len > rx_len) {
        rx_at = rx_len;
        return 0;
    }
    if (len <= max) {
        memcpy(frame, rx + rx_at + 2, len);
    }
    rx_at += 2 + ((len + 1) & ~1u);
    return len;
}

static int netSend(struct LisaMachine *m, const uint8_t *frame, uint32_t len)
{
    unsigned slot = txq_tail % 64;

    (void)m;
    if (txq_tail - txq_head >= 64) {
        tx_lost++;
        return 0;
    }
    memcpy(txq[slot], frame, len);
    txq_len[slot] = len;
    txq_tail++;
    return 1;
}

/* the queued frames into the block's tx; 1 if some are left */
static int txFlush(void)
{
    uint32_t at = 0;

    while (txq_head != txq_tail) {
        unsigned slot = txq_head % 64;
        uint32_t len = txq_len[slot];

        if (at + 2 + ((len + 1) & ~1u) > LISACARD_FRAMES) {
            break;
        }
        wrWord(block + B_TX + at, len);
        memcpy(block + B_TX + at + 2, txq[slot], len);
        if (len & 1) {
            block[B_TX + at + 2 + len] = 0;
        }
        at += 2 + ((len + 1) & ~1u);
        txq_head++;
    }
    wrWord(block + B_TX_LEN, at);
    return txq_head != txq_tail;
}

/* ---------------- calls into the image ---------------- */

static int faulted;

/* calls the image's entry at BASE + entry with C's convention; D0 */
static int32_t call(uint32_t entry, int nargs, const uint32_t *args)
{
    unsigned n = 0;
    uint32_t end;
    uint64_t spent = 0;

    for (int i = nargs - 1; i >= 0; i--) {
        wrWord(ram + CODE + 2 * n++, 0x2f3c);           /* MOVE.L #arg,-(SP) */
        wrLong(ram + CODE + 2 * n, args[i]);
        n += 2;
    }
    wrWord(ram + CODE + 2 * n++, 0x4eb9);               /* JSR entry */
    wrLong(ram + CODE + 2 * n, BASE + entry);
    n += 2;
    wrWord(ram + CODE + 2 * n++, 0x4fef);               /* LEA 4n(SP),SP */
    wrWord(ram + CODE + 2 * n++, (uint32_t)(4 * nargs));
    end = CODE + 2 * n;
    wrWord(ram + end, 0x60fe);                          /* BRA.S to itself */
    m68k_set_reg(M68K_REG_SR, 0x2700);
    m68k_set_reg(M68K_REG_SP, STACK);
    m68k_set_reg(M68K_REG_PC, CODE);
    calls++;
    for (;;) {
        uint32_t pc;

        lisaRun(mach, 200);             /* short slices: the cycles counted end close to the call's end */
        pc = m68k_get_reg(NULL, M68K_REG_PC);
        if (profile && pc >= BASE && (pc - BASE) / 16 < profile_steps) {
            profile[(pc - BASE) / 16]++;
        }
        if (pc == end) {
            break;
        }
        if (pc >= TRAP && pc < TRAP + 128) {
            uint32_t sp = m68k_get_reg(NULL, M68K_REG_SP), v = (pc - TRAP) / 2;
            /* a bus or address error leaves 14 bytes (the PC at 10), the rest 6 (the PC at 2) */
            uint32_t at = rdLong(ram + sp + (v == 2 || v == 3 ? 10 : 2));

            if (v == 2 || v == 3) {
                fprintf(stderr, "n68run: %s error in the image at +%x (access to %06x, opcode %04x)\n",
                        v == 2 ? "a bus" : "an address", at - BASE, rdLong(ram + sp + 2), rdWord(ram + sp + 6));
            } else {
                fprintf(stderr, "n68run: exception %u in the image at +%x\n", v, at - BASE);
            }
            faulted = 1;
            return -1;
        }
        spent += 200;
        if (spent > 4000000000ull) {
            fprintf(stderr, "n68run: the image did not come back (PC %06x, image +%x)\n", pc, pc - BASE);
            faulted = 1;
            return -1;
        }
    }
    return (int32_t)m68k_get_reg(NULL, M68K_REG_D0);
}

static int32_t call0(uint32_t entry)
{
    return call(entry, 0, NULL);
}

static int32_t call1(uint32_t entry, uint32_t a)
{
    return call(entry, 1, &a);
}

static int32_t call3(uint32_t entry, uint32_t a, uint32_t b, uint32_t c)
{
    const uint32_t args[] = { a, b, c };

    return call(entry, 3, args);
}

/* ---------------- the board and the image ---------------- */

static int setUp(const char *path, uint32_t *need_out)
{
    static uint8_t rom[16384];
    uint8_t head[32];
    uint32_t image, bss, table, need, relocs;
    FILE *f;
    int32_t r;

    mach = calloc(1, sizeof(*mach));
    ram = calloc(1, LISA_RAM_MAX + LISACARD_SERVICE_BYTES);
    if (mach == 0 || ram == 0) {
        fprintf(stderr, "n68run: no memory\n");
        return 0;
    }
    lisaInit(mach, ram, rom, 0, 0);
    lisaReset(mach);
    mach->mmu.setup = 0;
    for (unsigned i = 0; i < MAPPED / 0x20000u; i++) {
        mach->mmu.segment[0][i] = (struct LisaSegment){ .base = i * 0x20000u, .wrap = 0x1fffff, .first_page = 0,
                                                        .last_page = 255, .kind = LISA_SEG_RAM_RW, .writable = 1 };
    }
    for (unsigned v = 2; v < 64; v++) {         /* each exception to a BRA.S to itself of its own */
        wrLong(ram + 4 * v, TRAP + 2 * v);
        wrWord(ram + TRAP + 2 * v, 0x60fe);
    }
    mach->net_state = netState;
    mach->net_recv = netRecv;
    mach->net_send = netSend;

    f = fopen(path, "rb");
    if (f == 0 || fread(head, 1, 32, f) != 32 || rdLong(head) != 0x4c36384eu || rdWord(head + 4) != 1) {
        fprintf(stderr, "n68run: %s is not a LisaTCP.n68 image\n", path);
        return 0;
    }
    image = rdLong(head + 8);
    bss = rdLong(head + 12);
    table = rdLong(head + 16);
    need = rdLong(head + 20);
    relocs = rdLong(head + 24);
    if (need < image + (bss > table ? bss : table) || BASE + need > MAPPED
        || fread(ram + BASE, 1, image + table, f) != image + table) {
        fprintf(stderr, "n68run: %s: the image does not fit or is short\n", path);
        fclose(f);
        return 0;
    }
    fclose(f);
    *need_out = need;
    if (getenv("N68RUN_PROFILE")) {
        profile_steps = image / 16 + 1;
        profile = calloc(profile_steps, sizeof(*profile));
    }
    if (verbose) {
        fprintf(stderr, "n68run: image %u bytes, zeroed %u, table %u (%u longs), memory %u\n", image, bss, table,
                relocs, need);
    }
    /* the table lies where the zeroed bytes will be: the relocator reads it, then clears them */
    r = call(CALL_RELOCATE, 4, (const uint32_t[]){ BASE, BASE + image, image, bss });
    reloc_cycles = mach->cpu_cycles;
    if (faulted) {
        return 0;
    }
    (void)r;
    return 1;
}

/* the samples to N68RUN_PROFILE: an image offset and a count a line */
static void profileOut(void)
{
    FILE *f;

    if (profile == 0 || (f = fopen(getenv("N68RUN_PROFILE"), "w")) == 0) {
        return;
    }
    for (uint32_t i = 0; i < profile_steps; i++) {
        if (profile[i]) {
            fprintf(f, "%x %u\n", i * 16, profile[i]);
        }
    }
    fclose(f);
}

static void request(uint8_t *x, unsigned op, unsigned seq)
{
    memset(x, 0, 64);
    wrLong(x, 0x4c544350u);
    wrWord(x + 4, 1);
    wrWord(x + 6, op);
    wrWord(x + 12, seq);
}

static int selfTest(void)
{
    uint8_t *x = ram + EXCH;
    int failed = 0;
    int32_t r;
    uint32_t client;

    r = call3(CALL_START, 0, nowMs(), 0x1234);
    printf("start: %d\n", r);
    failed |= r != 0;
    request(x, 1, 1);                   /* HELLO */
    r = call3(CALL_EXCHANGE, EXCH, LISACARD_LTCP_EXCH, nowMs());
    printf("hello: call %d, result %d, client %u\n", r, (int16_t)rdWord(x + 14), rdLong(x + 8));
    failed |= r != 0 || rdWord(x + 14) != 0 || rdLong(x) != 0x4c544350u;
    client = rdLong(x + 8);
    request(x, 3, 2);                   /* INFO */
    wrLong(x + 8, client);
    r = call3(CALL_EXCHANGE, EXCH, LISACARD_LTCP_EXCH, nowMs());
    printf("info: call %d, result %d, %u bytes: %.40s\n", r, (int16_t)rdWord(x + 14), rdWord(x + 18), x + 64);
    failed |= r != 0 || rdWord(x + 14) != 0;
    {
        uint64_t before = mach->cpu_cycles;

        if (profile) {
            memset(profile, 0, profile_steps * sizeof(*profile));
        }
        for (int i = 0; i < 100; i++) {
            r = call1(CALL_IDLE, nowMs());
        }
        printf("idle: %d, %llu cycles each with nothing to do\n", r,
               (unsigned long long)((mach->cpu_cycles - before) / 100));
    }
    call0(CALL_STOP);
    printf("68000 cycles: %llu in %llu calls\n", (unsigned long long)mach->cpu_cycles, (unsigned long long)calls);
    profileOut();
    return failed || faulted;
}

/* ---------------- the card process's protocol (Riptide's port_host.c) ---------------- */

static int readAll(void *buf, size_t n)
{
    uint8_t *p = buf;

    while (n) {
        ssize_t r = read(0, p, n);

        if (r < 0 && errno == EINTR) {
            continue;
        }
        if (r <= 0) {
            return 0;
        }
        p += r;
        n -= (size_t)r;
    }
    return 1;
}

static int writeAll(const void *buf, size_t n)
{
    const uint8_t *p = buf;

    while (n) {
        ssize_t r = write(1, p, n);

        if (r < 0 && errno == EINTR) {
            continue;
        }
        if (r <= 0) {
            return 0;
        }
        p += r;
        n -= (size_t)r;
    }
    return 1;
}

/* the cost by operation, in 68000 cycles, to N68RUN_STATS if it names a file */
static void stats(void)
{
    static const char *const names[32] = { "", "Hello", "Bye", "Info", "Socket", "Bind", "Listen", "Accept",
        "Connect", "ConnName", "Send", "Recv", "SendTo", "RecvFrom", "Shutdown", "Close", "State", "Poll",
        "SetOpt", "GetOpt", "Lookup", "Found", "Ping", "PingRes", "Secure", "Wait", "MyAddr" };
    const char *path = getenv("N68RUN_STATS");
    FILE *f;

    if (path == 0 || (f = fopen(path, "w")) == 0) {
        return;
    }
    fprintf(f, "what\tcalls\tcycles each\n");
    fprintf(f, "relocate\t1\t%llu\n", (unsigned long long)reloc_cycles);
    fprintf(f, "start\t1\t%llu\n", (unsigned long long)start_cycles);
    for (unsigned i = 0; i < 32; i++) {
        if (op_count[i]) {
            fprintf(f, "%s\t%llu\t%llu\n", names[i] ? names[i] : "?", (unsigned long long)op_count[i],
                    (unsigned long long)(op_cycles[i] / op_count[i]));
        }
    }
    fprintf(f, "idle\t%llu\t%llu\n", (unsigned long long)idles,
            (unsigned long long)(idles ? idle_cycles / idles : 0));
    fprintf(f, "all\t%llu\t%llu\n", (unsigned long long)calls, (unsigned long long)mach->cpu_cycles);
    fclose(f);
}

static int serve(void)
{
    uint8_t *ext = block + LISACARD_BYTES;
    int started = 0;

    while (readAll(block, sizeof(block))) {
        int busy = 0;

        rx_len = rdWord(block + B_RX_LEN);
        if (rx_len > LISACARD_FRAMES) {
            rx_len = LISACARD_FRAMES;
        }
        memcpy(rx, block + B_RX, rx_len);
        rx_at = 0;
        if (!started) {
            uint64_t before = mach->cpu_cycles;

            if (call3(CALL_START, 1, nowMs(), (uint32_t)getpid()) != 0) {
                fprintf(stderr, "n68run: the image did not start\n");
                return 1;
            }
            started = 1;
            start_cycles = mach->cpu_cycles - before;
        }
        if (rdLong(ext) == LISACARD_LTCP_MAGIC && rdWord(ext + 4) != rdWord(ext + 6)) {
            unsigned op = rdWord(ext + 12 + 6) & 31;
            uint64_t before = mach->cpu_cycles;

            memcpy(ram + EXCH, ext + 12, LISACARD_LTCP_EXCH);
            call3(CALL_EXCHANGE, EXCH, LISACARD_LTCP_EXCH, nowMs());
            op_cycles[op] += mach->cpu_cycles - before;
            op_count[op]++;
            memcpy(ext + 12, ram + EXCH, LISACARD_LTCP_EXCH);
            wrWord(ext + 6, rdWord(ext + 4));
            exchanges++;
        } else {
            uint64_t before = mach->cpu_cycles;

            busy = call1(CALL_IDLE, nowMs()) > 0;
            idles++;
            idle_cycles += mach->cpu_cycles - before;
        }
        while (rx_at < rx_len && !faulted) {    /* the frames the image has not taken yet */
            uint64_t before = mach->cpu_cycles;

            busy |= call1(CALL_IDLE, nowMs()) > 0;
            idles++;
            idle_cycles += mach->cpu_cycles - before;
        }
        if (faulted) {
            return 1;
        }
        busy |= txFlush();
        wrWord(block + B_CARD_FLAGS, busy ? LISACARD_C_MORE : 0);
        wrWord(block + B_OUT_LEN, 0);
        if (!writeAll(block, sizeof(block))) {
            break;
        }
    }
    if (started) {
        call0(CALL_STOP);
    }
    fprintf(stderr, "n68run: %llu 68000 cycles in %llu calls (%llu exchanges, %llu idle); %llu frames lost\n",
            (unsigned long long)mach->cpu_cycles, (unsigned long long)calls, (unsigned long long)exchanges,
            (unsigned long long)idles, (unsigned long long)tx_lost);
    stats();
    profileOut();
    return faulted;
}

int main(int argc, char **argv)
{
    const char *image = getenv("N68RUN_IMAGE");
    uint32_t need;
    int self = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-v") == 0) {
            verbose = 1;
        } else if (strcmp(argv[i], "--selftest") == 0 && i + 1 < argc) {
            self = 1;
            image = argv[++i];
        } else {
            fprintf(stderr, "usage: N68RUN_IMAGE=LisaTCP.n68 n68run [-v] | n68run --selftest LisaTCP.n68\n");
            return 2;
        }
    }
    if (image == 0) {
        fprintf(stderr, "n68run: say which image in N68RUN_IMAGE\n");
        return 2;
    }
    if (!setUp(image, &need)) {
        return 1;
    }
    return self ? selfTest() : serve();
}
