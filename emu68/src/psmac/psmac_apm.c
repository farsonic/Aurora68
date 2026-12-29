// SPDX-License-Identifier: MPL-2.0
// psmac_apm.c - what a disk image holds: a bare HFS volume, or an Apple partition map with HFS partitions and
// perhaps a disk driver. PiDisk serves one HFS volume a unit and the solo board chooses between a SCSI disk and a
// PiDisk volume by it (docs/08 item 198). Blocks come through a reader, so the same code serves images in memory,
// on the card and on the host, and runs in tools/apm_test.

#include <stdint.h>
#include "psmac_apm.h"

#define APM_MAX_ENTRIES 256

static uint32_t apm_be32(const uint8_t* p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static int apm_is_hfs_type(const uint8_t* p)
{
    static const char want[] = "Apple_HFS";
    for (unsigned i = 0; i < sizeof(want); i++) {
        if (p[i] != (uint8_t)want[i]) {
            return 0;
        }
    }
    return 1;
}

// An HFS volume at block first: its master directory block ('BD', block 2); boot is set when its boot blocks
// carry the 'LK' signature the Start Manager looks for
static int apm_hfs_at(PsmacApmRead read, void* ctx, uint32_t first, uint32_t count, uint8_t* buf, int* boot)
{
    if (count < 3 || !read(ctx, first + 2, buf) || buf[0] != 'B' || buf[1] != 'D') {
        return 0;
    }
    *boot = read(ctx, first, buf) && buf[0] == 'L' && buf[1] == 'K';
    return 1;
}

int psmac_apm_scan(PsmacApmRead read, void* ctx, uint32_t blocks, uint8_t* buf, struct PsmacApm* out)
{
    *out = (struct PsmacApm){ 0 };
    if (blocks < 3 || !read(ctx, 0, buf)) {
        return PSMAC_APM_UNKNOWN;
    }
    if (buf[0] != 'E' || buf[1] != 'R') {
        int boot = 0;
        if (!apm_hfs_at(read, ctx, 0, blocks, buf, &boot)) {
            return PSMAC_APM_UNKNOWN;
        }
        out->first = 0;
        out->count = blocks;
        out->boot = boot;
        return PSMAC_APM_FLAT;
    }
    // the driver descriptor: block size 512 only, the number of drivers in sbDrvrCount
    if (buf[2] != 2 || buf[3] != 0) {
        return PSMAC_APM_BAD;
    }
    out->drivers = (uint16_t)(buf[16] << 8 | buf[17]);
    uint32_t limit = apm_be32(buf + 4);
    if (limit == 0 || limit > blocks) {
        limit = blocks;
    }
    uint32_t entries = 1;
    for (uint32_t i = 1; i <= entries; i++) {
        if (!read(ctx, i, buf) || buf[0] != 'P' || buf[1] != 'M') {
            return out->count ? PSMAC_APM_HFS : PSMAC_APM_BAD;
        }
        if (i == 1) {
            entries = apm_be32(buf + 4);
            if (entries == 0 || entries > APM_MAX_ENTRIES || entries >= limit) {
                return PSMAC_APM_BAD;
            }
        }
        if (!apm_is_hfs_type(buf + 48)) {
            continue;
        }
        uint32_t start = apm_be32(buf + 8);
        uint32_t count = apm_be32(buf + 12);
        if (start <= entries || start >= limit || count < 3 || count > limit - start) {
            continue;
        }
        int boot = 0;
        if (!apm_hfs_at(read, ctx, start, count, buf, &boot)) {
            continue;
        }
        // the first HFS partition, or a later one with boot blocks ahead of a data partition without them
        if (!out->count || (boot && !out->boot)) {
            out->first = start;
            out->count = count;
            out->boot = boot;
        }
    }
    return out->count ? PSMAC_APM_HFS : PSMAC_APM_NO_HFS;
}
