/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_profile.c — a ProFile hard disk on the Lisa's parallel port (lisa_profile.h, docs/28-lisa.md section 13).
 *
 * Backstory (13 December 2026): written for Lisa OS to install onto, from the boot ROM's ProFile code and the
 * handshake in Lisa OS's driver (lisa_profile.h says what each side does). The drive answers in a few
 * microseconds and takes about a millisecond a block, faster than a real ProFile, which Lisa OS's driver
 * waits for by interrupt either way. Since 14 December 2026 it can also keep a ProFile's own pace
 * (lisaProfileSetSpeed; lisa_profile.h says where the figures are from).
 */
#include "lisa_profile.h"

#include <string.h>

enum {
    PH_IDLE,        /* waiting for CMD */
    PH_COMMAND,     /* taking the six command bytes */
    PH_DATA,        /* taking a write's 532 bytes */
    PH_OUT,         /* giving status (and a read's bytes) */
    PH_BUSY         /* working */
};

enum {
    AFTER_COMMAND, AFTER_DATA, AFTER_READ, AFTER_WRITE, AFTER_STATUS
};

enum {
    EV_NONE, EV_ANSWER, EV_READY, EV_READ, EV_WRITE
};

#define T_ANSWER 50u        /* about 10 us */
#define T_READY  50u
#define T_READ   2500u      /* about 0.5 ms */
#define T_WRITE  5000u      /* about 1 ms */

#define BLOCK_BYTES (LISA_PROFILE_TAG + 512)

/* the mechanism (lisa_profile.h): machine cycles at 5.09376 MHz */
#define TURN_CYCLES   84896u    /* one turn at 3,600 a minute: 16.67 ms */
#define TRACK_BLOCKS  16u
#define CYL_BLOCKS    64u       /* 4 heads */
#define SEEK_FIRST    91688u    /* 18 ms: the first cylinder's step and the arm's settling */
#define SEEK_EACH     6308u     /* 1.24 ms for each cylinder after it: 205 ms for all 152 */

void lisaProfileInit(struct LisaProfile *p)
{
    memset(p, 0, sizeof(*p));
    p->bsy = 1;
    p->cmd_line = 1;
    p->reset_line = 1;
}

void lisaProfileAttach(struct LisaProfile *p, uint8_t *data, uint8_t *tags, uint32_t blocks)
{
    p->data = data;
    p->tags = tags;
    p->blocks = blocks;
    p->attached = data && tags && blocks;
    p->phase = PH_IDLE;
    p->bsy = 1;
}

static uint32_t be32(const uint8_t *b)
{
    return ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | b[3];
}

int lisaProfileImage(uint8_t *file, uint32_t size, uint8_t **data, uint8_t **tags, uint32_t *blocks)
{
    uint32_t dsize, tsize, n;

    if (size < 84 || file[0] >= 64 || file[82] != 0x01 || file[83] != 0x00) {
        return 0;
    }
    dsize = be32(file + 64);
    tsize = be32(file + 68);
    n = dsize / 512;
    if (n == 0 || dsize % 512 || tsize != n * LISA_PROFILE_TAG || 84 + dsize + tsize > size) {
        return 0;
    }
    *data = file + 84;
    *tags = file + 84 + dsize;
    *blocks = n;
    return 1;
}

void lisaProfileHeader(uint8_t *file, uint32_t blocks)
{
    static const char name[] = "ProFile";
    uint32_t dsize = blocks * 512, tsize = blocks * LISA_PROFILE_TAG;
    int i;

    memset(file, 0, 84);
    file[0] = (uint8_t)(sizeof(name) - 1);
    memcpy(file + 1, name, sizeof(name) - 1);
    for (i = 0; i < 4; i++) {
        file[64 + i] = (uint8_t)(dsize >> (24 - 8 * i));
        file[68 + i] = (uint8_t)(tsize >> (24 - 8 * i));
    }
    file[80] = 0xff;            /* not a floppy format */
    file[81] = 0x24;
    file[82] = 0x01;
    file[83] = 0x00;
}

static void schedule(struct LisaProfile *p, int event, uint64_t at)
{
    p->pending = (uint8_t)event;
    p->due = at;
}

void lisaProfileSetSpeed(struct LisaProfile *p, uint32_t speed16)
{
    p->speed16 = speed16;
}

uint64_t lisaProfileMechanism(struct LisaProfile *p, uint32_t block, uint64_t now, int verify)
{
    uint32_t speed = p->speed16;
    uint32_t cylinder, apart;
    uint64_t turn, slot, seek = 0, arrive, under, wait;

    if (speed == 0 || block >= p->blocks) {
        return 0;                       /* no mechanism, or the drive's identity, which is in its ROM */
    }
    cylinder = block / CYL_BLOCKS;
    apart = cylinder > p->cylinder ? cylinder - p->cylinder : p->cylinder - cylinder;
    if (apart != 0) {
        seek = ((uint64_t)SEEK_FIRST + (uint64_t)SEEK_EACH * (apart - 1)) * 16 / speed;
    }
    p->cylinder = cylinder;
    /* a faster drive turns faster: where the disk is follows from the time alone */
    turn = (uint64_t)TURN_CYCLES * 16 / speed;
    if (turn < TRACK_BLOCKS) {
        turn = TRACK_BLOCKS;
    }
    slot = turn / TRACK_BLOCKS;
    arrive = now + seek;
    under = (block % TRACK_BLOCKS) * slot;              /* where in a turn the block begins */
    wait = (under + turn - arrive % turn) % turn;       /* until it comes round */
    return seek + wait + slot + (verify ? turn : 0);
}

/* the drive's identity, as block $FFFFFF gives it in place of tags and data */
static void identity(struct LisaProfile *p, uint8_t *out)
{
    static const char name[] = "PROFILE      ";
    uint32_t n = p->blocks;

    memset(out, 0, BLOCK_BYTES);
    memcpy(out, name, 13);
    out[15] = n > LISA_PROFILE_BLOCKS_5MB ? 0x10 : 0x00;   /* device: 5 MB or 10 MB ProFile */
    out[16] = 0x03;                                         /* firmware revision */
    out[17] = 0x98;
    out[18] = (uint8_t)(n >> 16);
    out[19] = (uint8_t)(n >> 8);
    out[20] = (uint8_t)n;
    out[21] = (uint8_t)(BLOCK_BYTES >> 8);
    out[22] = (uint8_t)BLOCK_BYTES;
    out[23] = 32;                                           /* spare blocks */
    out[24] = 0;                                            /* none spared */
    out[25] = 0;                                            /* none bad */
    memset(out + 26, 0xff, 6);                              /* the empty spare and bad block lists */
}

static uint32_t block(const struct LisaProfile *p)
{
    return ((uint32_t)p->command[1] << 16) | ((uint32_t)p->command[2] << 8) | p->command[3];
}

static void cmdFalls(struct LisaProfile *p, uint64_t now)
{
    if (p->phase == PH_BUSY || p->answering || p->pending == EV_ANSWER) {
        return;
    }
    switch (p->phase) {
    case PH_COMMAND:
        if (p->command[0] == 0) {
            p->answer = 0x02;
            p->after = AFTER_READ;
        } else if (p->command[0] == 1 || p->command[0] == 2) {
            p->answer = (uint8_t)(p->command[0] + 2);
            p->after = AFTER_DATA;
        } else {
            p->answer = 0x03;
            p->after = AFTER_STATUS;
        }
        break;
    case PH_DATA:
        p->answer = 0x06;
        p->after = AFTER_WRITE;
        break;
    default:
        p->answer = 0x01;
        p->after = AFTER_COMMAND;
        break;
    }
    schedule(p, EV_ANSWER, now + T_ANSWER);
}

static void cmdRises(struct LisaProfile *p, uint8_t reply, uint64_t now)
{
    if (p->pending == EV_ANSWER) {
        p->pending = EV_NONE;           /* let go before the drive answered */
        return;
    }
    if (!p->answering) {
        return;
    }
    p->answering = 0;
    if (reply != 0x55) {
        p->phase = PH_IDLE;
        schedule(p, EV_READY, now + T_READY);
        return;
    }
    p->phase = PH_BUSY;
    switch (p->after) {
    case AFTER_READ:
        schedule(p, EV_READ, now + T_READ + lisaProfileMechanism(p, block(p), now, 0));
        break;
    case AFTER_WRITE:
        schedule(p, EV_WRITE, now + T_WRITE + lisaProfileMechanism(p, block(p), now, p->command[0] == 2));
        break;
    default:
        schedule(p, EV_READY, now + T_READY);
        break;
    }
}

void lisaProfileLines(struct LisaProfile *p, uint8_t port_b, uint8_t port_a, uint64_t now)
{
    uint8_t cmd = (port_b >> 4) & 1;

    if (!p->attached || cmd == p->cmd_line) {
        return;
    }
    lisaProfileAdvance(p, now);
    p->cmd_line = cmd;
    if (cmd == 0) {
        cmdFalls(p, now);
    } else {
        cmdRises(p, port_a, now);
    }
}

void lisaProfileResetLine(struct LisaProfile *p, int level, uint64_t now)
{
    level = level ? 1 : 0;
    (void)now;
    if (level == p->reset_line) {
        return;
    }
    p->reset_line = (uint8_t)level;
    if (level == 0) {
        p->phase = PH_IDLE;
        p->answering = 0;
        p->pending = EV_NONE;
        p->bsy = 1;
    }
}

void lisaProfileStrobe(struct LisaProfile *p, int write, uint8_t byte)
{
    if (!p->attached) {
        return;
    }
    if (write) {
        if (p->phase == PH_COMMAND && p->ncommand < sizeof(p->command)) {
            p->command[p->ncommand++] = byte;
        } else if (p->phase == PH_DATA && p->pos < BLOCK_BYTES) {
            p->buffer[p->pos++] = byte;
        }
    } else if (p->phase == PH_OUT && p->pos < p->len) {
        p->pos++;
    }
}

uint8_t lisaProfileBus(const struct LisaProfile *p)
{
    if (!p->attached) {
        return 0xff;
    }
    if (p->answering) {
        return p->answer;
    }
    if (p->phase == PH_OUT && p->pos < p->len) {
        return p->buffer[p->pos];
    }
    return 0xff;
}

uint8_t lisaProfilePortB(const struct LisaProfile *p)
{
    if (!p->attached) {
        return 0xff;                    /* PB0 high: no drive on the cable */
    }
    return (uint8_t)(0xfc | (p->bsy << 1));
}

static void finishRead(struct LisaProfile *p)
{
    uint32_t n = block(p);

    memset(p->buffer, 0, sizeof(p->buffer));
    if (n == 0xffffff) {
        identity(p, p->buffer + 4);
    } else if (n < p->blocks) {
        memcpy(p->buffer + 4, p->tags + n * LISA_PROFILE_TAG, LISA_PROFILE_TAG);
        memcpy(p->buffer + 4 + LISA_PROFILE_TAG, p->data + n * 512, 512);
        p->reads++;
    }
    p->len = sizeof(p->buffer);
}

static void finishWrite(struct LisaProfile *p)
{
    uint32_t n = block(p);

    if (n < p->blocks && p->pos == BLOCK_BYTES) {
        memcpy(p->tags + n * LISA_PROFILE_TAG, p->buffer, LISA_PROFILE_TAG);
        memcpy(p->data + n * 512, p->buffer + LISA_PROFILE_TAG, 512);
        p->changed = 1;
        p->writes++;
        if (p->written != 0) {
            p->written(p->written_context, n);
        }
    }
    memset(p->buffer, 0, 4);
    p->len = 4;
}

void lisaProfileAdvance(struct LisaProfile *p, uint64_t now)
{
    if (p->pending == EV_NONE || now < p->due) {
        return;
    }
    switch (p->pending) {
    case EV_ANSWER:
        p->answering = 1;
        p->bsy = 0;
        break;
    case EV_READY:
        if (p->phase == PH_BUSY) {
            if (p->after == AFTER_COMMAND) {
                p->phase = PH_COMMAND;
                p->ncommand = 0;
                memset(p->command, 0, sizeof(p->command));
            } else if (p->after == AFTER_DATA) {
                p->phase = PH_DATA;
                p->pos = 0;
            } else {
                memset(p->buffer, 0, 4);
                p->len = 4;
                p->pos = 0;
                p->phase = PH_OUT;
            }
        }
        p->bsy = 1;
        break;
    case EV_READ:
        finishRead(p);
        p->pos = 0;
        p->phase = PH_OUT;
        p->bsy = 1;
        break;
    case EV_WRITE:
        finishWrite(p);
        p->pos = 0;
        p->phase = PH_OUT;
        p->bsy = 1;
        break;
    }
    p->pending = EV_NONE;
}

uint64_t lisaProfileNextEvent(const struct LisaProfile *p, uint64_t now)
{
    if (p->pending == EV_NONE) {
        return UINT64_MAX;
    }
    return p->due > now ? p->due - now : 1;
}
