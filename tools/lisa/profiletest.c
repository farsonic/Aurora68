/* SPDX-License-Identifier: MPL-2.0
 *
 * profiletest.c — checks the ProFile's own pace (lisa_profile.c, lisaProfileMechanism): no mechanism costs
 * nothing, the next block of a track follows at once, a block just missed takes a turn, the arm's times are
 * the ones the model names (one cylinder, a third of the disk, the last cylinder), a drive twice as fast takes half of
 * each, the drive's identity block has no mechanism, and a write that is read back takes a turn more.
 *
 * Backstory (14 December 2026): written with the drive's pace, which the owner asked for to make "simulation
 * of original Lisa speeds" possible; for the host (tools/lisa/build.sh). The times are the model's, not a
 * drive's: no ProFile was timed.
 */
#include "lisa_profile.h"

#include <stdio.h>
#include <string.h>

#define HZ 5093760.0

static int failures;

static void near(const char *what, uint64_t cycles, double ms, double within)
{
    double got = (double)cycles * 1000.0 / HZ;

    if (got < ms - within || got > ms + within) {
        printf("%s: %.2f ms, expected %.2f\n", what, got, ms);
        failures++;
    }
}

int main(void)
{
    static struct LisaProfile p;
    uint64_t t, slot;

    memset(&p, 0, sizeof(p));
    p.blocks = 9728;
    if (lisaProfileMechanism(&p, 5000, 12345, 1) != 0) {
        printf("a drive with no mechanism waited\n");
        failures++;
    }
    lisaProfileSetSpeed(&p, 16);
    slot = lisaProfileMechanism(&p, 0, 0, 0);
    near("block 0 at time 0", slot, 16.67 / 16, 0.01);
    near("the next block, as the first ends", lisaProfileMechanism(&p, 1, slot, 0), 16.67 / 16, 0.01);
    near("the same block again, just missed", lisaProfileMechanism(&p, 1, 2 * slot, 0), 16.67, 0.01);
    near("the last block of the track from its start", lisaProfileMechanism(&p, 15, 16 * slot, 0), 16.67, 0.01);
    if (lisaProfileMechanism(&p, 0xffffff, 999, 0) != 0) {
        printf("the identity block waited for the mechanism\n");
        failures++;
    }
    /* the arm: from cylinder 0; the block asked for is the track's first and the time a whole number of turns
       less the seek, so that nothing but the seek and the block is waited for */
    t = lisaProfileMechanism(&p, 64, 0, 0);
    near("one cylinder", t, 18.0 + 16.67 * 16 / 16, 16.67);
    if (t < 91688) {
        printf("one cylinder took less than its step and settling\n");
        failures++;
    }
    lisaProfileMechanism(&p, 0, 0, 0);
    t = lisaProfileMechanism(&p, 51 * 64, 0, 0);
    if (t < 407088 || t > 407088 + 84896 + 5306) {
        printf("51 cylinders: %.2f ms\n", (double)t * 1000.0 / HZ);
        failures++;
    }
    lisaProfileMechanism(&p, 0, 0, 0);
    t = lisaProfileMechanism(&p, 151 * 64, 0, 0);
    if (t < 1037888 || t > 1037888 + 84896 + 5306) {
        printf("151 cylinders: %.2f ms\n", (double)t * 1000.0 / HZ);
        failures++;
    }
    if (p.cylinder != 151) {
        printf("the arm is at cylinder %u, not 151\n", (unsigned)p.cylinder);
        failures++;
    }
    /* back, at twice the pace: half the arm's time */
    lisaProfileSetSpeed(&p, 32);
    t = lisaProfileMechanism(&p, 0, 0, 0);
    if (t < 1037888 / 2 || t > 1037888 / 2 + 84896 / 2 + 5306 / 2 + 2) {
        printf("151 cylinders at twice the pace: %.2f ms\n", (double)t * 1000.0 / HZ);
        failures++;
    }
    near("a block at twice the pace", lisaProfileMechanism(&p, 0, 0, 0), 16.67 / 32, 0.01);
    near("a block written and read back at twice the pace", lisaProfileMechanism(&p, 0, 0, 1), 16.67 / 32 + 16.67 / 2,
         0.01);
    /* no pace so fast that the arithmetic fails */
    lisaProfileSetSpeed(&p, 0xffff);
    lisaProfileMechanism(&p, 9000, 77, 1);
    lisaProfileMechanism(&p, 3, 78, 0);
    printf("profiletest: %s\n", failures ? "FAILED" : "ALL OK");
    return failures != 0;
}
