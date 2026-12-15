/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_ntp.c - network time without the network: SNTP packets (RFC 4330), DNS questions for an
 * address (RFC 1035) and local time by a time zone rule (POSIX TZ). See psmac_ntp.h.
 *
 * 15 December 2026, for the Lisa mode: the owner asked that the Lisa take its time from the network
 * rather than from lisa.date= or the card. Written from the RFCs and the POSIX description of TZ;
 * the calendar arithmetic is the well-known days-from-civil method (eras of 400 years).
 */
#include "psmac_ntp.h"

#define NTP_UNIX_OFFSET 2208988800u     /* seconds from 1900-01-01 to 1970-01-01 */

static uint32_t get32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

/* ---------------- SNTP ---------------- */

uint32_t psmac_ntp_request(uint8_t out[NTP_PACKET], uint32_t nonce_hi, uint32_t nonce_lo)
{
    for (int i = 0; i < NTP_PACKET; i++) {
        out[i] = 0;
    }
    out[0] = (0 << 6) | (4 << 3) | 3;   /* no leap warning, version 4, client */
    put32(out + 40, nonce_hi);          /* the transmit time: what comes back as the originate time */
    put32(out + 44, nonce_lo);
    return NTP_PACKET;
}

/* an NTP time stamp as seconds from 1970 and millionths; the counter's first wrap (7 February 2036)
 * begins the second era, so small values are read as after it */
static void ntpTime(const uint8_t *p, int64_t *s, uint32_t *us)
{
    uint32_t sec = get32(p);
    uint32_t frac = get32(p + 4);

    *s = (int64_t)sec - NTP_UNIX_OFFSET + (sec < 0x80000000u ? 0x100000000ll : 0);
    *us = (uint32_t)(((uint64_t)frac * 1000000u) >> 32);
}

int psmac_ntp_reply(const uint8_t *p, uint32_t n, uint32_t nonce_hi, uint32_t nonce_lo,
                    int64_t *rx_s, uint32_t *rx_us, int64_t *tx_s, uint32_t *tx_us)
{
    if (n < NTP_PACKET) {
        return 0;
    }
    if ((p[0] & 7) != 4 || (p[0] >> 6) == 3) {      /* not a server's answer, or its clock is not set */
        return 0;
    }
    if (p[1] == 0 || p[1] > 15) {                   /* a kiss-o'-death, or unsynchronised */
        return 0;
    }
    if (get32(p + 24) != nonce_hi || get32(p + 28) != nonce_lo) {
        return 0;
    }
    if (get32(p + 40) == 0 && get32(p + 44) == 0) {
        return 0;
    }
    ntpTime(p + 32, rx_s, rx_us);
    ntpTime(p + 40, tx_s, tx_us);
    return 1;
}

/* ---------------- DNS ---------------- */

uint32_t psmac_dns_query(uint8_t *out, uint32_t cap, uint16_t id, const char *name)
{
    uint32_t o = 12;

    if (cap < 12 + 2 + 4) {
        return 0;
    }
    for (int i = 0; i < 12; i++) {
        out[i] = 0;
    }
    out[0] = (uint8_t)(id >> 8);
    out[1] = (uint8_t)id;
    out[2] = 0x01;                                  /* recursion desired */
    out[5] = 1;                                     /* one question */
    while (*name) {
        uint32_t len = 0;

        while (name[len] && name[len] != '.') {
            len++;
        }
        if (len == 0 || len > 63 || o + 1 + len + 1 + 4 > cap) {
            return 0;
        }
        out[o++] = (uint8_t)len;
        for (uint32_t i = 0; i < len; i++) {
            out[o++] = (uint8_t)name[i];
        }
        name += len;
        if (*name == '.') {
            name++;
        }
    }
    out[o++] = 0;
    out[o++] = 0;
    out[o++] = 1;                                   /* A */
    out[o++] = 0;
    out[o++] = 1;                                   /* IN */
    return o;
}

/* past a name (labels, ending in a zero or a pointer); 0 if it runs off the message */
static uint32_t skipName(const uint8_t *p, uint32_t n, uint32_t at)
{
    while (at < n) {
        uint8_t len = p[at];

        if (len == 0) {
            return at + 1;
        }
        if ((len & 0xc0) == 0xc0) {
            return at + 2 <= n ? at + 2 : 0;
        }
        if (len & 0xc0) {
            return 0;
        }
        at += 1u + len;
    }
    return 0;
}

int psmac_dns_answer(const uint8_t *p, uint32_t n, uint16_t id, uint8_t ip[4])
{
    uint32_t at = 12;

    if (n < 12 || (uint16_t)(p[0] << 8 | p[1]) != id || !(p[2] & 0x80) || (p[3] & 15) != 0) {
        return 0;
    }
    unsigned questions = (unsigned)(p[4] << 8 | p[5]);
    unsigned answers = (unsigned)(p[6] << 8 | p[7]);

    for (unsigned q = 0; q < questions; q++) {
        at = skipName(p, n, at);
        if (at == 0 || at + 4 > n) {
            return 0;
        }
        at += 4;
    }
    for (unsigned a = 0; a < answers; a++) {
        at = skipName(p, n, at);
        if (at == 0 || at + 10 > n) {
            return 0;
        }
        unsigned type = (unsigned)(p[at] << 8 | p[at + 1]);
        unsigned klass = (unsigned)(p[at + 2] << 8 | p[at + 3]);
        uint32_t len = (uint32_t)(p[at + 8] << 8 | p[at + 9]);

        at += 10;
        if (at + len > n) {
            return 0;
        }
        if (type == 1 && klass == 1 && len == 4) {
            for (int i = 0; i < 4; i++) {
                ip[i] = p[at + i];
            }
            return 1;
        }
        at += len;                                  /* a CNAME before it, say */
    }
    return 0;
}

/* ---------------- the calendar ---------------- */

int64_t psmac_days_from_civil(int32_t y, unsigned m, unsigned d)
{
    y -= m <= 2;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    unsigned yoe = (unsigned)(y - era * 400);
    unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;

    return era * 146097 + (int64_t)doe - 719468;
}

void psmac_civil_from_days(int64_t z, int32_t *y, unsigned *m, unsigned *d)
{
    z += 719468;
    int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    unsigned doe = (unsigned)(z - era * 146097);
    unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    unsigned mp = (5 * doy + 2) / 153;

    *d = doy - (153 * mp + 2) / 5 + 1;
    *m = mp < 10 ? mp + 3 : mp - 9;
    *y = (int32_t)(yoe + era * 400) + (*m <= 2);
}

static int isLeap(int32_t y)
{
    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
}

static unsigned monthDays(int32_t y, unsigned m)
{
    static const uint8_t days[12] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };

    return m == 2 && isLeap(y) ? 29 : days[m - 1];
}

/* ---------------- time zones ---------------- */

static int isDigit(char c)
{
    return c >= '0' && c <= '9';
}

static int isAlpha(char c)
{
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

/* [+|-]hh[:mm[:ss]] as seconds; 0 if there is no number */
static const char *parseClock(const char *s, int32_t *out, int max_hours)
{
    int sign = 1;
    int32_t h = 0, mi = 0, se = 0;

    if (*s == '+' || *s == '-') {
        sign = *s == '-' ? -1 : 1;
        s++;
    }
    if (!isDigit(*s)) {
        return 0;
    }
    while (isDigit(*s)) {
        h = h * 10 + (*s++ - '0');
        if (h > max_hours) {
            return 0;
        }
    }
    if (*s == ':') {
        s++;
        if (!isDigit(*s)) {
            return 0;
        }
        while (isDigit(*s)) {
            mi = mi * 10 + (*s++ - '0');
        }
        if (*s == ':') {
            s++;
            while (isDigit(*s)) {
                se = se * 10 + (*s++ - '0');
            }
        }
    }
    if (mi > 59 || se > 59) {
        return 0;
    }
    *out = sign * (h * 3600 + mi * 60 + se);
    return s;
}

static const char *parseName(const char *s, char *name)
{
    unsigned n = 0;

    if (*s == '<') {
        s++;
        while (*s && *s != '>') {
            if (n < 7) {
                name[n++] = *s;
            }
            s++;
        }
        if (*s != '>') {
            return 0;
        }
        s++;
    } else {
        while (isAlpha(*s)) {
            if (n < 7) {
                name[n++] = *s;
            }
            s++;
        }
    }
    name[n] = 0;
    return n >= 1 ? s : 0;
}

static const char *parseRule(const char *s, struct TzRule *r)
{
    unsigned v = 0;

    r->at = 2 * 3600;
    if (*s == 'M') {
        unsigned parts[3] = { 0, 0, 0 };

        s++;
        for (int i = 0; i < 3; i++) {
            if (!isDigit(*s)) {
                return 0;
            }
            while (isDigit(*s)) {
                parts[i] = parts[i] * 10 + (unsigned)(*s++ - '0');
            }
            if (i < 2 && *s++ != '.') {
                return 0;
            }
        }
        if (parts[0] < 1 || parts[0] > 12 || parts[1] < 1 || parts[1] > 5 || parts[2] > 6) {
            return 0;
        }
        r->kind = 1;
        r->month = (uint8_t)parts[0];
        r->week = (uint8_t)parts[1];
        r->wday = (uint8_t)parts[2];
    } else {
        int julian = *s == 'J';

        if (julian) {
            s++;
        }
        if (!isDigit(*s)) {
            return 0;
        }
        while (isDigit(*s)) {
            v = v * 10 + (unsigned)(*s++ - '0');
        }
        if (julian ? (v < 1 || v > 365) : v > 365) {
            return 0;
        }
        r->kind = julian ? 2 : 3;
        r->day = (uint16_t)v;
    }
    if (*s == '/') {
        s = parseClock(s + 1, &r->at, 167);
    }
    return s;
}

int psmac_tz_parse(const char *s, struct TimeZone *tz)
{
    int32_t off;
    struct TimeZone z;

    for (unsigned i = 0; i < sizeof z; i++) {
        ((uint8_t *)&z)[i] = 0;
    }
    if (s == 0) {
        return 0;
    }
    if (*s == '+' || *s == '-' || isDigit(*s)) {
        /* a plain offset east of Greenwich: what most people write */
        s = parseClock(s, &off, 14);
        if (s == 0 || *s != 0) {
            return 0;
        }
        z.std_east = z.dst_east = off;
        *tz = z;
        return 1;
    }
    s = parseName(s, z.std_name);
    if (s == 0) {
        return 0;
    }
    if (*s == 0) {                                  /* "UTC" or "GMT" alone */
        *tz = z;
        return 1;
    }
    s = parseClock(s, &off, 24);
    if (s == 0) {
        return 0;
    }
    z.std_east = -off;                              /* POSIX counts west */
    z.dst_east = z.std_east;
    if (*s != 0) {
        s = parseName(s, z.dst_name);
        if (s == 0) {
            return 0;
        }
        z.has_dst = 1;
        z.dst_east = z.std_east + 3600;
        if (*s != 0 && *s != ',') {
            s = parseClock(s, &off, 24);
            if (s == 0) {
                return 0;
            }
            z.dst_east = -off;
        }
        if (*s == ',') {
            s = parseRule(s + 1, &z.start);
            if (s == 0 || *s != ',') {
                return 0;
            }
            s = parseRule(s + 1, &z.end);
            if (s == 0) {
                return 0;
            }
        } else {
            /* no rules: the United States' since 2007, as other systems take them */
            z.start.kind = z.end.kind = 1;
            z.start.month = 3; z.start.week = 2; z.start.wday = 0; z.start.at = 2 * 3600;
            z.end.month = 11; z.end.week = 1; z.end.wday = 0; z.end.at = 2 * 3600;
        }
        if (*s != 0) {
            return 0;
        }
    }
    *tz = z;
    return 1;
}

/* the day (from 1970) a rule names in year y */
static int64_t ruleDay(const struct TzRule *r, int32_t y)
{
    if (r->kind == 1) {
        int64_t first = psmac_days_from_civil(y, r->month, 1);
        unsigned wday1 = (unsigned)(((first + 4) % 7 + 7) % 7);     /* 1 January 1970 was a Thursday */
        unsigned day = 1 + (r->wday + 7 - wday1) % 7 + (r->week - 1u) * 7;

        while (day > monthDays(y, r->month)) {
            day -= 7;
        }
        return first + day - 1;
    }
    int64_t jan1 = psmac_days_from_civil(y, 1, 1);

    if (r->kind == 2) {
        return jan1 + r->day - 1 + (isLeap(y) && r->day >= 60 ? 1 : 0);
    }
    return jan1 + r->day;
}

int32_t psmac_tz_offset(const struct TimeZone *tz, int64_t utc, int *dst)
{
    int32_t y;
    unsigned m, d;

    *dst = 0;
    if (!tz->has_dst) {
        return tz->std_east;
    }
    int64_t local = utc + tz->std_east;
    int64_t days = local >= 0 ? local / 86400 : -((-local + 86399) / 86400);

    psmac_civil_from_days(days, &y, &m, &d);
    /* the changes as UTC: summer time begins at a standard-time clock reading, ends at a summer-time one */
    int64_t start = ruleDay(&tz->start, y) * 86400 + tz->start.at - tz->std_east;
    int64_t end = ruleDay(&tz->end, y) * 86400 + tz->end.at - tz->dst_east;

    if (start < end) {
        *dst = utc >= start && utc < end;           /* the northern half */
    } else {
        *dst = utc >= start || utc < end;           /* the southern: summer over the new year */
    }
    return *dst ? tz->dst_east : tz->std_east;
}
