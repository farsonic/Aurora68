/* SPDX-License-Identifier: MPL-2.0
 *
 * ntp_test.c - emu68/src/psmac/psmac_ntp.c on the host: SNTP answers (eras, nonces, refusals), DNS
 * answers (a CNAME before the address, compressed names, errors) and time zones (plain offsets and
 * POSIX rules, both halves of the world, the hour on each side of each change). 15 December 2026,
 * written with the Lisa's network time. Built and run by tools/ntp_test.sh.
 */
#include <stdio.h>
#include <string.h>
#include "psmac_ntp.h"

static int fails, checks;

static void check(int ok, const char *what)
{
    checks++;
    if (!ok) {
        fails++;
        printf("FAIL: %s\n", what);
    }
}

static int64_t utc(int y, unsigned mo, unsigned d, int h, int mi)
{
    return psmac_days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60;
}

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v;
}

static void ntpStamp(uint8_t *p, int64_t unix_s, uint32_t frac)
{
    put32(p, (uint32_t)(unix_s + 2208988800ll));    /* wraps past 2036, as on the wire */
    put32(p + 4, frac);
}

static void testNtp(void)
{
    uint8_t q[48], a[48];
    int64_t rs, ts;
    uint32_t rus, tus;

    check(psmac_ntp_request(q, 0x12345678, 0x9abcdef0) == 48 && q[0] == 0x23, "request: version 4, client");
    memset(a, 0, sizeof a);
    a[0] = 0x24; a[1] = 2;                          /* version 4, server, stratum 2 */
    memcpy(a + 24, q + 40, 8);
    ntpStamp(a + 32, utc(2026, 12, 15, 9, 30), 0);
    ntpStamp(a + 40, utc(2026, 12, 15, 9, 30), 0x80000000u);
    check(psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus) == 1, "reply taken");
    check(ts == utc(2026, 12, 15, 9, 30) && tus == 500000, "reply: 2026, half a second");
    check(rs == ts && rus == 0, "reply: the receive time");
    ntpStamp(a + 40, utc(2040, 1, 1, 0, 0), 0);
    psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus);
    check(ts == utc(2040, 1, 1, 0, 0), "reply: 2040 (after the counter's wrap)");
    ntpStamp(a + 40, utc(2036, 2, 7, 6, 28), 0);
    psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus);
    check(ts == utc(2036, 2, 7, 6, 28), "reply: the minute before the wrap");
    check(!psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef1, &rs, &rus, &ts, &tus), "another request's answer refused");
    a[1] = 0;
    check(!psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus), "a kiss-o'-death refused");
    a[1] = 2; a[0] = 0xe4;
    check(!psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus), "an unsynchronised server refused");
    a[0] = 0x23;
    check(!psmac_ntp_reply(a, 48, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus), "a client's packet refused");
    a[0] = 0x24;
    check(!psmac_ntp_reply(a, 47, 0x12345678, 0x9abcdef0, &rs, &rus, &ts, &tus), "a short packet refused");
}

static void testDns(void)
{
    uint8_t q[128], a[256], ip[4];
    uint32_t n = psmac_dns_query(q, sizeof q, 0x4142, "pool.ntp.org");

    check(n == 12 + 14 + 4, "query length");
    check(q[12] == 4 && memcmp(q + 13, "pool", 4) == 0 && q[17] == 3 && q[25] == 0, "query: the labels");
    /* the answer: the question, a CNAME to x.example (compressed), then x.example's A */
    uint32_t o = 0;
    memcpy(a, q, n);
    a[2] = 0x81; a[3] = 0x80; a[7] = 2;             /* an answer, no error, two records */
    o = n;
    a[o++] = 0xc0; a[o++] = 12;                     /* the question's name */
    a[o++] = 0; a[o++] = 5; a[o++] = 0; a[o++] = 1; /* CNAME IN */
    a[o++] = 0; a[o++] = 0; a[o++] = 1; a[o++] = 0; /* TTL */
    a[o++] = 0; a[o++] = 11;
    uint32_t target = o;
    a[o++] = 1; a[o++] = 'x'; a[o++] = 7; memcpy(a + o, "example", 7); o += 7; a[o++] = 0;
    a[o++] = 0xc0; a[o++] = (uint8_t)target;
    a[o++] = 0; a[o++] = 1; a[o++] = 0; a[o++] = 1; /* A IN */
    a[o++] = 0; a[o++] = 0; a[o++] = 0; a[o++] = 60;
    a[o++] = 0; a[o++] = 4;
    a[o++] = 192; a[o++] = 0; a[o++] = 2; a[o++] = 123;
    check(psmac_dns_answer(a, o, 0x4142, ip) == 1 && ip[0] == 192 && ip[3] == 123, "answer: the address after a CNAME");
    check(!psmac_dns_answer(a, o, 0x4143, ip), "answer: another question's refused");
    check(!psmac_dns_answer(a, o - 3, 0x4142, ip), "answer: cut short refused");
    check(psmac_dns_query(q, sizeof q, 1, "a..b") == 0, "query: an empty label refused");
    a[3] = 0x83;
    check(!psmac_dns_answer(a, o, 0x4142, ip), "answer: no such name");
}

static void zone(const char *rule, int64_t t, int32_t want, int want_dst, const char *what)
{
    struct TimeZone tz;
    int dst;
    char line[160];

    snprintf(line, sizeof line, "%s: %s", rule, what);
    if (!psmac_tz_parse(rule, &tz)) {
        check(0, line);
        return;
    }
    int32_t got = psmac_tz_offset(&tz, t, &dst);
    check(got == want && dst == want_dst, line);
    if (got != want || dst != want_dst) {
        printf("      got %d (summer %d), want %d (summer %d)\n", got, dst, want, want_dst);
    }
}

static void testZones(void)
{
    struct TimeZone tz;

    zone("+10", utc(2026, 7, 1, 0, 0), 36000, 0, "plain +10");
    zone("+5:30", utc(2026, 7, 1, 0, 0), 19800, 0, "plain +5:30");
    zone("-5", utc(2026, 7, 1, 0, 0), -18000, 0, "plain -5");
    zone("0", utc(2026, 7, 1, 0, 0), 0, 0, "plain 0");
    zone("UTC", utc(2026, 7, 1, 0, 0), 0, 0, "UTC alone");
    zone("JST-9", utc(2026, 7, 1, 0, 0), 32400, 0, "POSIX, no summer time");
    /* Sydney: summer time ends 5 April 2026 03:00 local (16:00 UTC the 4th), begins 4 October 02:00 (16:00 UTC the 3rd) */
    const char *syd = "AEST-10AEDT,M10.1.0,M4.1.0/3";
    zone(syd, utc(2026, 1, 15, 0, 0), 39600, 1, "January: summer");
    zone(syd, utc(2026, 4, 4, 15, 59), 39600, 1, "a minute before it ends");
    zone(syd, utc(2026, 4, 4, 16, 0), 36000, 0, "as it ends");
    zone(syd, utc(2026, 10, 3, 15, 59), 36000, 0, "a minute before it begins");
    zone(syd, utc(2026, 10, 3, 16, 0), 39600, 1, "as it begins");
    zone(syd, utc(2026, 12, 31, 23, 0), 39600, 1, "new year's eve");
    /* New York: 8 March 2026 07:00 UTC to 1 November 06:00 UTC */
    const char *ny = "EST5EDT,M3.2.0,M11.1.0";
    zone(ny, utc(2026, 3, 8, 6, 59), -18000, 0, "before");
    zone(ny, utc(2026, 3, 8, 7, 0), -14400, 1, "begun");
    zone(ny, utc(2026, 11, 1, 5, 59), -14400, 1, "before the end");
    zone(ny, utc(2026, 11, 1, 6, 0), -18000, 0, "ended");
    zone("EST5EDT", utc(2026, 3, 8, 7, 0), -14400, 1, "no rules: the United States'");
    /* London: 29 March 2026 01:00 UTC to 25 October 01:00 UTC */
    const char *lon = "GMT0BST,M3.5.0/1,M10.5.0";
    zone(lon, utc(2026, 3, 29, 0, 59), 0, 0, "before");
    zone(lon, utc(2026, 3, 29, 1, 0), 3600, 1, "begun");
    zone(lon, utc(2026, 10, 25, 0, 59), 3600, 1, "before the end");
    zone(lon, utc(2026, 10, 25, 1, 0), 0, 0, "ended");
    zone("<+0330>-3:30", utc(2026, 7, 1, 0, 0), 12600, 0, "a quoted name");
    zone("XXX-1YYY,J60,300/1", utc(2028, 3, 1, 1, 0), 7200, 1, "Jn (no 29 February counted): 1 March, 02:00 local");
    zone("XXX-1YYY,J60,300/1", utc(2028, 3, 1, 0, 59), 3600, 0, "Jn: a minute before");
    check(!psmac_tz_parse("+25", &tz), "plain +25 refused");
    check(!psmac_tz_parse("AEST", &tz) || tz.std_east == 0, "a name with no offset");
    check(!psmac_tz_parse("AEST-10AEDT,M13.1.0,M4.1.0", &tz), "month 13 refused");
    check(!psmac_tz_parse("AEST-10AEDT,M10.1.0", &tz), "one rule refused");
}

static void testCalendar(void)
{
    int32_t y;
    unsigned m, d;

    check(psmac_days_from_civil(1970, 1, 1) == 0, "1970-01-01 is day 0");
    check(psmac_days_from_civil(2000, 3, 1) == 11017, "2000-03-01");
    psmac_civil_from_days(psmac_days_from_civil(2037, 12, 31), &y, &m, &d);
    check(y == 2037 && m == 12 && d == 31, "2037-12-31 and back");
    psmac_civil_from_days(-1, &y, &m, &d);
    check(y == 1969 && m == 12 && d == 31, "the day before 1970");
}

int main(void)
{
    testNtp();
    testDns();
    testZones();
    testCalendar();
    printf("%d checks, %d failed\n", checks, fails);
    if (fails == 0) {
        printf("ALL OK\n");
    }
    return fails != 0;
}
