// SPDX-License-Identifier: MPL-2.0
// apm_test.c - emu68/src/psmac/psmac_apm.c on the host: disk images built in memory (a bare HFS volume, partition
// maps with and without a driver, a data partition before the startup one, broken maps) and what the scanner says
// of each, which is what decides SCSI ID 0 or a PiDisk volume on the solo board (docs/08 item 198).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "psmac_apm.h"

#define BLOCKS 4096
static uint8_t disk[BLOCKS * 512];
static int fails;
static int reads;

static int rd(void* ctx, uint32_t block, uint8_t* out)
{
    uint32_t n = *(uint32_t*)ctx;
    reads++;
    if (block >= n) {
        return 0;
    }
    memcpy(out, disk + (size_t)block * 512, 512);
    return 1;
}

static void be32(uint8_t* p, uint32_t v)
{
    p[0] = v >> 24;
    p[1] = v >> 16;
    p[2] = v >> 8;
    p[3] = v;
}

static void hfs(uint32_t first, int boot)
{
    uint8_t* p = disk + (size_t)first * 512;
    if (boot) {
        p[0] = 'L';
        p[1] = 'K';
    }
    p[1024] = 'B';
    p[1025] = 'D';
}

static void ddm(uint16_t drivers)
{
    disk[0] = 'E';
    disk[1] = 'R';
    disk[2] = 2;
    be32(disk + 4, BLOCKS);
    disk[16] = drivers >> 8;
    disk[17] = drivers;
}

static void entry(uint32_t i, uint32_t entries, uint32_t start, uint32_t count, const char* type)
{
    uint8_t* p = disk + (size_t)i * 512;
    p[0] = 'P';
    p[1] = 'M';
    be32(p + 4, entries);
    be32(p + 8, start);
    be32(p + 12, count);
    strcpy((char*)p + 48, type);
}

static void check(const char* what, int want_kind, uint32_t first, uint32_t count, int boot, int drivers)
{
    uint32_t n = BLOCKS;
    uint8_t buf[512];
    struct PsmacApm a;
    int kind = psmac_apm_scan(rd, &n, BLOCKS, buf, &a);
    int ok = kind == want_kind;
    if (ok && (want_kind == PSMAC_APM_FLAT || want_kind == PSMAC_APM_HFS)) {
        ok = a.first == first && a.count == count && a.boot == boot;
    }
    if (ok && drivers >= 0) {
        ok = a.drivers == drivers;
    }
    printf("%s %s: kind %d first %u count %u boot %d drivers %u\n", ok ? "ok  " : "FAIL", what, kind, a.first,
           a.count, a.boot, a.drivers);
    fails += !ok;
    memset(disk, 0, sizeof(disk));
}

int main(void)
{
    check("an empty image", PSMAC_APM_UNKNOWN, 0, 0, 0, 0);

    hfs(0, 1);
    check("a bare HFS volume with boot blocks", PSMAC_APM_FLAT, 0, BLOCKS, 1, 0);

    hfs(0, 0);
    check("a bare HFS volume without", PSMAC_APM_FLAT, 0, BLOCKS, 0, 0);

    ddm(0);
    entry(1, 2, 1, 63, "Apple_partition_map");
    entry(2, 2, 64, 4000, "Apple_HFS");
    hfs(64, 1);
    check("a map without a driver (the CR85 floppy)", PSMAC_APM_HFS, 64, 4000, 1, 0);

    ddm(1);
    entry(1, 3, 1, 63, "Apple_partition_map");
    entry(2, 3, 64, 32, "Apple_Driver43");
    entry(3, 3, 96, 4000, "Apple_HFS");
    hfs(96, 1);
    check("a map with a driver", PSMAC_APM_HFS, 96, 4000, 1, 1);

    ddm(0);
    entry(1, 3, 1, 63, "Apple_partition_map");
    entry(2, 3, 64, 1000, "Apple_HFS");
    entry(3, 3, 1064, 3000, "Apple_HFS");
    hfs(64, 0);
    hfs(1064, 1);
    check("a data partition before the startup one", PSMAC_APM_HFS, 1064, 3000, 1, 0);

    ddm(0);
    entry(1, 3, 1, 63, "Apple_partition_map");
    entry(2, 3, 64, 1000, "Apple_HFS");
    entry(3, 3, 1064, 3000, "Apple_HFS");
    hfs(64, 1);
    hfs(1064, 1);
    check("two startup partitions: the first", PSMAC_APM_HFS, 64, 1000, 1, 0);

    ddm(0);
    entry(1, 2, 1, 63, "Apple_partition_map");
    entry(2, 2, 64, 4000, "Apple_UNIX_SVR2");
    check("a map without HFS (A/UX, Linux)", PSMAC_APM_NO_HFS, 0, 0, 0, 0);

    ddm(0);
    entry(1, 2, 1, 63, "Apple_partition_map");
    entry(2, 2, 64, 4000, "Apple_HFS");
    check("an Apple_HFS entry with no volume in it", PSMAC_APM_NO_HFS, 0, 0, 0, 0);

    ddm(0);
    entry(1, 2, 1, 63, "Apple_partition_map");
    entry(2, 2, 64, 5000, "Apple_HFS");
    hfs(64, 1);
    check("a partition past the end of the disk", PSMAC_APM_NO_HFS, 0, 0, 0, 0);

    ddm(0);
    entry(1, 2, 1, 63, "Apple_partition_map");
    entry(2, 2, 2, 4000, "Apple_HFS");
    hfs(2, 0);
    check("a partition over the map itself", PSMAC_APM_NO_HFS, 0, 0, 0, 0);

    ddm(0);
    entry(1, 300, 1, 63, "Apple_partition_map");
    check("a map of 300 entries", PSMAC_APM_BAD, 0, 0, 0, -1);

    ddm(0);
    check("a descriptor and no map", PSMAC_APM_BAD, 0, 0, 0, -1);

    ddm(0);
    disk[2] = 8;
    check("a map of 4096-byte blocks", PSMAC_APM_BAD, 0, 0, 0, -1);

    ddm(0);
    entry(1, 3, 1, 63, "Apple_partition_map");
    entry(2, 3, 64, 4000, "Apple_HFS");
    hfs(64, 1);
    check("a map shorter than its count says, after an HFS partition", PSMAC_APM_HFS, 64, 4000, 1, 0);

    // a short image: the reader refuses blocks past its end
    {
        uint32_t n = 2;
        uint8_t buf[512];
        struct PsmacApm a;
        ddm(0);
        int kind = psmac_apm_scan(rd, &n, 2, buf, &a);
        printf("%s an image of 2 blocks: kind %d\n", kind == PSMAC_APM_UNKNOWN ? "ok  " : "FAIL", kind);
        fails += kind != PSMAC_APM_UNKNOWN;
        memset(disk, 0, sizeof(disk));
    }

    // every random descriptor and map terminates within 2 + 2 * 256 reads and never reports a volume outside the disk
    srand(86);
    for (int t = 0; t < 20000; t++) {
        uint32_t n = BLOCKS;
        uint8_t buf[512];
        struct PsmacApm a;
        for (int i = 0; i < 8 * 512; i++) {
            disk[i] = (uint8_t)rand();
        }
        disk[0] = 'E';
        disk[1] = 'R';
        disk[2] = 2;
        disk[3] = 0;
        for (int b = 1; b < 8; b++) {
            disk[b * 512] = 'P';
            disk[b * 512 + 1] = 'M';
            disk[b * 512 + 4] = 0;
            disk[b * 512 + 5] = 0;
            disk[b * 512 + 6] = 0;
            disk[b * 512 + 7] = rand() % 8;
            if (rand() & 1) {
                strcpy((char*)disk + b * 512 + 48, "Apple_HFS");
            }
        }
        reads = 0;
        int kind = psmac_apm_scan(rd, &n, BLOCKS, buf, &a);
        if (reads > 2 + 2 * 256 * 2 || (kind == PSMAC_APM_HFS && (a.first + a.count > BLOCKS || a.count < 3))) {
            printf("FAIL random map %d: kind %d reads %d first %u count %u\n", t, kind, reads, a.first, a.count);
            fails++;
            break;
        }
        memset(disk, 0, 8 * 512);
    }
    printf("random maps: done\n");
    printf(fails ? "apm_test: %d failed\n" : "apm_test: passed\n", fails);
    return fails != 0;
}
