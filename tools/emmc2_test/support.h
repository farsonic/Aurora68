/* SPDX-License-Identifier: MPL-2.0
 *
 * tools/emmc2_test/support.h - stands in for the kernel's include/support.h when emmc2_test.c compiles
 * emu68/src/psmac/psmac_emmc2.c on the host: the register accesses and the data port go to the simulated
 * controller in emmc2_test.c, kprintf to stdout, the timer runs at 1 MHz.
 */
#pragma once
#include <stdint.h>
#include <stdio.h>

uint32_t sim_rd(uintptr_t a);
void sim_wr(uintptr_t a, uint32_t v);
uint32_t sim_fifo_rd(void);
void sim_fifo_wr(uint32_t v);

static inline uint32_t rd32le(uintptr_t a) { return sim_rd(a); }
static inline void wr32le(uintptr_t a, uint32_t v) { sim_wr(a, v); }
#define kprintf printf
#define EMMC2_FIFO_RD() sim_fifo_rd()
#define EMMC2_FIFO_WR(v) sim_fifo_wr(v)
#define EMMC2_TICKS_HZ 1000000u
