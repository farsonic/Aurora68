/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_memcost.h - a 68k instruction's cost on a period card, memory included (psmac_memcost.c).
 */
#ifndef PSMAC_MEMCOST_H
#define PSMAC_MEMCOST_H

#include <stdint.h>

/* the card the costs are for: cpu 0 the SE's 68000, 3 a 68030; khz its clock; fpu nonzero with a 68882; mem_q2 its
   own RAM's clocks for one access, in quarter clocks, or 0 for a card that runs from the SE's RAM */
void psmac_memcost_card(int cpu, uint32_t khz, int fpu, uint32_t mem_q2);
/* the instruction at op, words long: the card's quarter clocks (at least 1) */
uint32_t psmac_memcost_insn(const uint16_t *op, uint32_t words);
/* the same in 1/256 clocks */
uint32_t psmac_memcost_clocks_q8(const uint16_t *op, uint32_t words);
/* the average over a typical application's mix of instructions, in 1/256 clocks */
uint32_t psmac_memcost_mix_q8(void);

#endif
