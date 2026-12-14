/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_date.h — today's date on a Lisa whose calendar stops at 1995.
 *
 * Backstory (14 December 2026). The COPS keeps the year as four bits counted from 1980, and Lisa OS takes
 * only 1981 to 1995 (its clock code refuses a year of 1980 or less, and SET_TIME one past 1995). A real
 * date from 1996 on is therefore shown to the Lisa as a stand-in: a year in 1981-1995 whose calendar is
 * the same, the same weekday on 1 January and the same leap day, so that the day of the week, the month
 * and the day the Lisa shows are right and only the year is not. 2026 is 1987; 2027 is 1993. A leap year
 * with no twin in that range (2028, 2032, 2036 ...) is split at 1 March: January and February come from a
 * common year starting on the same weekday, the rest from one whose 1 March falls on the same weekday,
 * and 29 February is shown as the 28th. Dates within 1981-1995 are their own stand-ins.
 *
 * The kernel and lisarun keep the real time themselves and set the COPS from it (lisaDateToClock); when
 * the Lisa sets its clock, the difference between what it set and what it was given moves the real time
 * by as much (lisaDateFromClock gives the stand-in time back in seconds).
 */
#ifndef LISA_DATE_H
#define LISA_DATE_H

#include <stdint.h>

/* days from 1 January 1970 to the given date (proleptic Gregorian), and back */
int32_t lisaDaysFromCivil(int32_t year, unsigned month, unsigned day);
void lisaCivilFromDays(int32_t days, int32_t *year, unsigned *month, unsigned *day);

/* seconds from 1 January 1970, 00:00, to the date and time given; 0 if they make no sense */
int64_t lisaDateSeconds(int32_t year, unsigned month, unsigned day, unsigned hour, unsigned minute,
                        unsigned second);

/* the COPS clock for a real time in seconds from 1970: the stand-in year as the COPS's nibble (year - 1980),
 * the day of that year (1-366), hour, minute, second. 0 for a time before 1981 (nothing to set). */
int lisaDateToClock(int64_t seconds, unsigned *year_nibble, unsigned *day, unsigned *hour,
                    unsigned *minute, unsigned *second);

/* the COPS clock's fields as seconds from 1970, the stand-in year taken as it is */
int64_t lisaDateFromClock(unsigned year_nibble, unsigned day, unsigned hour, unsigned minute,
                          unsigned second);

/* "YYYY-MM-DD", "YYYY-MM-DD HH:MM" or "YYYY-MM-DD HH:MM:SS" (or with T); the time, if missing, from
 * `time` ("HH:MM" or "HH:MM:SS", may be 0). Seconds from 1970, or -1 */
int64_t lisaDateParse(const char *date, const char *time);

/* "YYYY-MM-DD HH:MM:SS" and a newline into `out` (21 bytes); returns the length, 20 */
unsigned lisaDateFormat(int64_t seconds, char *out);

#endif
