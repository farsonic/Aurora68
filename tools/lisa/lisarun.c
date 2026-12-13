/* SPDX-License-Identifier: MPL-2.0
 *
 * lisarun.c — runs the Lisa board (emu68/src/lisa/lisa_board.c) on the host from the user's ROMs and writes its
 * screen, for bring-up and tests (docs/28-lisa.md).
 *
 * Backstory (13 December 2026): the first Lisa boot happened here, before any Pi kernel. Usage:
 *   lisarun --hi 341-0175-H --lo 341-0176-H [--io 341-0290-B] [--vsrom FILE] [--seconds S] [--screen out.pbm]
 *           [--speed X] [--trace N] [--log]     (--speed: the 68000 at X times the Lisa's own, the rest as it was)
 * The ROMs are the user's; nothing here carries any.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lisa_board.h"
#include "musashi/m68k.h"

static int load(const char *path, uint8_t *buf, size_t size)
{
    FILE *f = fopen(path, "rb");
    size_t n;

    if (!f) {
        fprintf(stderr, "lisarun: cannot open %s\n", path);
        return -1;
    }
    n = fread(buf, 1, size, f);
    fclose(f);
    if (n != size) {
        fprintf(stderr, "lisarun: %s: %zu bytes, wanted %zu\n", path, n, size);
        return -1;
    }
    return 0;
}

static int log_on;
static long trace_left;
static uint32_t pc_ring[64];
static unsigned pc_pos;

static void logLine(struct LisaMachine *m, const char *fmt, unsigned a, unsigned b)
{
    (void)m;
    if (log_on) {
        printf(fmt, a, b);
        printf("\n");
    }
}

static void onInstruction(struct LisaMachine *m, uint32_t pc)
{
    pc_ring[pc_pos++ & 63] = pc;
    if (trace_left > 0) {
        char buf[100];

        m68k_disassemble(buf, pc, M68K_CPU_TYPE_68000);
        printf("%10llu %06x  %s\n", (unsigned long long)(m->cycles), pc, buf);
        trace_left--;
    }
}

static void writeScreen(const struct LisaMachine *m, const char *path)
{
    int w, h, y;
    const uint8_t *p = lisaScreen(m, &w, &h);
    FILE *f = fopen(path, "wb");

    if (!f) {
        return;
    }
    fprintf(f, "P4\n%d %d\n", w, h);
    for (y = 0; y < h; y++) {
        fwrite(p + (size_t)y * (size_t)(w / 8), 1, (size_t)(w / 8), f);
    }
    fclose(f);
}

int main(int argc, char **argv)
{
    static uint8_t hi[8192], lo[8192], rom[16384], io[4096], vs[256];
    static struct LisaMachine m;
    const char *hi_path = 0, *lo_path = 0, *io_path = 0, *vs_path = 0, *screen = "lisa-screen.pbm";
    double seconds = 5, speed = 1;
    uint8_t *ram;
    int i;
    uint64_t total;

    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--hi") && i + 1 < argc) {
            hi_path = argv[++i];
        } else if (!strcmp(argv[i], "--lo") && i + 1 < argc) {
            lo_path = argv[++i];
        } else if (!strcmp(argv[i], "--io") && i + 1 < argc) {
            io_path = argv[++i];
        } else if (!strcmp(argv[i], "--vsrom") && i + 1 < argc) {
            vs_path = argv[++i];
        } else if (!strcmp(argv[i], "--seconds") && i + 1 < argc) {
            seconds = atof(argv[++i]);
        } else if (!strcmp(argv[i], "--screen") && i + 1 < argc) {
            screen = argv[++i];
        } else if (!strcmp(argv[i], "--trace") && i + 1 < argc) {
            trace_left = atol(argv[++i]);
        } else if (!strcmp(argv[i], "--speed") && i + 1 < argc) {
            speed = atof(argv[++i]);
        } else if (!strcmp(argv[i], "--log")) {
            log_on = 1;
        } else {
            fprintf(stderr, "lisarun: unknown argument %s\n", argv[i]);
            return 2;
        }
    }
    if (!hi_path || !lo_path || load(hi_path, hi, sizeof(hi)) || load(lo_path, lo, sizeof(lo))) {
        fprintf(stderr, "usage: lisarun --hi HI --lo LO [--io IOROM] [--vsrom VSROM] [--seconds S]\n");
        return 2;
    }
    for (i = 0; i < 8192; i++) {
        rom[2 * i] = hi[i];
        rom[2 * i + 1] = lo[i];
    }
    if (io_path && load(io_path, io, sizeof(io))) {
        return 2;
    }
    if (vs_path && load(vs_path, vs, sizeof(vs))) {
        return 2;
    }
    ram = calloc(1, LISA_RAM_MAX);
    if (!ram) {
        return 1;
    }
    lisaInit(&m, ram, rom, io_path ? io : 0, vs_path ? vs : 0);
    m.log = logLine;
    m.on_instruction = onInstruction;
    lisaReset(&m);
    lisaSetSpeed(&m, (uint32_t)(speed * 16));
    total = (uint64_t)(seconds * LISA_CPU_HZ);
    while (m.cycles < total) {
        lisaRun(&m, LISA_CPU_HZ / 10);
    }
    writeScreen(&m, screen);
    printf("lisarun: %.2f s emulated, PC %06x, SETUP %d, bus errors %u (last %06x), 6504 cycles %llu, COPS commands %u\n",
           (double)m.cycles / LISA_CPU_HZ, lisaCpuPc(), m.mmu.setup, m.bus_errors, m.last_bus_error_address,
           (unsigned long long)m.fdc.cycles, m.cops.commands);
    printf("lisarun: last PCs:");
    for (i = 0; i < 16; i++) {
        printf(" %06x", pc_ring[(pc_pos - 16 + i) & 63]);
    }
    printf("\n");
    free(ram);
    return 0;
}
