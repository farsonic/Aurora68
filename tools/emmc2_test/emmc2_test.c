/* SPDX-License-Identifier: MPL-2.0
 *
 * tools/emmc2_test/emmc2_test.c - the Pi 4's card driver (emu68/src/psmac/psmac_emmc2.c) on the host,
 * against a simulated SD host controller and SD card. Written 29 December 2026 for the Pi 4 port (docs/08
 * item 195): QEMU 8.2 has no Pi 4, and its later raspi4b puts the card on the other controller, so this is the
 * only check of the driver before a real Pi 4.
 *
 * The simulated controller keeps the standard SD host registers the driver uses and checks what it is asked:
 * the card's clock running and its bus powered before any command, the data registers set for each transfer
 * (512-byte blocks, the count, the direction), the controller's own CMD12 after a run. The card goes through
 * the states of the SD specification's physical layer (idle, ready, identification, stand-by, transfer, data,
 * receive, programming) and answers out of range past its end. Cards tried: SDHC, an older SDSC card that takes
 * byte addresses, a version 1 card that does not answer CMD8, a card that never powers up, no card.
 *
 *   sh tools/emmc2_test.sh        (or: cc -I tools/emmc2_test -I emu68/src/psmac tools/emmc2_test/emmc2_test.c
 *                                  emu68/src/psmac/psmac_emmc2.c)
 */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "support.h"
#include "psmac.h"
#include "psmac_emmc2.h"

#define BASE ((uintptr_t)(PSMAC_PERIPH_HI + 0x340000u))
#define R(off) regs[(off) / 4]

static int fails;
#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

enum { ST_IDLE, ST_READY, ST_IDENT, ST_STBY, ST_TRAN, ST_DATA, ST_RCV, ST_PRG, ST_NONE = 99 };

static uint32_t regs[64];
static struct {
    int present, v2, sdhc, acmd41_left, state, app, wide, blocklen16;
    uint32_t rca, blocks;
    uint8_t *mem;
} card;
static struct {
    int dir;                    /* 1 read, 2 write */
    uint32_t blk, left, word;
    int auto12, multi;
} xfer;
static int prog_polls;          /* the IRQ register's reads before a write's transfer complete */
static int mbox_gpio_calls, mbox_gpio_line, mbox_gpio_state;
static int bad_order;           /* a command or a data access the controller should not have been given */

uint64_t psmac_counter(void);
uint64_t psmac_counter(void)
{
    static uint64_t t;
    return t += 50;
}

int alice_mbox_once(uint32_t tag, uint32_t a, uint32_t b, uint32_t out[2]);
int alice_mbox_once(uint32_t tag, uint32_t a, uint32_t b, uint32_t out[2])
{
    if (tag == 0x00028001u) {
        out[0] = a;
        out[1] = 1;
        return 0;
    }
    if (tag == 0x00038041u) {
        mbox_gpio_calls++;
        mbox_gpio_line = (int)a;
        mbox_gpio_state = (int)b;
        out[0] = 0;
        return 0;
    }
    if (tag == 0x00030002u && a == 12) {
        out[0] = 12;
        out[1] = 100000000u;
        return 0;
    }
    return -5;
}

static void irq_set(uint32_t bits)
{
    R(0x30) |= bits;
    if (R(0x30) & 0xffff0000u) {
        R(0x30) |= 0x8000u;
    }
}

static void cmd_timeout(void)
{
    irq_set(0x10000u);
}

static uint32_t r1(void)
{
    return ((uint32_t)card.state << 9) | (card.app ? 0x20u : 0u) | 0x100u;
}

static int data_regs_ok(int read, uint32_t mode, uint32_t n)
{
    uint32_t blk = R(0x04);
    int ok = (blk & 0xfffu) == 512u && (blk >> 16) == n && (mode & 2u) && (((mode & 0x10u) != 0) == read)
             && (R(0x0c) & (1u << 21));
    CHECK(ok, "data registers: block %08x mode %04x for %u blocks, %s", blk, mode, n, read ? "read" : "write");
    return ok;
}

static void do_cmd(uint32_t v)
{
    uint32_t idx = (v >> 24) & 63u, mode = v & 0xffffu, kind = (v >> 16) & 3u, arg = R(0x08);
    int app = card.app;
    card.app = 0;
    if (!(R(0x2c) & 4u) || !(R(0x28) & 0x100u)) {
        bad_order++;
        CHECK(0, "CMD%u with the card's clock %s and the bus power %s", idx, R(0x2c) & 4u ? "on" : "off",
              R(0x28) & 0x100u ? "on" : "off");
        cmd_timeout();
        return;
    }
    if (xfer.dir) {
        bad_order++;
        CHECK(0, "CMD%u while a transfer is still going", idx);
    }
    if (!card.present) {
        cmd_timeout();
        return;
    }
    uint32_t *rsp = &R(0x10);
    switch (idx) {
    case 0:
        CHECK(kind == 0, "CMD0 with a response type %u", kind);
        card.state = ST_IDLE;
        break;
    case 8:
        if (!card.v2 || card.state != ST_IDLE) {
            cmd_timeout();
            return;
        }
        *rsp = arg & 0xfffu;
        break;
    case 55:
        *rsp = r1();
        card.app = 1;
        *rsp |= 0x20u;
        break;
    case 41:
        if (!app || card.state != ST_IDLE) {
            cmd_timeout();
            return;
        }
        CHECK(!(v & (3u << 19)), "ACMD41 with a CRC or index check: R3 has neither");
        if (card.acmd41_left != 0) {
            if (card.acmd41_left > 0) {
                card.acmd41_left--;
            }
            *rsp = 0x00ff8000u;
        } else {
            *rsp = 0x80ff8000u | (card.sdhc && (arg & 0x40000000u) ? 0x40000000u : 0u);
            card.state = ST_READY;
        }
        break;
    case 2:
        if (card.state != ST_READY) {
            cmd_timeout();
            return;
        }
        CHECK(kind == 1, "CMD2 without the long response");
        card.state = ST_IDENT;
        break;
    case 3:
        if (card.state != ST_IDENT) {
            cmd_timeout();
            return;
        }
        card.rca = 0x4567u;
        card.state = ST_STBY;
        *rsp = (card.rca << 16) | ((uint32_t)ST_STBY << 9);
        break;
    case 7:
        if (card.state != ST_STBY || (arg >> 16) != card.rca) {
            cmd_timeout();
            return;
        }
        CHECK(kind == 3, "CMD7 without the busy response");
        card.state = ST_TRAN;
        *rsp = r1();
        irq_set(1u);
        irq_set(2u);
        return;
    case 6:
        if (!app || card.state != ST_TRAN) {
            cmd_timeout();
            return;
        }
        card.wide = arg == 2;
        *rsp = r1();
        break;
    case 16:
        card.blocklen16 = (int)arg;
        *rsp = r1();
        break;
    case 13:
        CHECK((arg >> 16) == card.rca, "CMD13 for RCA %x", arg >> 16);
        *rsp = r1();
        break;
    case 17:
    case 18:
    case 24:
    case 25: {
        int read = idx == 17 || idx == 18, multi = idx == 18 || idx == 25;
        uint32_t n = multi ? R(0x04) >> 16 : 1;
        if (card.state != ST_TRAN) {
            cmd_timeout();
            return;
        }
        if (!data_regs_ok(read, mode, n)) {
            cmd_timeout();
            return;
        }
        CHECK(!multi || (mode & 0x24u) == 0x24u, "CMD%u without the multi-block bit and the auto CMD12", idx);
        CHECK(multi || !(mode & 0x20u), "CMD%u with the multi-block bit", idx);
        uint32_t blk = card.sdhc ? arg : arg / 512u;
        CHECK(card.sdhc || arg % 512u == 0, "a byte address %u not on a sector", arg);
        if ((uint64_t)blk + n > card.blocks) {
            *rsp = r1() | 0x80000000u;          /* OUT_OF_RANGE */
            irq_set(1u);
            return;
        }
        *rsp = r1();
        xfer.dir = read ? 1 : 2;
        xfer.blk = blk;
        xfer.left = n;
        xfer.word = 0;
        xfer.multi = multi;
        xfer.auto12 = (mode & 4u) != 0;
        card.state = read ? ST_DATA : ST_RCV;
        irq_set(1u);
        irq_set(read ? 0x20u : 0x10u);
        return;
    }
    default:
        cmd_timeout();
        return;
    }
    irq_set(1u);
}

uint32_t sim_rd(uintptr_t a)
{
    uint32_t off = (uint32_t)(a - BASE);
    if (off >= sizeof regs) {
        CHECK(0, "a read at %x, outside the controller", off);
        return 0;
    }
    if (off == 0x24) {
        return card.present ? 0x10000u : 0u;    /* card inserted; nothing ever inhibited */
    }
    if (off == 0x30 && prog_polls && --prog_polls == 0) {
        irq_set(2u);
        card.state = ST_TRAN;
    }
    return regs[off / 4];
}

void sim_wr(uintptr_t a, uint32_t v)
{
    uint32_t off = (uint32_t)(a - BASE);
    if (off >= sizeof regs) {
        CHECK(0, "a write at %x, outside the controller", off);
        return;
    }
    switch (off) {
    case 0x30:
        R(0x30) &= ~v;
        if (!(R(0x30) & 0xffff0000u)) {
            R(0x30) &= ~0x8000u;
        }
        return;
    case 0x2c:
        if (v & 0x01000000u) {
            memset(regs, 0, sizeof regs);
            memset(&xfer, 0, sizeof xfer);
            return;
        }
        if (v & 0x06000000u) {
            memset(&xfer, 0, sizeof xfer);
            if (card.state == ST_DATA || card.state == ST_RCV) {
                card.state = ST_TRAN;
            }
        }
        v &= ~0x07000000u;
        v = (v & 1u) ? v | 2u : v & ~2u;
        R(0x2c) = v;
        return;
    case 0x0c:
        R(0x0c) = v;
        do_cmd(v);
        return;
    default:
        regs[off / 4] = v;
        return;
    }
}

static void block_done(void)
{
    xfer.word = 0;
    xfer.blk++;
    if (--xfer.left) {
        irq_set(xfer.dir == 1 ? 0x20u : 0x10u);
        return;
    }
    if (xfer.multi && !xfer.auto12) {
        xfer.dir = 0;                          /* the card stays in its data state, as without a CMD12 */
        return;
    }
    if (xfer.dir == 1) {
        irq_set(2u);
        card.state = ST_TRAN;
    } else {
        prog_polls = 3;
        card.state = ST_PRG;
    }
    xfer.dir = 0;
}

uint32_t sim_fifo_rd(void)
{
    if (xfer.dir != 1) {
        bad_order++;
        CHECK(0, "a data port read with no read going");
        return 0;
    }
    const uint8_t *p = card.mem + xfer.blk * 512u + xfer.word * 4u;
    uint32_t w;
    memcpy(&w, p, 4);                          /* raw, as the kernel takes it */
    if (++xfer.word == 128) {
        block_done();
    }
    return w;
}

void sim_fifo_wr(uint32_t v)
{
    if (xfer.dir != 2) {
        bad_order++;
        CHECK(0, "a data port write with no write going");
        return;
    }
    memcpy(card.mem + xfer.blk * 512u + xfer.word * 4u, &v, 4);
    if (++xfer.word == 128) {
        block_done();
    }
}

static void card_new(int present, int v2, int sdhc, int acmd41_left, uint32_t blocks)
{
    free(card.mem);
    memset(&card, 0, sizeof card);
    memset(&xfer, 0, sizeof xfer);
    memset(regs, 0x5a, sizeof regs);           /* the controller as the firmware left it: anything */
    regs[0x30 / 4] = 0;
    prog_polls = 0;
    card.present = present;
    card.v2 = v2;
    card.sdhc = sdhc;
    card.acmd41_left = acmd41_left;
    card.blocks = blocks;
    card.state = ST_TRAN;                      /* the firmware read kernel8.img: the card is selected already */
    card.mem = malloc((size_t)blocks * 512u);
    for (uint32_t i = 0; i < blocks * 512u; i++) {
        card.mem[i] = (uint8_t)(i * 7u + (i >> 9) * 13u);
    }
    mbox_gpio_calls = 0;
    bad_order = 0;
}

static uint8_t buf[64 * 512] __attribute__((aligned(16)));

static void sdhc_card(void)
{
    printf("-- an SDHC card, 16 MB, three ACMD41s before it is ready\n");
    card_new(1, 1, 1, 3, 32768);
    uint32_t rca = 0, ccs = 0;
    int wide = 0;
    int e = psmac_emmc2_init(&rca, &ccs, &wide);
    CHECK(e == 0, "init %d (status %08x)", e, psmac_emmc2_status());
    CHECK(rca == 0x4567u && ccs == 1 && wide == 1, "rca %x ccs %u wide %d", rca, ccs, wide);
    CHECK(card.wide && (R(0x28) & 2u), "four data lines: the card %d, the controller %x", card.wide, R(0x28));
    uint32_t c = R(0x2c), div = ((c >> 8) & 0xffu) | (((c >> 6) & 3u) << 8);
    CHECK(div == 2 && (c & 7u) == 7u, "the card's clock: divider %u, control %x (25 MHz from 100 is 2)", div, c);
    CHECK(mbox_gpio_calls == 1 && mbox_gpio_line == 132 && mbox_gpio_state == 0, "the regulator: %d calls, line %d to %d",
          mbox_gpio_calls, mbox_gpio_line, mbox_gpio_state);
    CHECK((R(0x28) & 0xf00u) == 0xf00u && R(0x3c) == 0, "3.3 V, no UHS: host %x host2 %x", R(0x28), R(0x3c));

    e = psmac_emmc2_read(5, buf, 1);
    CHECK(e == 0 && !memcmp(buf, card.mem + 5 * 512, 512), "one sector: %d", e);
    e = psmac_emmc2_read(100, buf, 8);
    CHECK(e == 0 && !memcmp(buf, card.mem + 100 * 512, 8 * 512), "eight sectors: %d", e);
    e = psmac_emmc2_read(1000, buf, 64);
    CHECK(e == 0 && !memcmp(buf, card.mem + 1000 * 512, 64 * 512), "64 sectors: %d", e);

    for (int i = 0; i < 512; i++) {
        buf[i] = (uint8_t)(0xa5 ^ i);
    }
    e = psmac_emmc2_write_start(200, buf);
    CHECK(e == 0, "write start %d", e);
    int k = 0, polls = 0;
    while ((k = psmac_emmc2_write_poll(rca)) == 0 && polls < 1000) {
        polls++;
    }
    CHECK(k == 1 && polls > 0, "write poll %d after %d polls", k, polls);
    CHECK(!memcmp(buf, card.mem + 200 * 512, 512), "the sector written");
    CHECK(card.state == ST_TRAN, "the card back in transfer: %d", card.state);
    CHECK(psmac_emmc2_write_poll(rca) < 0, "a poll with no write pending");

    for (int i = 0; i < 16 * 512; i++) {
        buf[i] = (uint8_t)(i * 3 + 1);
    }
    e = psmac_emmc2_write_multi(300, buf, 16, rca);
    CHECK(e == 0 && !memcmp(buf, card.mem + 300 * 512, 16 * 512), "sixteen sectors written: %d", e);
    memset(buf, 0, 16 * 512);
    e = psmac_emmc2_read(300, buf, 16);
    CHECK(e == 0 && !memcmp(buf, card.mem + 300 * 512, 16 * 512), "and read back: %d", e);

    e = psmac_emmc2_read(32760, buf, 16);
    CHECK(e < 0, "a run past the card's end: %d", e);
    e = psmac_emmc2_read(32767, buf, 1);
    CHECK(e == 0 && !memcmp(buf, card.mem + 32767u * 512, 512), "the last sector after that: %d", e);
    CHECK(psmac_emmc2_read(0, buf, 0) < 0, "a read of no sectors");
    CHECK(bad_order == 0, "%d commands or data accesses out of order", bad_order);
}

static void sdsc_card(void)
{
    printf("-- an SDSC card (version 2, byte addresses)\n");
    card_new(1, 1, 0, 1, 4096);
    uint32_t rca = 0, ccs = 9;
    int wide = 0;
    int e = psmac_emmc2_init(&rca, &ccs, &wide);
    CHECK(e == 0 && ccs == 0, "init %d ccs %u", e, ccs);
    CHECK(card.blocklen16 == 512, "CMD16 with %d", card.blocklen16);
    e = psmac_emmc2_read(3 * 512, buf, 4);
    CHECK(e == 0 && !memcmp(buf, card.mem + 3 * 512, 4 * 512), "four sectors at byte 1536: %d", e);
    CHECK(bad_order == 0, "%d commands or data accesses out of order", bad_order);
}

static void v1_card(void)
{
    printf("-- a version 1 card: no answer to CMD8\n");
    card_new(1, 0, 0, 2, 2048);
    uint32_t rca = 0, ccs = 9;
    int wide = 0;
    int e = psmac_emmc2_init(&rca, &ccs, &wide);
    CHECK(e == 0 && ccs == 0, "init %d ccs %u", e, ccs);
    e = psmac_emmc2_read(0, buf, 1);
    CHECK(e == 0 && !memcmp(buf, card.mem, 512), "sector 0: %d", e);
}

static void stuck_card(void)
{
    printf("-- a card that never powers up\n");
    card_new(1, 1, 1, -1, 2048);
    uint32_t rca = 0, ccs = 0;
    int wide = 0;
    uint64_t t0 = psmac_counter();
    int e = psmac_emmc2_init(&rca, &ccs, &wide);
    uint64_t took = psmac_counter() - t0;
    CHECK(e == -14, "init %d (-14: not ready)", e);
    CHECK(took >= 1500000u && took < 3000000u, "gave up after %llu us", (unsigned long long)took);
}

static void no_card(void)
{
    printf("-- no card\n");
    card_new(0, 0, 0, 0, 1);
    uint32_t rca = 0, ccs = 0;
    int wide = 0;
    uint64_t t0 = psmac_counter();
    int e = psmac_emmc2_init(&rca, &ccs, &wide);
    uint64_t took = psmac_counter() - t0;
    CHECK(e < 0, "init %d", e);
    CHECK(took < 3000000u, "gave up after %llu us", (unsigned long long)took);
}

int main(void)
{
    sdhc_card();
    sdsc_card();
    v1_card();
    stuck_card();
    no_card();
    free(card.mem);
    printf("emmc2_test: %s (%d failed)\n", fails ? "FAILED" : "all passed", fails);
    return fails != 0;
}
