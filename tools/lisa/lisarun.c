/* SPDX-License-Identifier: MPL-2.0
 *
 * lisarun.c — runs the Lisa board (emu68/src/lisa/lisa_board.c) on the host from the user's ROMs and writes its
 * screen, for bring-up and tests (docs/28-lisa.md).
 *
 * Backstory (13 December 2026): the first Lisa boot happened here, before any Pi kernel. Usage:
 *   lisarun --hi 341-0175-H --lo 341-0176-H [--io 341-0290-B] [--vsrom FILE] [--seconds S] [--screen out.pbm]
 *           [--speed X] [--trace N] [--log]     (--speed: the 68000 at X times the Lisa's own, the rest as it was)
 *           [--prom 342-0172-A] [--floppy IMAGE [--insert-at S]] [--every S] [--key S:CODE[+CODE...]]...
 * The disk is writable in memory (--floppy-ro: write-protected); --save FILE writes it out at the end if it
 * changed, the image given is never written.
 * (--key: at S seconds press the keys, codes in hex as the Hardware Reference Manual numbers them, e.g. 7f+71 for
 * Apple-2, and let them go 0.2 s later)
 * The ROMs are the user's; nothing here carries any.
 * Later the same day: --prom gives the floppy state machine its PROM and --floppy puts a disk (DiskCopy 4.2 or
 * a bare 400 KB image, read only here) in the drive; --every writes the screen every S seconds as well.
 * Then the ProFile: --profile FILE puts a DiskCopy 4.2 hard disk image on the parallel port (a new, empty 5 MB
 * one if FILE does not exist), written back to FILE at the end if Lisa OS wrote to it; --click S:X,Y moves the
 * mouse to screen pixel X,Y (to the top left corner first, then a few pixels at a time) and clicks there.
 * --floppy may be given up to eight times: the disks go in one after another, each 2 s after Lisa OS ejects the
 * one before (--save writes the first; a disk named twice is the same disk).
 * --pm FILE keeps the 64 bytes of parameter memory (the floppy controller's battery-backed RAM, $FCC181) in FILE
 * from one run to the next, as the Lisa's battery does: Lisa OS finds its boot disk's driver there.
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

static int rom_watch;

static void onInstruction(struct LisaMachine *m, uint32_t pc)
{
    static uint32_t last_pc;

    if (rom_watch && (pc & 0xffc000) == 0xfe0000 && (last_pc & 0xffc000) != 0xfe0000 && last_pc != 0) {
        int k;

        fprintf(stderr, "into the boot ROM at %06x from %06x, cycle %llu, D0 %08x D1 %08x D7 %08x SR %04x\n", pc,
                last_pc, (unsigned long long)m->cycles, m68k_get_reg(0, M68K_REG_D0), m68k_get_reg(0, M68K_REG_D1),
                m68k_get_reg(0, M68K_REG_D7), m68k_get_reg(0, M68K_REG_SR));
        fprintf(stderr, "  PCs:");
        for (k = 0; k < 64; k++) {
            fprintf(stderr, " %06x", pc_ring[(pc_pos + k) & 63]);
        }
        fprintf(stderr, "\n");
        rom_watch--;
    }
    last_pc = pc;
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

struct KeyPress {
    double at;
    int n;
    uint8_t code[4];
    int state;          /* 0 waiting, 1 down, 2 done */
};

struct Click {
    double at;
    int x, y;
    int state;          /* 0 waiting, 1 to the corner, 2 to the point, 3 button down, 4 done */
    int left_x, left_y;
    double until;
};

static int parseClick(const char *arg, struct Click *c)
{
    char *end;

    c->at = strtod(arg, &end);
    if (*end != ':') {
        return 0;
    }
    c->x = (int)strtol(end + 1, &end, 10);
    if (*end != ',') {
        return 0;
    }
    c->y = (int)strtol(end + 1, &end, 10);
    return *end == 0;
}

/* one 10 ms step of a click: small moves, so no mouse scaling comes into it */
static void stepClick(struct LisaMachine *m, struct Click *c, double now)
{
    int dx, dy;

    switch (c->state) {
    case 0:
        if (now >= c->at) {
            c->state = 1;
            c->left_x = 800;
            c->left_y = 400;
        }
        break;
    case 1:
        dx = c->left_x > 4 ? 4 : c->left_x;
        dy = c->left_y > 4 ? 4 : c->left_y;
        lisaCopsMouseMove(&m->cops, -dx, -dy);
        c->left_x -= dx;
        c->left_y -= dy;
        if (!c->left_x && !c->left_y) {
            c->state = 2;
            c->left_x = c->x;
            c->left_y = c->y * 3 / 2;   /* Lisa OS moves the pointer 2 pixels down for 3 counts: tall pixels */
        }
        break;
    case 2:
        dx = c->left_x > 2 ? 2 : c->left_x;
        dy = c->left_y > 2 ? 2 : c->left_y;
        lisaCopsMouseMove(&m->cops, dx, dy);
        c->left_x -= dx;
        c->left_y -= dy;
        if (!c->left_x && !c->left_y) {
            c->state = 3;
            c->until = now + 0.3;
        }
        break;
    case 3:
        if (now >= c->until) {
            lisaCopsMouseButton(&m->cops, 1);
            c->state = 5;
            c->until = now + 0.15;
        }
        break;
    case 5:
        if (now >= c->until) {
            lisaCopsMouseButton(&m->cops, 0);
            c->state = 4;
        }
        break;
    }
}

static int parseKey(const char *arg, struct KeyPress *k)
{
    char *end;

    k->at = strtod(arg, &end);
    k->n = 0;
    k->state = 0;
    if (*end != ':') {
        return 0;
    }
    do {
        k->code[k->n++] = (uint8_t)strtoul(end + 1, &end, 16);
    } while (*end == '+' && k->n < 4);
    return *end == 0;
}

int main(int argc, char **argv)
{
    static struct KeyPress keys[16];
    static struct Click clicks[16];
    int nkeys = 0, nclicks = 0;
    const char *profile_path = 0;
    const char *pm_path = 0;
    uint8_t *profile_file = 0;
    size_t profile_size = 0;
    int floppy_ro = 0;
    const char *save_path = 0;
    static uint8_t hi[8192], lo[8192], rom[16384], io[4096], vs[256];
    static struct LisaMachine m;
    static uint8_t prom[256];
    static uint8_t *disks[8];
    static uint32_t disk_sizes[8];
    static int disk_sides[8];
    static uint8_t *disk_datas[8], *disk_tagss[8];
    int ndisks = 0, next_disk = 0;
    uint64_t eject_seen = 0;
    uint8_t *disk = 0;
    const char *hi_path = 0, *lo_path = 0, *io_path = 0, *vs_path = 0, *screen = "lisa-screen.pbm";
    const char *prom_path = 0, *floppy_paths[8];
    double seconds = 5, speed = 1, every = 0, insert_at = 0;
    uint64_t next_shot = 0;
    size_t floppy_size = 0;
    int shot = 0;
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
        } else if (!strcmp(argv[i], "--prom") && i + 1 < argc) {
            prom_path = argv[++i];
        } else if (!strcmp(argv[i], "--floppy") && i + 1 < argc && ndisks < 8) {
            floppy_paths[ndisks++] = argv[++i];
        } else if (!strcmp(argv[i], "--key") && i + 1 < argc && nkeys < 16) {
            if (!parseKey(argv[++i], &keys[nkeys++])) {
                fprintf(stderr, "lisarun: --key S:CODE[+CODE...]\n");
                return 2;
            }
        } else if (!strcmp(argv[i], "--click") && i + 1 < argc && nclicks < 16) {
            if (!parseClick(argv[++i], &clicks[nclicks++])) {
                fprintf(stderr, "lisarun: --click S:X,Y\n");
                return 2;
            }
        } else if (!strcmp(argv[i], "--profile") && i + 1 < argc) {
            profile_path = argv[++i];
        } else if (!strcmp(argv[i], "--pm") && i + 1 < argc) {
            pm_path = argv[++i];
        } else if (!strcmp(argv[i], "--rom-watch") && i + 1 < argc) {
            rom_watch = atoi(argv[++i]);
        } else if (!strcmp(argv[i], "--floppy-ro")) {
            floppy_ro = 1;
        } else if (!strcmp(argv[i], "--save") && i + 1 < argc) {
            save_path = argv[++i];
        } else if (!strcmp(argv[i], "--insert-at") && i + 1 < argc) {
            insert_at = atof(argv[++i]);
        } else if (!strcmp(argv[i], "--every") && i + 1 < argc) {
            every = atof(argv[++i]);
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
    if (prom_path) {
        if (load(prom_path, prom, sizeof(prom))) {
            return 2;
        }
        lisaFdcSetProm(&m.fdc, prom);
    }
    for (i = 0; i < ndisks; i++) {
        FILE *f;
        int j;

        for (j = 0; j < i && strcmp(floppy_paths[j], floppy_paths[i]); j++) {
        }
        if (j < i) {
            /* the same disk again: the same copy, with what was written to it */
            disks[i] = disks[j];
            disk_sizes[i] = disk_sizes[j];
            disk_sides[i] = disk_sides[j];
            disk_datas[i] = disk_datas[j];
            disk_tagss[i] = disk_tagss[j];
            continue;
        }
        f = fopen(floppy_paths[i], "rb");
        disks[i] = malloc(900000);
        if (!f || !disks[i]) {
            perror(floppy_paths[i]);
            return 2;
        }
        disk_sizes[i] = (uint32_t)fread(disks[i], 1, 900000, f);
        fclose(f);
        disk_sides[i] = lisaSonyImage(disks[i], disk_sizes[i], &disk_datas[i], &disk_tagss[i]);
        if (!disk_sides[i]) {
            fprintf(stderr, "lisarun: %s is not a 400 or 800 KB disk image\n", floppy_paths[i]);
            return 2;
        }
    }
    if (ndisks) {
        disk = disks[0];
        floppy_size = disk_sizes[0];
    }
    if (ndisks && insert_at <= 0) {
        lisaSonyInsert(&m.fdc.drive, disk_datas[0], disk_tagss[0], disk_sides[0], !floppy_ro);
        next_disk = 1;
    }
    if (profile_path) {
        FILE *f = fopen(profile_path, "rb");
        uint8_t *data, *tags;
        uint32_t blocks;

        if (f) {
            fseek(f, 0, SEEK_END);
            profile_size = (size_t)ftell(f);
            fseek(f, 0, SEEK_SET);
            profile_file = malloc(profile_size);
            if (!profile_file || fread(profile_file, 1, profile_size, f) != profile_size) {
                fprintf(stderr, "lisarun: cannot read %s\n", profile_path);
                return 2;
            }
            fclose(f);
        } else {
            profile_size = 84 + (size_t)LISA_PROFILE_BLOCKS_5MB * (512 + LISA_PROFILE_TAG);
            profile_file = calloc(1, profile_size);
            if (!profile_file) {
                return 1;
            }
            lisaProfileHeader(profile_file, LISA_PROFILE_BLOCKS_5MB);
        }
        if (!lisaProfileImage(profile_file, (uint32_t)profile_size, &data, &tags, &blocks)) {
            fprintf(stderr, "lisarun: %s is not a ProFile image (DiskCopy 4.2, 532-byte blocks)\n", profile_path);
            return 2;
        }
        lisaProfileAttach(&m.profile, data, tags, blocks);
    }
    if (pm_path) {
        FILE *f = fopen(pm_path, "rb");

        if (f) {
            if (fread(&m.fdc.ram[LISA_PM_OFFSET], 1, LISA_PM_SIZE, f) != LISA_PM_SIZE) {
                fprintf(stderr, "lisarun: %s is short; parameter memory left as it was\n", pm_path);
            }
            fclose(f);
        }
    }
    lisaReset(&m);
    lisaSetSpeed(&m, (uint32_t)(speed * 16));
    total = (uint64_t)(seconds * LISA_CPU_HZ);
    next_shot = (uint64_t)(every * LISA_CPU_HZ);
    while (m.cycles < total) {
        lisaRun(&m, LISA_CPU_HZ / 100);
        for (i = 0; i < nkeys; i++) {
            struct KeyPress *k = &keys[i];
            double now = (double)m.cycles / LISA_CPU_HZ;
            int j;

            if (k->state == 0 && now >= k->at) {
                for (j = 0; j < k->n; j++) {
                    lisaCopsKey(&m.cops, k->code[j], 1);
                }
                k->state = 1;
            } else if (k->state == 1 && now >= k->at + 0.2) {
                for (j = k->n - 1; j >= 0; j--) {
                    lisaCopsKey(&m.cops, k->code[j], 0);
                }
                k->state = 2;
            }
        }
        for (i = 0; i < nclicks; i++) {
            stepClick(&m, &clicks[i], (double)m.cycles / LISA_CPU_HZ);
        }
        if (next_disk == 0 && ndisks && m.cycles >= (uint64_t)(insert_at * LISA_CPU_HZ)) {
            lisaSonyInsert(&m.fdc.drive, disk_datas[0], disk_tagss[0], disk_sides[0], !floppy_ro);
            next_disk = 1;
        } else if (next_disk > 0 && next_disk < ndisks && !m.fdc.drive.inserted) {
            if (!eject_seen) {
                eject_seen = m.cycles;
                printf("lisarun: disk %d ejected at %.1f s\n", next_disk, (double)m.cycles / LISA_CPU_HZ);
            } else if (m.cycles - eject_seen >= 2 * (uint64_t)LISA_CPU_HZ) {
                lisaSonyInsert(&m.fdc.drive, disk_datas[next_disk], disk_tagss[next_disk], disk_sides[next_disk], 1);
                printf("lisarun: disk %d in at %.1f s\n", next_disk + 1, (double)m.cycles / LISA_CPU_HZ);
                next_disk++;
                eject_seen = 0;
            }
        }
        if (every > 0 && m.cycles >= next_shot) {
            char name[512];

            snprintf(name, sizeof(name), "%s.%03d.pbm", screen, shot++);
            writeScreen(&m, name);
            next_shot += (uint64_t)(every * LISA_CPU_HZ);
        }
    }
    writeScreen(&m, screen);
    lisaSonyFlush(&m.fdc.drive);
    if (save_path && m.fdc.drive.changed) {
        FILE *f = fopen(save_path, "wb");

        if (f) {
            if (disk && disk[0] < 64 && disk[82] == 1) {
                lisaSonyDc42Checksums(disk);
            }
            fwrite(disk, 1, floppy_size, f);
            fclose(f);
        }
    }
    printf("lisarun: floppy %s\n", m.fdc.drive.changed ? "written to (in memory)" : "not written to");
    if (pm_path) {
        FILE *f = fopen(pm_path, "wb");

        if (!f || fwrite(&m.fdc.ram[LISA_PM_OFFSET], 1, LISA_PM_SIZE, f) != LISA_PM_SIZE) {
            fprintf(stderr, "lisarun: cannot write %s\n", pm_path);
        }
        if (f) {
            fclose(f);
        }
    }
    if (profile_path) {
        printf("lisarun: ProFile: %u blocks read, %u written\n", m.profile.reads, m.profile.writes);
        if (m.profile.changed) {
            FILE *f = fopen(profile_path, "wb");

            lisaSonyDc42Checksums(profile_file);
            if (!f || fwrite(profile_file, 1, profile_size, f) != profile_size) {
                fprintf(stderr, "lisarun: cannot write %s\n", profile_path);
            }
            if (f) {
                fclose(f);
            }
        }
    }
    printf("lisarun: %.2f s emulated, PC %06x, SETUP %d, bus errors %u (last %06x), halt resets %u, 6504 cycles %llu, COPS commands %u\n",
           (double)m.cycles / LISA_CPU_HZ, lisaCpuPc(), m.mmu.setup, m.bus_errors, m.last_bus_error_address, m.halt_resets,
           (unsigned long long)m.fdc.cycles, m.cops.commands);
    printf("lisarun: floppy: track %d, motor %d, sense reads", m.fdc.drive.track, m.fdc.drive.motor);
    for (i = 0; i < 16; i++) {
        printf(" %x:%u", i, m.fdc.sense_reads[i]);
    }
    printf("; strobes");
    for (i = 0; i < 16; i++) {
        printf(" %x:%u", i, m.fdc.strobes[i]);
    }
    printf("\n");
    printf("lisarun: floppy RAM:");
    for (i = 0; i < 0x40; i++) {
        printf("%s%02x", (i & 15) ? " " : "\n  ", m.fdc.ram[i]);
    }
    printf("\n");
    printf("lisarun: last PCs:");
    for (i = 0; i < 16; i++) {
        printf(" %06x", pc_ring[(pc_pos - 16 + i) & 63]);
    }
    printf("\n");
    free(ram);
    return 0;
}
