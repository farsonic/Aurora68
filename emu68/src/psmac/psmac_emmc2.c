// SPDX-License-Identifier: MPL-2.0
//
// psmac_emmc2.c: the Pi 4's SD card slot (BCM2711 EMMC2, a standard SD host controller) for psmac_card.c.
// Copyright (c) 2026 Aurora68 project.
//
// A Pi 3 has its card on the sdhost controller, which psmac_card.c drives itself; a Pi 4, 400 or CM4 has it on
// EMMC2 at peripheral offset 0x340000 (the Arasan at 0x300000 is the WiFi's there, alice_net.c). This is a polled
// driver with no DMA and no interrupts: 3.3 V, default speed (25 MHz), four data lines when the card takes ACMD6,
// one otherwise. Only 32-bit register accesses: Linux's sdhci-iproc gives the BCM2711 its 32-bit-only ops.
// The design follows the Pi 4 port a user submitted on 28 December 2026 (its emmc36.h): the firmware's power,
// regulator and clock tags, the reset order, the CMD8 rule. docs/08 item 195 is the story.
#include <stdint.h>
#include "support.h"
#include "psmac.h"
#include "psmac_emmc2.h"

#define EMMC2_BASE (PSMAC_PERIPH_HI + 0x340000u)

#define REG_BLOCK 0x04u       // block size (bits 0-11), block count (bits 16-31)
#define REG_ARG 0x08u
#define REG_CMD 0x0cu         // transfer mode (bits 0-15), command (bits 16-31)
#define REG_RESP0 0x10u
#define REG_DATA 0x20u
#define REG_PRESENT 0x24u
#define REG_HOST1 0x28u       // host control 1, power control (bits 8-15)
#define REG_CLOCK 0x2cu       // clock control, timeout (bits 16-19), software reset (bits 24-26)
#define REG_IRQ 0x30u         // normal (bits 0-15) and error (bits 16-31) status
#define REG_IRQ_ENABLE 0x34u
#define REG_IRQ_SIGNAL 0x38u
#define REG_HOST2 0x3cu

// The data port's words are taken and given raw, so the bytes keep the card's order on the big-endian kernel.
// tools/emmc2test gives its own, to run this file against a simulated controller.
#ifndef EMMC2_FIFO_RD
#define EMMC2_FIFO_RD() (*(volatile uint32_t*)(uintptr_t)(EMMC2_BASE + REG_DATA))
#define EMMC2_FIFO_WR(v) (*(volatile uint32_t*)(uintptr_t)(EMMC2_BASE + REG_DATA) = (v))
#endif

#define PRESENT_CMD_INHIBIT 0x1u
#define PRESENT_DAT_INHIBIT 0x2u

#define IRQ_CMD_DONE 0x1u
#define IRQ_DATA_DONE 0x2u
#define IRQ_WRITE_READY 0x10u
#define IRQ_READ_READY 0x20u
#define IRQ_ERRORS 0xffff8000u
#define IRQ_CMD_TIMEOUT 0x10000u

#define RESET_ALL 0x01000000u
#define RESET_LINES 0x06000000u   // the command and data lines

#define MODE_COUNT 0x02u
#define MODE_AUTO_CMD12 0x04u
#define MODE_READ 0x10u
#define MODE_MULTI 0x20u

#define CMD_DATA (1u << 21)
#define CMD_INDEX_CHECK (1u << 20)
#define CMD_CRC_CHECK (1u << 19)
#define RSP_NONE 0u
#define RSP_136 (1u << 16)
#define RSP_48 (2u << 16)
#define RSP_48_BUSY (3u << 16)

#define R1_ERRORS 0xfff9a008u     // the R1 card status bits that mean the command failed

#define MBOX_SET_POWER 0x00028001u
#define MBOX_SET_GPIO 0x00038041u
#define MBOX_GET_CLOCK 0x00030002u
#define CLOCK_EMMC2 12u
#define EXPANDER_SD_1V8 132u      // the expander's line 4: the card's I/O regulator at 1.8 V when set

extern int alice_mbox_once(uint32_t tag, uint32_t a, uint32_t b, uint32_t out[2]);
extern uint64_t psmac_counter(void);
extern void bt_pi_uart_pump(void) __attribute__((weak));

static uint32_t base_hz, card_hz, last_irq;
static int write_pending;
static uint32_t write_t0;

static uint64_t ticks_hz(void)
{
#ifdef EMMC2_TICKS_HZ
    return EMMC2_TICKS_HZ;
#else
    uint64_t v;
    __asm__ volatile("mrs %0, CNTFRQ_EL0" : "=r"(v));
    return v;
#endif
}

static uint32_t now_ms(void)
{
    return (uint32_t)(psmac_counter() / (ticks_hz() / 1000u));
}

// The Bluetooth UART's bytes are taken during every wait, as psmac_card.c's own waits do (docs/21).
static void pump(void)
{
    if (bt_pi_uart_pump) {
        bt_pi_uart_pump();
    }
}

static void delay_us(uint32_t us)
{
    uint64_t end = psmac_counter() + ticks_hz() * us / 1000000u;
    while (psmac_counter() < end) {
        pump();
    }
}

static uint32_t reg_rd(uint32_t off)
{
    return rd32le(EMMC2_BASE + off);
}

static void reg_wr(uint32_t off, uint32_t v)
{
    wr32le(EMMC2_BASE + off, v);
    // Writes closer than two card clocks apart can be lost at the identification clock (Linux sdhci-iproc).
    if (card_hz && card_hz <= 400000u) {
        delay_us(10);
    }
}

static int wait_reg(uint32_t off, uint32_t mask, uint32_t want, uint32_t limit_ms)
{
    uint32_t t0 = now_ms();
    for (;;) {
        if ((reg_rd(off) & mask) == want) {
            return 0;
        }
        if (now_ms() - t0 >= limit_ms) {
            return -1;
        }
        pump();
    }
}

// An error: its status kept for the log, the command and data lines reset, the status cleared.
static int fail(int code)
{
    last_irq = reg_rd(REG_IRQ);
    reg_wr(REG_CLOCK, reg_rd(REG_CLOCK) | RESET_LINES);
    wait_reg(REG_CLOCK, RESET_LINES, 0, 100);
    reg_wr(REG_IRQ, 0xffffffffu);
    write_pending = 0;
    return code;
}

static int wait_irq(uint32_t bit, uint32_t limit_ms)
{
    uint32_t t0 = now_ms();
    for (;;) {
        uint32_t irq = reg_rd(REG_IRQ);
        if (irq & IRQ_ERRORS) {
            return fail(-2);
        }
        if (irq & bit) {
            reg_wr(REG_IRQ, bit);
            return 0;
        }
        if (now_ms() - t0 >= limit_ms) {
            return fail(-3);
        }
        pump();
    }
}

static int mbox(uint32_t tag, uint32_t a, uint32_t b, uint32_t out[2])
{
    int e = -9;
    for (int i = 0; i < 20 && e == -9; i++) {
        e = alice_mbox_once(tag, a, b, out);
        if (e == -9) {
            delay_us(5000);
        }
    }
    return e;
}

static int set_clock(uint32_t hz)
{
    uint32_t div = (base_hz + 2u * hz - 1u) / (2u * hz);      // the card's clock is base / (2 div), div 0: base
    if (base_hz <= hz) {
        div = 0;
    }
    if (div > 0x3ffu) {
        return -1;
    }
    uint32_t c = reg_rd(REG_CLOCK) & ~0xffe7u & ~0x000f0000u;
    reg_wr(REG_CLOCK, c);                                       // the card's clock off while it changes
    c |= ((div & 0xffu) << 8) | ((div & 0x300u) >> 2) | 1u | (0xeu << 16);
    reg_wr(REG_CLOCK, c);
    if (wait_reg(REG_CLOCK, 2u, 2u, 100)) {                     // the internal clock stable
        return -2;
    }
    reg_wr(REG_CLOCK, c | 4u);
    delay_us(2000);
    card_hz = div ? base_hz / (2u * div) : base_hz;
    return 0;
}

// One command: 0, or below 0 with the status in last_irq. rsp gets the first response word.
static int command(uint32_t idx, uint32_t arg, uint32_t kind, uint32_t mode, uint32_t *rsp)
{
    uint32_t inhibit = PRESENT_CMD_INHIBIT;
    if (kind == RSP_48_BUSY || (mode & MODE_COUNT)) {
        inhibit |= PRESENT_DAT_INHIBIT;
    }
    if (wait_reg(REG_PRESENT, inhibit, 0, 100)) {
        return fail(-1);
    }
    reg_wr(REG_IRQ, 0xffffffffu);
    uint32_t c = (idx << 24) | kind | mode;
    if (kind == RSP_48 || kind == RSP_48_BUSY) {
        c |= CMD_CRC_CHECK | CMD_INDEX_CHECK;
    } else if (kind == RSP_136) {
        c |= CMD_CRC_CHECK;
    }
    if (idx == 41) {
        c &= ~(CMD_CRC_CHECK | CMD_INDEX_CHECK);                // R3: neither a CRC nor the command's index
    }
    if (mode & MODE_COUNT) {
        c |= CMD_DATA;
    }
    reg_wr(REG_ARG, arg);
    reg_wr(REG_CMD, c);
    int e = wait_irq(IRQ_CMD_DONE, 100);
    if (e) {
        return e;
    }
    if (rsp) {
        *rsp = reg_rd(REG_RESP0);
        if (kind != RSP_136 && (*rsp & R1_ERRORS) && idx != 41 && idx != 3 && idx != 8) {
            return fail(-4);
        }
    }
    if (kind == RSP_48_BUSY) {
        return wait_irq(IRQ_DATA_DONE, 1000);
    }
    return 0;
}

static int app_command(uint32_t rca, uint32_t idx, uint32_t arg, uint32_t *rsp)
{
    uint32_t r1;
    if (command(55, rca << 16, RSP_48, 0, &r1)) {
        return -1;
    }
    return command(idx, arg, RSP_48, 0, rsp);
}

int psmac_emmc2_init(uint32_t *rca_out, uint32_t *ccs_out, int *wide_out)
{
    uint32_t out[2] = { 0, 0 };
    card_hz = 0;
    write_pending = 0;
    // The card's power: on already, as the firmware read kernel8.img from it; asked anyway, waiting until it is.
    int e = mbox(MBOX_SET_POWER, 0, 3, out);
    if (e == 0 && (out[1] & 2u)) {
        return -10;                                             // the firmware says there is no such device
    }
    // The card's I/O at 3.3 V (the expander's SD_1V8 line low), as Linux's device tree has it.
    e = mbox(MBOX_SET_GPIO, EXPANDER_SD_1V8, 0, out);
    if (e) {
        kprintf("[CARD] EMMC2: the firmware did not set the card's regulator (%d): left as it is\n", e);
    }
    delay_us(5000);
    e = mbox(MBOX_GET_CLOCK, CLOCK_EMMC2, 0, out);
    base_hz = !e && out[1] >= 1000000u ? out[1] : 100000000u;
    if (e) {
        kprintf("[CARD] EMMC2: the firmware did not give the controller's clock (%d): 100 MHz assumed\n", e);
    }
    reg_wr(REG_IRQ_SIGNAL, 0);
    reg_wr(REG_CLOCK, reg_rd(REG_CLOCK) | RESET_ALL);
    if (wait_reg(REG_CLOCK, RESET_ALL, 0, 100)) {
        last_irq = reg_rd(REG_CLOCK);
        return -11;
    }
    reg_wr(REG_HOST1, 0x0f00u);                                 // bus power on at 3.3 V, one data line
    reg_wr(REG_HOST2, 0);                                       // no UHS, no 1.8 V signalling
    reg_wr(REG_IRQ_ENABLE, 0xffffffffu);                        // every status latched, none signalled
    reg_wr(REG_IRQ_SIGNAL, 0);
    reg_wr(REG_IRQ, 0xffffffffu);
    delay_us(2000);
    if (set_clock(400000)) {
        return -12;
    }
    uint32_t rsp = 0, rca = 0;
    command(0, 0, RSP_NONE, 0, 0);
    delay_us(2000);
    int v2 = command(8, 0x1aa, RSP_48, 0, &rsp) == 0;
    if (v2 && (rsp & 0xfffu) != 0x1aau) {
        return -13;
    }
    if (!v2 && !(last_irq & IRQ_CMD_TIMEOUT)) {
        return -13;                                             // only no answer at all means a card before version 2
    }
    uint32_t t0 = now_ms();
    for (;;) {
        e = app_command(0, 41, v2 ? 0x40ff8000u : 0x00ff8000u, &rsp);
        if (!e && (rsp & 0x80000000u)) {
            break;                                              // powered up
        }
        if (now_ms() - t0 > 1500u) {
            return -14;
        }
        delay_us(10000);
    }
    uint32_t ccs = v2 && (rsp & 0x40000000u) ? 1u : 0u;
    if (command(2, 0, RSP_136, 0, 0)) {
        return -15;
    }
    if (command(3, 0, RSP_48, 0, &rsp) || !(rca = rsp >> 16)) {
        return -16;
    }
    if (command(7, rca << 16, RSP_48_BUSY, 0, &rsp)) {
        return -17;
    }
    int wide = 0;
    if (app_command(rca, 6, 2, &rsp) == 0) {                    // four data lines
        reg_wr(REG_HOST1, reg_rd(REG_HOST1) | 2u);
        wide = 1;
    }
    if (!ccs && command(16, 512, RSP_48, 0, &rsp)) {
        return -18;
    }
    if (set_clock(25000000)) {
        return -19;
    }
    kprintf("[CARD] EMMC2: %u MHz controller clock, the card at %u kHz on %d data line%s\n", base_hz / 1000000u,
            card_hz / 1000u, wide ? 4 : 1, wide ? "s" : "");
    *rca_out = rca;
    *ccs_out = ccs;
    *wide_out = wide;
    return 0;
}

static void block_setup(uint32_t n)
{
    reg_wr(REG_BLOCK, (n << 16) | 512u);
}

// n sectors from the card's address addr (a block number, or a byte address on a card before SDHC) into buf,
// which is 4-byte aligned.
int psmac_emmc2_read(uint32_t addr, uint8_t *buf, uint32_t n)
{
    if (!n || n > 0xffffu) {
        return -1;
    }
    block_setup(n);
    uint32_t mode = MODE_COUNT | MODE_READ | (n > 1 ? MODE_MULTI | MODE_AUTO_CMD12 : 0u);
    uint32_t rsp;
    int e = command(n > 1 ? 18 : 17, addr, RSP_48, mode, &rsp);
    if (e) {
        return e;
    }
    uint32_t* p = (uint32_t*)buf;
    for (uint32_t b = 0; b < n; b++) {
        e = wait_irq(IRQ_READ_READY, 100);
        if (e) {
            return e;
        }
        for (int i = 0; i < 128; i++) {
            *p++ = EMMC2_FIFO_RD();
        }
    }
    return wait_irq(IRQ_DATA_DONE, 100);
}

// A sector's data sent; psmac_emmc2_write_poll waits for the card to have programmed it.
int psmac_emmc2_write_start(uint32_t addr, const uint8_t *buf)
{
    if (write_pending) {
        return -1;
    }
    block_setup(1);
    uint32_t rsp;
    int e = command(24, addr, RSP_48, MODE_COUNT, &rsp);
    if (e) {
        return e;
    }
    e = wait_irq(IRQ_WRITE_READY, 100);
    if (e) {
        return e;
    }
    const uint32_t* p = (const uint32_t*)buf;
    for (int i = 0; i < 128; i++) {
        EMMC2_FIFO_WR(p[i]);
    }
    write_pending = 1;
    write_t0 = now_ms();
    return 0;
}

// 1 written, 0 still programming, below 0 failed. Transfer complete comes when the card lets DAT0 go.
int psmac_emmc2_write_poll(uint32_t rca)
{
    if (!write_pending) {
        return -1;
    }
    uint32_t irq = reg_rd(REG_IRQ);
    if (irq & IRQ_ERRORS) {
        return fail(-2);
    }
    if (!(irq & IRQ_DATA_DONE)) {
        return now_ms() - write_t0 > 1000u ? fail(-3) : 0;
    }
    reg_wr(REG_IRQ, IRQ_DATA_DONE);
    write_pending = 0;
    uint32_t rsp = 0;
    if (command(13, rca << 16, RSP_48, 0, &rsp)) {
        return -4;
    }
    return ((rsp >> 9) & 0xfu) == 4u ? 1 : psmac_emmc2_wait_ready(rca);
}

// The card back in its transfer state (CMD13 says 4), for at most two seconds.
int psmac_emmc2_wait_ready(uint32_t rca)
{
    uint32_t t0 = now_ms(), rsp = 0;
    for (;;) {
        if (command(13, rca << 16, RSP_48, 0, &rsp)) {
            return -5;
        }
        if (((rsp >> 9) & 0xfu) == 4u) {
            return 1;
        }
        if (now_ms() - t0 > 2000u) {
            return -6;
        }
        pump();
    }
}

// n sectors in one command (CMD25 with the controller's own CMD12 after them).
int psmac_emmc2_write_multi(uint32_t addr, const uint8_t *buf, uint32_t n, uint32_t rca)
{
    if (write_pending || !n || n > 0xffffu) {
        return -1;
    }
    block_setup(n);
    uint32_t rsp;
    int e = command(25, addr, RSP_48, MODE_COUNT | MODE_MULTI | MODE_AUTO_CMD12, &rsp);
    if (e) {
        return e;
    }
    const uint32_t* p = (const uint32_t*)buf;
    for (uint32_t b = 0; b < n; b++) {
        e = wait_irq(IRQ_WRITE_READY, 100);
        if (e) {
            return e;
        }
        for (int i = 0; i < 128; i++) {
            EMMC2_FIFO_WR(*p++);
        }
    }
    e = wait_irq(IRQ_DATA_DONE, 2000);
    if (e) {
        return e;
    }
    return psmac_emmc2_wait_ready(rca) == 1 ? 0 : -7;
}

uint32_t psmac_emmc2_status(void)
{
    return last_irq;
}
