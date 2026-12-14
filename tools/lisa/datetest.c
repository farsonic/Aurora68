/* SPDX-License-Identifier: MPL-2.0
 *
 * datetest.c — checks lisa_date.c: every day from 1981 to 2199 is given to the Lisa as a stand-in in
 * 1981-1995 with the same month, day and weekday (29 February in a split leap year excepted, shown as the
 * 28th), the conversions round-trip, and the parser takes what cmdline.txt may hold.
 *
 * Backstory (14 December 2026): written with the date mapping, for the host (tools/lisa/build.sh).
 */
#include "lisa_date.h"

#include <stdio.h>
#include <string.h>

int main(void)
{
    int failures = 0, split_days = 0;

    for (int32_t d = lisaDaysFromCivil(1981, 1, 1); d < lisaDaysFromCivil(2200, 1, 1); d++) {
        int32_t y, sy;
        unsigned m, md, sm, smd, nib, yday, h, mi, s;

        lisaCivilFromDays(d, &y, &m, &md);
        if (lisaDaysFromCivil(y, m, md) != d) {
            printf("round trip fails at day %d\n", (int)d);
            failures++;
        }
        int64_t t = (int64_t)d * 86400 + 13 * 3600 + 14 * 60 + 15;
        if (!lisaDateToClock(t, &nib, &yday, &h, &mi, &s) || nib < 1 || nib > 15 || h != 13 || mi != 14 || s != 15) {
            printf("%04d-%02u-%02u: no clock\n", (int)y, m, md);
            failures++;
            continue;
        }
        int32_t sd = lisaDaysFromCivil(1980 + (int32_t)nib, 1, 1) + (int32_t)yday - 1;
        lisaCivilFromDays(sd, &sy, &sm, &smd);
        int same_wday = ((sd % 7) + 7) % 7 == ((d % 7) + 7) % 7;
        if (m == 2 && md == 29 && sm == 2 && smd == 28) {
            split_days++;
            continue;
        }
        if (sm != m || smd != md || !same_wday || (y <= 1995 && sy != y)) {
            printf("%04d-%02u-%02u: stand-in %04d-%02u-%02u%s\n", (int)y, m, md, (int)sy, sm, smd,
                   same_wday ? "" : " (another weekday)");
            failures++;
        }
        if (lisaDateFromClock(nib, yday, h, mi, s) != (int64_t)sd * 86400 + 13 * 3600 + 14 * 60 + 15) {
            printf("%04d-%02u-%02u: back from the clock fails\n", (int)y, m, md);
            failures++;
        }
    }
    unsigned nib, yday, h, mi, s;
    lisaDateToClock(lisaDateParse("2026-12-14", "09:30"), &nib, &yday, &h, &mi, &s);
    printf("2026-12-14 09:30 -> %u day %u %02u:%02u\n", 1980 + nib, yday, h, mi);
    if (nib != 7 || yday != 348 || h != 9 || mi != 30) {
        failures++;
    }
    char text[21];
    lisaDateFormat(lisaDateParse("2028-02-29 23:59:58", 0), text);
    if (strcmp(text, "2028-02-29 23:59:58\n") != 0) {
        printf("format: %s", text);
        failures++;
    }
    if (lisaDateParse("2026-13-01", 0) != -1 || lisaDateParse("2027-02-29", 0) != -1 ||
        lisaDateParse("x", 0) != -1) {
        printf("the parser took a bad date\n");
        failures++;
    }
    printf("%d failures; 29 February shown as the 28th %d times (split leap years to 2199)\n", failures, split_days);
    return failures != 0;
}
