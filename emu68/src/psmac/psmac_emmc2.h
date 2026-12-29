// SPDX-License-Identifier: MPL-2.0
// The Pi 4's SD card controller (psmac_emmc2.c), for psmac_card.c. An address is a block number on an SDHC or
// SDXC card and a byte address on an older one, as the card's commands take it.
#pragma once
#include <stdint.h>

int psmac_emmc2_init(uint32_t *rca_out, uint32_t *ccs_out, int *wide_out);
int psmac_emmc2_read(uint32_t addr, uint8_t *buf, uint32_t n);
int psmac_emmc2_write_start(uint32_t addr, const uint8_t *buf);
int psmac_emmc2_write_poll(uint32_t rca);
int psmac_emmc2_wait_ready(uint32_t rca);
int psmac_emmc2_write_multi(uint32_t addr, const uint8_t *buf, uint32_t n, uint32_t rca);
uint32_t psmac_emmc2_status(void);
