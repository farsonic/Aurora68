// SPDX-License-Identifier: MPL-2.0
// psmac_apm.h - a disk image's HFS volume and disk driver (psmac_apm.c, docs/08 item 198)
#pragma once

#include <stdint.h>

// reads one 512-byte block of the image into out; returns 1 when it could
typedef int (*PsmacApmRead)(void* ctx, uint32_t block, uint8_t* out);

enum PsmacApmKind {
    PSMAC_APM_BAD = -1,     // a driver descriptor, but no usable partition map
    PSMAC_APM_UNKNOWN = 0,  // neither a partition map nor an HFS volume at block 0
    PSMAC_APM_FLAT = 1,     // a bare HFS volume
    PSMAC_APM_HFS = 2,      // a partition map with an HFS partition (first, count)
    PSMAC_APM_NO_HFS = 3,   // a partition map without one (A/UX, Linux, ProDOS...)
};

struct PsmacApm {
    uint32_t first;         // the HFS volume's first block and length
    uint32_t count;
    uint16_t drivers;       // sbDrvrCount: disk drivers the ROM could load from the image
    uint8_t boot;           // the volume's boot blocks carry 'LK'
};

// buf: 512 bytes of the caller's for the blocks read
int psmac_apm_scan(PsmacApmRead read, void* ctx, uint32_t blocks, uint8_t* buf, struct PsmacApm* out);

// readers of the kernel's (psmac_mbox.c): an image in memory, one served from the card (ctx: an int, its handle)
struct PsmacApmRam {
    uint8_t* data;
    uint32_t blocks;
};
int psmac_apm_read_ram(void* ctx, uint32_t block, uint8_t* out);
int psmac_apm_read_card(void* ctx, uint32_t block, uint8_t* out);
