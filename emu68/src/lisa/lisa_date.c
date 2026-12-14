/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_date.c — real dates to the Lisa's 1981-1995 calendar and back (lisa_date.h says how).
 *
 * Backstory (14 December 2026). The day counts are the usual civil-calendar arithmetic over 400-year eras,
 * written here for this file; nothing in it depends on the host's C library.
 */
#include "lisa_date.h"

#define FIRST_YEAR 1981
#define LAST_YEAR 1995
#define DAY_SECONDS 86400

static int real_first;              /* the first of the sixteen real years, or 0 for stand-ins */

void lisaDateRealYears(int first)
{
    if (first == 0) {
        real_first = 0;
    } else if (first >= LISA_YEARS_FIRST && first <= LISA_YEARS_FIRST_MAX) {
        real_first = first;
    } else {
        real_first = LISA_YEARS_FIRST;
    }
}

int lisaDateRealYearsOn(void)
{
    return real_first;
}

int lisaDateYearsWord(const char *word)
{
    int year = 0;

    if (word == 0) {
        return -1;
    }
    if (word[0] == 'r' && word[1] == 'e' && word[2] == 'a' && word[3] == 'l' && word[4] == 0) {
        return 1;
    }
    if (word[0] == 's' && word[1] == 't' && word[2] == 'a' && word[3] == 'n' && word[4] == 'd' && word[5] == '-' &&
        word[6] == 'i' && word[7] == 'n' && word[8] == 0) {
        return 0;
    }
    for (unsigned i = 0; i < 4; i++) {
        if (word[i] < '0' || word[i] > '9') {
            return -1;
        }
        year = year * 10 + (word[i] - '0');
    }
    if (word[4] != 0 || year < LISA_YEARS_FIRST || year > LISA_YEARS_FIRST_MAX) {
        return -1;
    }
    return year;
}

/* the year of the sixteen from real_first whose COPS nibble is n */
static int32_t realYear(unsigned n)
{
    return real_first + (int32_t)((n + 16 - (unsigned)(real_first - 1980) % 16) % 16);
}

static int isLeap(int32_t year)
{
    return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
}

static int64_t floorDiv(int64_t a, int64_t b)
{
    int64_t q = a / b;

    if ((a % b != 0) && ((a < 0) != (b < 0))) {
        q--;
    }
    return q;
}

int32_t lisaDaysFromCivil(int32_t year, unsigned month, unsigned day)
{
    int32_t y = year - (month <= 2);
    int32_t era = (int32_t)floorDiv(y, 400);
    uint32_t yoe = (uint32_t)(y - era * 400);
    uint32_t mp = (month + 9) % 12;
    uint32_t doy = (153 * mp + 2) / 5 + day - 1;
    uint32_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;

    return era * 146097 + (int32_t)doe - 719468;
}

void lisaCivilFromDays(int32_t days, int32_t *year, unsigned *month, unsigned *day)
{
    int32_t z = days + 719468;
    int32_t era = (int32_t)floorDiv(z, 146097);
    uint32_t doe = (uint32_t)(z - era * 146097);
    uint32_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    uint32_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    uint32_t mp = (5 * doy + 2) / 153;
    unsigned m = mp < 10 ? mp + 3 : mp - 9;

    *day = doy - (153 * mp + 2) / 5 + 1;
    *month = m;
    *year = (int32_t)yoe + era * 400 + (m <= 2);
}

/* 0 Sunday ... 6 Saturday; 1 January 1970 was a Thursday */
static unsigned weekday(int32_t days)
{
    return (unsigned)(floorDiv((int64_t)days + 4, 7) * -7 + days + 4);
}

int64_t lisaDateSeconds(int32_t year, unsigned month, unsigned day, unsigned hour, unsigned minute,
                        unsigned second)
{
    static const uint8_t month_days[12] = {31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};

    if (month < 1 || month > 12 || day < 1 || day > month_days[month - 1] || hour > 23 || minute > 59 ||
        second > 59 || (month == 2 && day == 29 && !isLeap(year))) {
        return 0;
    }
    return (int64_t)lisaDaysFromCivil(year, month, day) * DAY_SECONDS + hour * 3600 + minute * 60 + second;
}

/* a common (leap 0) or leap (1) year in the Lisa's range whose given day of the year falls on `wday`;
 * the latest such year, or 0 */
static int32_t findYear(int leap, unsigned yday, unsigned wday)
{
    for (int32_t y = LAST_YEAR; y >= FIRST_YEAR; y--) {
        if (isLeap(y) == leap && weekday(lisaDaysFromCivil(y, 1, 1) + (int32_t)yday - 1) == wday) {
            return y;
        }
    }
    return 0;
}

int lisaDateToClock(int64_t seconds, unsigned *year_nibble, unsigned *day, unsigned *hour,
                    unsigned *minute, unsigned *second)
{
    int32_t days = (int32_t)floorDiv(seconds, DAY_SECONDS);
    uint32_t in_day = (uint32_t)(seconds - (int64_t)days * DAY_SECONDS);
    int32_t year;
    unsigned month, mday;

    lisaCivilFromDays(days, &year, &month, &mday);
    if (year < FIRST_YEAR) {
        return 0;
    }
    unsigned yday = (unsigned)(days - lisaDaysFromCivil(year, 1, 1)) + 1;
    int32_t stand_in = year;

    if (real_first) {
        if (year < real_first || year > real_first + 15) {
            return 0;
        }
    } else if (year > LAST_YEAR) {
        int leap = isLeap(year);
        unsigned jan1 = weekday(lisaDaysFromCivil(year, 1, 1));

        stand_in = findYear(leap, 1, jan1);
        if (stand_in == 0) {
            /* a leap year with no twin: split at 1 March */
            if (yday <= 59) {
                stand_in = findYear(0, 1, jan1);
            } else if (yday == 60) {
                stand_in = findYear(0, 1, jan1);
                yday = 59;                      /* 29 February shown as the 28th */
            } else {
                stand_in = findYear(0, 60, weekday(lisaDaysFromCivil(year, 3, 1)));
                yday--;
            }
        }
        if (stand_in == 0) {
            return 0;                           /* cannot happen: every weekday has a common year in range */
        }
    }
    *year_nibble = (unsigned)(stand_in - 1980) & 15;
    *day = yday;
    *hour = in_day / 3600;
    *minute = in_day / 60 % 60;
    *second = in_day % 60;
    return 1;
}

int64_t lisaDateFromClock(unsigned year_nibble, unsigned day, unsigned hour, unsigned minute,
                          unsigned second)
{
    int32_t year = real_first ? realYear(year_nibble & 15) : 1980 + (int32_t)(year_nibble & 15);
    int32_t days = lisaDaysFromCivil(year, 1, 1) + (int32_t)day - 1;

    return (int64_t)days * DAY_SECONDS + hour * 3600 + minute * 60 + second;
}

static const char *number(const char *s, unsigned digits, unsigned *value)
{
    unsigned v = 0;

    for (unsigned i = 0; i < digits; i++) {
        if (s[i] < '0' || s[i] > '9') {
            return 0;
        }
        v = v * 10 + (unsigned)(s[i] - '0');
    }
    *value = v;
    return s + digits;
}

static const char *clockTime(const char *s, unsigned *h, unsigned *m, unsigned *sec)
{
    *sec = 0;
    if ((s = number(s, 2, h)) == 0 || *s++ != ':' || (s = number(s, 2, m)) == 0) {
        return 0;
    }
    if (*s == ':') {
        s = number(s + 1, 2, sec);
    }
    return s;
}

int64_t lisaDateParse(const char *date, const char *time)
{
    unsigned y, mo, d, h = 12, mi = 0, s = 0;
    const char *p = date;

    if (p == 0 || (p = number(p, 4, &y)) == 0 || *p++ != '-' || (p = number(p, 2, &mo)) == 0 ||
        *p++ != '-' || (p = number(p, 2, &d)) == 0) {
        return -1;
    }
    if (*p == ' ' || *p == 'T' || *p == '_') {
        if ((p = clockTime(p + 1, &h, &mi, &s)) == 0) {
            return -1;
        }
    } else if (time != 0 && clockTime(time, &h, &mi, &s) == 0) {
        return -1;
    }
    int64_t t = lisaDateSeconds((int32_t)y, mo, d, h, mi, s);
    return t > 0 ? t : -1;
}

static void put(char *out, unsigned value, unsigned digits)
{
    while (digits-- > 0) {
        out[digits] = (char)('0' + value % 10);
        value /= 10;
    }
}

unsigned lisaDateFormat(int64_t seconds, char *out)
{
    int32_t days = (int32_t)floorDiv(seconds, DAY_SECONDS);
    uint32_t in_day = (uint32_t)(seconds - (int64_t)days * DAY_SECONDS);
    int32_t year;
    unsigned month, day;

    lisaCivilFromDays(days, &year, &month, &day);
    put(out, (unsigned)year, 4);
    out[4] = '-';
    put(out + 5, month, 2);
    out[7] = '-';
    put(out + 8, day, 2);
    out[10] = ' ';
    put(out + 11, in_day / 3600, 2);
    out[13] = ':';
    put(out + 14, in_day / 60 % 60, 2);
    out[16] = ':';
    put(out + 17, in_day % 60, 2);
    out[19] = '\n';
    out[20] = 0;
    return 20;
}
